#include "nb_win_render_internal.h"
#include <d3d10.h>
#include <d3d11_1.h>
#include <initguid.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfmediaengine.h>
#include <mfreadwrite.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace {
using Microsoft::WRL::ComPtr;

template<typename Fn>
Fn resolve(HMODULE library, const char *name) {
  FARPROC address = GetProcAddress(library, name);
  Fn result = nullptr;
  static_assert(sizeof(result) == sizeof(address));
  std::memcpy(&result, &address, sizeof(result));
  return result;
}

struct Platform {
  HMODULE mf = LoadLibraryExW(L"mfplat.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  decltype(&MFStartup) start = mf ? resolve<decltype(start)>(mf, "MFStartup") : nullptr;
  decltype(&MFShutdown) stop = mf ? resolve<decltype(stop)>(mf, "MFShutdown") : nullptr;
  decltype(&MFCreateAttributes) attributes = mf ? resolve<decltype(attributes)>(mf, "MFCreateAttributes") : nullptr;
  decltype(&MFCreateDXGIDeviceManager) manager =
      mf ? resolve<decltype(manager)>(mf, "MFCreateDXGIDeviceManager") : nullptr;
};

// The callback is independent of the player, MoonBit and the renderer.
// An event on a Media Foundation worker can outlive the UI's last reference.
class Notifications final : public IMFMediaEngineNotify {
  std::atomic<ULONG> refs{1};
 public:
  std::mutex lock;
  NbWinAppContext *waiting = nullptr;
  std::atomic<bool> changed{false};
  bool armed = false;
  static void CALLBACK deadline(PTP_CALLBACK_INSTANCE, void *data, PTP_TIMER timer) {
    CloseThreadpoolTimer(timer);
    auto *event = static_cast<Notifications *>(data);
    {
      std::lock_guard<std::mutex> guard(event->lock);
      event->armed = false;
      if (event->waiting) {
        event->changed = true;
        nb_win_window_notify_surface_changed(event->waiting);
      }
    }
    event->Release();
  }
  std::atomic<int32_t> error{0};
  std::atomic<bool> seeked{false};
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void **out) override {
    if (!out) return E_POINTER;
    *out = nullptr;
    if (iid != __uuidof(IUnknown) && iid != __uuidof(IMFMediaEngineNotify)) return E_NOINTERFACE;
    *out = static_cast<IMFMediaEngineNotify *>(this);
    AddRef();
    return S_OK;
  }
  ULONG STDMETHODCALLTYPE AddRef() override { return ++refs; }
  ULONG STDMETHODCALLTYPE Release() override {
    const ULONG n = --refs;
    if (!n) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE EventNotify(DWORD event, DWORD_PTR data, DWORD detail) override {
#ifdef NB_VIDEO_TRACE
    NB_VIDEO_TRACE(event);
#endif
    // Without a sound output the engine calls every audio file an unsupported source.
    if (event == MF_MEDIA_ENGINE_EVENT_ERROR)
      error = static_cast<HRESULT>(detail) == MF_E_NO_AUDIO_PLAYBACK_DEVICE ? 6
            : data == MF_MEDIA_ENGINE_ERR_NETWORK ? 2 : 1;
    if (event == MF_MEDIA_ENGINE_EVENT_SEEKED) seeked = true;
    if (!changed.exchange(true)) {
      std::lock_guard<std::mutex> guard(lock);
      if (waiting) nb_win_window_notify_surface_changed(waiting);
    }
    return S_OK;
  }
};

struct Player {
  Platform *platform = nullptr;
  std::wstring url;
  int64_t app = 0;
  ComPtr<Notifications> events;
  ComPtr<IMFMediaEngine> engine;
  int32_t request = 0, in_flight = 0, completed = 0;
  double target = 0, seeking_to = 0;
  LONGLONG pts = -1, shown = -1;
  HRESULT tick = S_FALSE, transfer_result = S_FALSE;
  bool frame = false;
  bool needs_tick = false;
  bool remote = false;
  bool audio = false;
  ~Player() {
    if (events) {
      std::lock_guard<std::mutex> guard(events->lock);
      events->waiting = nullptr;
    }
    if (engine) {
      engine->Shutdown();
      engine.Reset();
    }
    if (platform) platform->stop();
  }
};

Player *video(int64_t handle) { return reinterpret_cast<Player *>(handle); }

bool transfer(void *owner, ID3D11Texture2D *texture, ID3D11RenderTargetView *) {
  auto *v = static_cast<Player *>(owner);
  D3D11_TEXTURE2D_DESC desc{};
  texture->GetDesc(&desc);
  const MFVideoNormalizedRect src{0, 0, 1, 1};
  const RECT dst{0,0,static_cast<LONG>(desc.Width),static_cast<LONG>(desc.Height)};
  MFARGB border{0,0,0,255};
  v->transfer_result = v->engine->TransferVideoFrame(texture, &src, &dst, &border);
  if (FAILED(v->transfer_result)) {
    v->events->error = 3;
    return false;
  }
  return true;
}
} // namespace

static ComPtr<ID3D11Device> media_device(int64_t app) {
  auto device = nb_win_surface_device(app);
  ComPtr<ID3D10Multithread> guard;
  if (!device || FAILED(device.As(&guard))) return {};
  guard->SetMultithreadProtected(TRUE);
  if (!guard->GetMultithreadProtected()) return {};
  return device;
}

static int64_t open_media(int64_t app, const wchar_t *src, int32_t length, bool audio, bool silent = false) {
  static Platform api;
  if (!app || !src || length <= 0 || !api.start || !api.stop || !api.attributes) return 0;
  std::wstring url(src, static_cast<size_t>(length));
  if (url.find(L'\0') != std::wstring::npos) return 0;
  if (url.compare(0, 8, L"https://") != 0) {
    if (url.size() < 3 || url[1] != L':' || (url[2] != L'/' && url[2] != L'\\')) return 0;
    for (wchar_t &c : url) if (c == L'/') c = L'\\';
  }
  auto v = std::make_unique<Player>();
  if (FAILED(api.start(MF_VERSION, MFSTARTUP_FULL))) return 0;
  v->remote = url.compare(0, 8, L"https://") == 0;
  v->platform = &api;
  v->url = url;
  v->app = app;
  v->events.Attach(new Notifications());
  v->audio = audio;
  ComPtr<IMFAttributes> attrs;
  if (FAILED(api.attributes(&attrs, 3)) ||
      FAILED(attrs->SetUnknown(MF_MEDIA_ENGINE_CALLBACK, v->events.Get()))) return 0;
  if (!audio) {
    auto device = media_device(app);
    if (!api.manager || !device) return 0;
    UINT token = 0;
    ComPtr<IMFDXGIDeviceManager> manager;
    if (FAILED(api.manager(&token, &manager)) ||
        FAILED(manager->ResetDevice(device.Get(), token)) ||
        FAILED(attrs->SetUnknown(MF_MEDIA_ENGINE_DXGI_MANAGER, manager.Get())) ||
        FAILED(attrs->SetUINT32(MF_MEDIA_ENGINE_VIDEO_OUTPUT_FORMAT, DXGI_FORMAT_B8G8R8A8_UNORM))) return 0;
  }
  ComPtr<IMFMediaEngineClassFactory> factory;
  const DWORD flags = audio ? static_cast<DWORD>(MF_MEDIA_ENGINE_AUDIOONLY)
                    : silent ? static_cast<DWORD>(MF_MEDIA_ENGINE_FORCEMUTE) : 0u;
  if (FAILED(CoCreateInstance(CLSID_MFMediaEngineClassFactory, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&factory))) ||
      FAILED(factory->CreateInstance(flags, attrs.Get(), &v->engine))) return 0;
  // A paused first seek must load more than just metadata.
  v->engine->SetPreload(MF_MEDIA_ENGINE_PRELOAD_AUTOMATIC);
  BSTR source = SysAllocString(url.c_str());
  if (!source) return 0;
  HRESULT hr = v->engine->SetSource(source);
  SysFreeString(source);
  if (FAILED(hr) || FAILED(v->engine->Load())) v->events->error = 1;
  return reinterpret_cast<int64_t>(v.release());
}

extern "C" int64_t nb_video_open(int64_t app, const wchar_t *src, int32_t length) {
  return open_media(app, src, length, false);
}

extern "C" int64_t nb_track_open(int64_t app, const wchar_t *src, int32_t length) {
  return open_media(app, src, length, true);
}

extern "C" void nb_video_control(int64_t h, int32_t play, double volume, double rate) {
  auto *v = video(h);
  auto *engine = v->engine.Get();
  engine->SetMuted(volume == 0);
  engine->SetVolume(volume);
  if (!play) engine->Pause();
  else if (FAILED(engine->SetPlaybackRate(rate)) || FAILED(engine->Play())) v->events->error = 1;
}

extern "C" void nb_video_seek(int64_t h, int32_t number, double seconds) {
  auto *v = video(h);
  v->request = number;
  v->target = seconds;
  v->frame = false;
}

extern "C" int32_t nb_video_changed(int64_t h, int32_t delay) {
  auto *v = video(h);
  std::lock_guard<std::mutex> guard(v->events->lock);
  v->events->waiting = delay < 0 ? nullptr : reinterpret_cast<NbWinAppContext *>(v->app);
  // No frame clock for audio. A one-shot owns only the notification sink.
  // The player clears waiting under this lock before the app can be freed.
  if (v->audio && delay > 0 && !v->events->armed) {
    PTP_TIMER timer = CreateThreadpoolTimer(Notifications::deadline, v->events.Get(), nullptr);
    if (timer) {
      v->events->armed = true;
      v->events->AddRef();
      LARGE_INTEGER relative{};
      relative.QuadPart = -10000LL * delay;
      FILETIME due{relative.LowPart, static_cast<DWORD>(relative.HighPart)};
      SetThreadpoolTimer(timer, &due, 0, 0);
    } else {
      v->events->error = 3;
      nb_win_window_notify_surface_changed(v->events->waiting);
    }
  }
  // MF may deliver only the preroll notification and wait for our next tick
  // to finish a seek. With no data, sleep until the engine signals again.
  return v->needs_tick || v->events->changed.load();
}

extern "C" int32_t nb_video_sample(int64_t h, double *out) {
  auto *v = video(h);
  auto *e = v->engine.Get();
  {
    std::lock_guard<std::mutex> guard(v->events->lock);
    v->events->waiting = nullptr;
    v->events->changed = false;
  }
  if (v->events->error) {
    ComPtr<IMFMediaError> error;
    if (v->audio && SUCCEEDED(e->GetError(&error)) && error &&
        error->GetExtendedErrorCode() == MF_E_CANNOT_CREATE_SINK) return 6;
    return v->events->error.load();
  }
  const USHORT ready = e->GetReadyState();
  const double duration = e->GetDuration();
  out[3] = std::isfinite(duration) && duration > 0 ? duration : 0;
  const bool video_track = !v->audio && e->HasVideo() != FALSE;
  DWORD w = 0, height = 0;
  if (video_track) e->GetNativeVideoSize(&w, &height);
  // Drain the initial preroll before requesting a seek. Frame-server mode can
  // signal FIRSTFRAMEREADY while IsSeeking() is still true. Never gate the
  // stream tick on SEEKED, and never treat a notification as a new picture.
  LONGLONG pts = -1;
  if (video_track && ready >= MF_MEDIA_ENGINE_READY_HAVE_CURRENT_DATA) {
    const bool seeking = v->in_flight && e->IsSeeking();
#ifdef NB_VIDEO_TICK
    NB_VIDEO_TICK();
#endif
    v->tick = e->OnVideoStreamTick(&pts);
    if (v->tick == S_OK) {
      v->pts = pts;
      // A preroll tick is not the target, even if SEEKED arrives before the next tick.
      v->frame = !seeking || std::abs(double(pts) / 1e7 - v->seeking_to) < 0.001;
    }
  }
  if (v->in_flight) {
    const bool settled = v->events->seeked.load() && !e->IsSeeking();
    const bool at_target = std::abs(e->GetCurrentTime() - v->seeking_to) < 0.001;
    const bool target_picture = v->frame && std::abs(double(v->pts) / 1e7 - v->seeking_to) < 0.001;
    const bool current = ready >= MF_MEDIA_ENGINE_READY_HAVE_CURRENT_DATA;
    const bool same = v->shown >= 0 && std::abs(double(v->shown) / 1e7 - v->seeking_to) < 0.001;
    // SEEKED alone settles the clock, never the picture of a video stream.
    if (current && ((!video_track && (settled || at_target)) ||
                    (video_track && w && height && ((settled && (v->frame || same)) ||
                                                     (at_target && target_picture))))) {
      v->completed = v->in_flight;
      v->in_flight = 0;
    }
  }
  // Coalesce while the previous request is outstanding. A picture drained
  // before SetCurrentTime cannot satisfy the next request.
  if (!v->in_flight && v->request != v->completed &&
      ready >= MF_MEDIA_ENGINE_READY_HAVE_CURRENT_DATA) {
    v->seeking_to = out[3] > 0 && out[3] < v->target ? out[3] : v->target;
    v->events->seeked = false;
    if (v->shown >= 0 && std::abs(e->GetCurrentTime() - v->seeking_to) < 0.000001) {
      v->completed = v->request;
    } else {
      v->frame = false;
      v->in_flight = v->request;
      if (FAILED(e->SetCurrentTime(v->seeking_to))) {
        v->completed = v->request;
        v->in_flight = 0;
        return 1;
      }
    }
  }
  out[0] = w;
  out[1] = height;
  out[2] = e->GetCurrentTime();
  out[4] = v->completed;
  out[5] = v->request == v->completed && v->frame && w && height ? 1 :
      (v->shown >= 0 && video_track ? 2 : 0);
  out[6] = ready < MF_MEDIA_ENGINE_READY_HAVE_FUTURE_DATA;
  if (out[6] && v->remote && e->GetNetworkState() == MF_MEDIA_ENGINE_NETWORK_LOADING) out[6] = 2;
  v->needs_tick = v->in_flight && video_track && ready >= MF_MEDIA_ENGINE_READY_HAVE_CURRENT_DATA &&
      out[6] != 2;
  out[7] = e->IsEnded() != FALSE;
  return 0;
}

#include "../../common/nb_frames.inc"

static void wake_frames(NbFrames *f) {
  nb_win_window_notify_surface_changed(reinterpret_cast<NbWinAppContext *>(f->app));
}

// SourceReader supplies CPU RGB32. Upload once into an immutable local texture.
struct CameraPixels { const BYTE *data; int w, h; };
static constexpr int camera_bgra = -1;
bool nb_win_camera_frame(int64_t writer, uint64_t seq, const BYTE *data, int w, int h) {
  CameraPixels pixels{data,w,h};
  int result = nb_frames_offer(writer,seq,camera_bgra,&pixels,[](void *, int32_t){},nullptr);
  return result == NB_FRAME_OK || result == NB_FRAME_CLOSED;
}

static int import_frame(NbFrames *f, int kind, void *object, void **out) {
  if (kind != NB_FRAME_D3D && kind != camera_bgra) return NB_FRAME_FORMAT;
  auto *gpu = f->gpu;
  ComPtr<ID3D11Device1> device;
  ComPtr<ID3D11Texture2D> src;
  ComPtr<IDXGIKeyedMutex> mutex;
  if (FAILED(gpu->QueryInterface(IID_PPV_ARGS(&device)))) return NB_FRAME_LOST;
  if (kind == camera_bgra) {
    auto &p = *static_cast<const CameraPixels *>(object);
    if (p.w != f->w || p.h != f->h) return NB_FRAME_SIZE;
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = UINT(p.w);
    desc.Height = UINT(p.h);
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.Usage = D3D11_USAGE_IMMUTABLE;
    desc.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    D3D11_SUBRESOURCE_DATA init{p.data, UINT(p.w*4), 0};
    if (FAILED(gpu->CreateTexture2D(&desc,&init,&src))) return NB_FRAME_LOST;
    *out = src.Detach();
    return NB_FRAME_OK;
  }
  if (FAILED(device->OpenSharedResource1(object, IID_PPV_ARGS(&src))) ||
      FAILED(src.As(&mutex))) return NB_FRAME_FORMAT;
  D3D11_TEXTURE2D_DESC d{};
  src->GetDesc(&d);
  if (d.Width != UINT(f->w) || d.Height != UINT(f->h)) return NB_FRAME_SIZE;
  if (d.Format != DXGI_FORMAT_B8G8R8A8_UNORM || d.MipLevels != 1 ||
      d.ArraySize != 1 || d.SampleDesc.Count != 1) return NB_FRAME_FORMAT;
  HRESULT hr = mutex->AcquireSync(1, 0);
  if (hr != S_OK) return hr == WAIT_TIMEOUT ? NB_FRAME_BUSY : NB_FRAME_LOST;
  *out = src.Detach();
  return NB_FRAME_OK;
}

static void finish_frame(NbLease lease, int status) {
  ComPtr<ID3D11Texture2D> src;
  src.Attach(static_cast<ID3D11Texture2D *>(lease.object));
  ComPtr<IDXGIKeyedMutex> mutex;
  if (lease.kind == NB_FRAME_D3D && (FAILED(src.As(&mutex)) || FAILED(mutex->ReleaseSync(0))))
    status = NB_FRAME_LOST;
  lease.done(lease.ctx, status);
}

static int blit_frame(int64_t app, uint32_t sid, uint32_t gen, void *owner,
                      bool (*copy)(void *, ID3D11Texture2D *, ID3D11RenderTargetView *)) {
  return nb_win_write_gpu(app, sid, gen, NB_SURFACE_STORAGE_SHARED, owner, copy);
}

static int place_frame(NbFrames *f, NbLease *lease, uint32_t sid, uint32_t gen) {
  auto *src = static_cast<ID3D11Texture2D *>(lease->object);
  ComPtr<ID3D11Device> gpu;
  src->GetDevice(&gpu);
  if (nb_win_surface_device(f->app).Get() != gpu.Get()) return -1;
  return blit_frame(f->app, sid, gen, src,
      [](void *object, ID3D11Texture2D *dst, ID3D11RenderTargetView *) {
        ComPtr<ID3D11Device> device;
        ComPtr<ID3D11DeviceContext> context;
        dst->GetDevice(&device);
        device->GetImmediateContext(&context);
        context->CopyResource(dst, static_cast<ID3D11Texture2D *>(object));
        return true;
      });
}

extern "C" int32_t nb_video_place(int64_t h, uint32_t sid, uint32_t gen) {
  auto *v = video(h);
  if (!v->frame || v->request != v->completed ||
      !blit_frame(v->app, sid, gen, v, transfer)) return 0;
  v->shown = v->pts;
  v->frame = false;
  return 1;
}

extern "C" void nb_video_close(int64_t h) { delete video(h); }

namespace {
// The pictures can end before the sound does. For a later time the Media Engine keeps the picture
// that it had, does not say so and may show no other one after that. The file tells when its last
// picture starts, before the first seek.
struct Ending {
  std::atomic<bool> known{false};
  double time = -1;
};

void find_ending(std::shared_ptr<Ending> out, std::wstring url, Platform *platform) {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HMODULE library = LoadLibraryExW(L"mfreadwrite.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
  auto open = library ? resolve<decltype(&MFCreateSourceReaderFromURL)>(library, "MFCreateSourceReaderFromURL") : nullptr;
  if (open && SUCCEEDED(platform->start(MF_VERSION, MFSTARTUP_FULL))) {
    constexpr DWORD all = static_cast<DWORD>(MF_SOURCE_READER_ALL_STREAMS);
    constexpr DWORD pictures = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
    constexpr DWORD whole = static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE);
    ComPtr<IMFSourceReader> reader;
    PROPVARIANT length{};
    if (SUCCEEDED(open(url.c_str(), nullptr, &reader)) && SUCCEEDED(reader->SetStreamSelection(all, FALSE)) &&
        SUCCEEDED(reader->SetStreamSelection(pictures, TRUE)) &&
        SUCCEEDED(reader->GetPresentationAttribute(whole, MF_PD_DURATION, &length)) && length.vt == VT_UI8) {
      // Compressed samples from the key frame before `at` to the end, further back while there are none.
      LONGLONG last = -1, back = 10000000;
      PROPVARIANT at{};
      at.vt = VT_I8;
      at.hVal.QuadPart = static_cast<LONGLONG>(length.uhVal.QuadPart);
      while (SUCCEEDED(reader->SetCurrentPosition(GUID{}, at))) {
        for (;;) {
          DWORD flags = 0;
          LONGLONG time = 0;
          ComPtr<IMFSample> sample;
          if (FAILED(reader->ReadSample(pictures, 0, nullptr, &flags, &time, &sample)) ||
              flags & (MF_SOURCE_READERF_ENDOFSTREAM | MF_SOURCE_READERF_ERROR)) break;
          if (sample) last = (std::max)(last, time);
        }
        if (last >= 0 || !at.hVal.QuadPart) break;
        at.hVal.QuadPart = (std::max)(0LL, at.hVal.QuadPart - back);
        back *= 4;
      }
      // A little after its start, or rounding would name the picture before it.
      if (last >= 0) out->time = double(last) / 1e7 + 0.0005;
    }
    reader.Reset();
    platform->stop();
  }
  if (SUCCEEDED(com)) CoUninitialize();
  out->known = true;
}

// Pictures without a player on the screen: a silent engine that never plays and one exact seek for
// each time. The engine turns and scales while it draws into a texture of the wanted size.
struct Stills {
  std::unique_ptr<Player> player;
  UINT side = 0;
  ULONGLONG since = 0;
  UINT w = 0, h = 0;
  std::shared_ptr<Ending> ending = std::make_shared<Ending>();
  const ULONGLONG opened = GetTickCount64();
  double wanted = 0;
  bool asked = false;
  std::vector<BYTE> rows;

  int draw() {
    auto device = nb_win_surface_device(player->app);
    ComPtr<ID3D11DeviceContext> context;
    ComPtr<ID3D11Texture2D> target, copy;
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = w;
    desc.Height = h;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET;
    if (!device || FAILED(device->CreateTexture2D(&desc, nullptr, &target))) return 5;
    desc.BindFlags = 0;
    desc.Usage = D3D11_USAGE_STAGING;
    desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
    if (FAILED(device->CreateTexture2D(&desc, nullptr, &copy)) || !transfer(player.get(), target.Get(), nullptr)) return 5;
    device->GetImmediateContext(&context);
    context->CopyResource(copy.Get(), target.Get());
    D3D11_MAPPED_SUBRESOURCE map{};
    if (FAILED(context->Map(copy.Get(), 0, D3D11_MAP_READ, 0, &map))) return 5;
    rows.resize(size_t(w) * h * 4);
    for (UINT y = 0; y < h; ++y)
      std::memcpy(rows.data() + size_t(y) * w * 4, static_cast<const BYTE *>(map.pData) + size_t(y) * map.RowPitch, size_t(w) * 4);
    context->Unmap(copy.Get(), 0);
    for (size_t i = 3; i < rows.size(); i += 4) rows[i] = 255;
    return 0;
  }
};
Stills *stills(int64_t h) { return reinterpret_cast<Stills *>(h); }
} // namespace

extern "C" int64_t nb_stills_open(int64_t app, const wchar_t *src, int32_t length, int32_t side, int32_t) {
  const auto h = open_media(app, src, length, false, true);
  if (!h) return 0;
  auto *s = new Stills;
  s->player.reset(video(h));
  s->side = static_cast<UINT>(side);
  std::thread(find_ending, s->ending, s->player->url, s->player->platform).detach();
  return reinterpret_cast<int64_t>(s);
}

extern "C" void nb_stills_ask(int64_t h, double t) {
  auto *s = stills(h);
  s->wanted = t;
  s->asked = true;
}

extern "C" int32_t nb_stills_poll(int64_t h, double *out) {
  auto *s = stills(h);
  auto *v = s->player.get();
  if (s->asked) {
    // A slow address may keep its end to itself.
    if (!s->ending->known && GetTickCount64() - s->opened < 10000) return -1;
    const bool ends = s->ending->known && s->ending->time >= 0;
    s->asked = false;
    s->since = 0;
    nb_video_seek(reinterpret_cast<int64_t>(v), v->request + 1, ends ? (std::min)(s->wanted, s->ending->time) : s->wanted);
  }
  double now[8]{};
  const int error = nb_video_sample(reinterpret_cast<int64_t>(v), now);
  if (error) return error;
  if (v->engine->GetReadyState() < MF_MEDIA_ENGINE_READY_HAVE_CURRENT_DATA) return -1;
  if (!v->engine->HasVideo()) return 1;
  // The picture of a seek carries the time that was asked. The one of the key frame before it can
  // come first, and none comes for a time inside the picture in hand.
  const bool arrived = v->pts >= 0 && std::abs(double(v->pts) / 1e7 - v->seeking_to) < 0.1;
  if (v->request != v->completed || !arrived) {
    if (v->request != v->completed &&
        (v->in_flight != v->request || !v->events->seeked || v->engine->IsSeeking())) return -1;
    if (!s->since) s->since = GetTickCount64();
    if (GetTickCount64() - s->since < 500) return -1;
    v->completed = v->request;
    v->in_flight = 0;
  }
  if (!(now[0] > 0 && now[1] > 0)) return 5;
  const double scale = (std::min)(1.0, s->side / (std::max)(now[0], now[1]));
  s->w = (std::max)(1u, static_cast<UINT>(std::lround(now[0] * scale)));
  s->h = (std::max)(1u, static_cast<UINT>(std::lround(now[1] * scale)));
  if (const int failed = s->draw()) return failed;
  v->shown = v->pts;
  v->frame = false;
  out[0] = s->w;
  out[1] = s->h;
  // The time of the picture itself, which can be an older one.
  out[2] = v->pts < 0 ? now[2] : double(v->pts) / 1e7;
  out[3] = now[3];
  return 0;
}

extern "C" void nb_stills_copy(int64_t h, uint8_t *out) {
  const auto &rows = stills(h)->rows;
  std::memcpy(out, rows.data(), rows.size());
}

extern "C" void nb_stills_close(int64_t h) { delete stills(h); }
