#include "nb_win_render_internal.h"
#include "../../common/nb_frames.h"
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <thread>
#include <mutex>
#include <memory>
#include <condition_variable>
#include <algorithm>
#include <chrono>
#include <cstring>

bool nb_win_camera_frame(int64_t, uint64_t, const BYTE *, int, int);

#pragma comment(lib,"mfplat.lib")
#pragma comment(lib,"mf.lib")
#pragma comment(lib,"mfreadwrite.lib")
#pragma comment(lib,"mfuuid.lib")

namespace {
using Microsoft::WRL::ComPtr;
struct Request {
  std::wstring id;
  int width, height, rate;
  bool hide;
};

struct Camera {
  std::mutex lock;
  std::condition_variable wake;
  NbWinAppContext *app = nullptr;
  HWND window = nullptr;
  int status = 0, w = 0, h = 0, fps = 0, fields[5]{};
  bool changed = false, unsupported = false;
  uint64_t turn = 0, seq = 0;
  ULONGLONG deadline = 0;
  int64_t writer = 0;
  Request request{};
  std::vector<std::wstring> names, snapshot;
  ComPtr<IMFMediaSource> active;

  void report(int value) {
    status = value;
    changed = true;
    if (app) nb_win_window_notify_surface_changed(app);
  }
  void stop(int reason) {
    ++turn;
    if (writer) nb_frames_release(writer);
    writer = 0;
    report(reason);
    wake.notify_one();
  }
  bool hidden() const {
    return request.hide && (!IsWindowVisible(window) || IsIconic(window));
  }
  bool connected() const {
    for (size_t i=0; i<names.size(); i+=2) if (names[i] == request.id) return true;
    return false;
  }
};
using Session = std::shared_ptr<Camera>;
Camera &camera(int64_t handle) { return **reinterpret_cast<Session *>(handle); }

int error_code(HRESULT hr) {
  if (hr == E_ACCESSDENIED) return 6;
  if (hr == MF_E_VIDEO_RECORDING_DEVICE_INVALIDATED || hr == HRESULT_FROM_WIN32(ERROR_DEVICE_NOT_CONNECTED)) return 7;
  if (hr == HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION) || hr == HRESULT_FROM_WIN32(ERROR_BUSY) ||
      hr == MF_E_HW_MFT_FAILED_START_STREAMING) return 8;
  return 12;
}

HRESULT enumerate(std::vector<std::wstring> &names, IMFAttributes *attrs) {
  IMFActivate **items = nullptr;
  UINT32 count = 0;
  HRESULT hr = MFEnumDeviceSources(attrs, &items, &count);
  if (FAILED(hr)) return hr;
  for (UINT32 i = 0; i < count; ++i) {
    wchar_t *id = nullptr, *label = nullptr;
    UINT32 length = 0;
    if (SUCCEEDED(items[i]->GetAllocatedString(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK, &id, &length))) {
      items[i]->GetAllocatedString(MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &label, &length);
      names.emplace_back(id);
      names.emplace_back(label ? label : id);
    }
    CoTaskMemFree(label);
    CoTaskMemFree(id);
    items[i]->Release();
  }
  CoTaskMemFree(items);
  return S_OK;
}

constexpr DWORD video_stream = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
bool configure(IMFSourceReader *reader, const Request &wish) {
  ComPtr<IMFMediaType> best, out;
  double score = 1e30;
  for (DWORD i = 0;;++i) {
    ComPtr<IMFMediaType> type;
    if (FAILED(reader->GetNativeMediaType(video_stream, i, &type))) break;
    UINT32 w, h, n, d;
    if (FAILED(MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &w, &h)) ||
        FAILED(MFGetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, &n, &d)) || !d) continue;
    double cost = fabs(double(w)-wish.width)+fabs(double(h)-wish.height)+10*fabs(double(n)/d-wish.rate);
    if (cost < score) { best = type; score = cost; }
  }
  return best && SUCCEEDED(reader->SetCurrentMediaType(video_stream, nullptr, best.Get())) &&
      SUCCEEDED(MFCreateMediaType(&out)) && SUCCEEDED(out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video)) &&
      SUCCEEDED(out->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32)) &&
      SUCCEEDED(reader->SetCurrentMediaType(video_stream, nullptr, out.Get()));
}

// MF RGB32 has an unused alpha byte. Negative stride stores the bottom row first.
bool unpack(const BYTE *data, DWORD len, int w, int h, LONG stride, std::vector<BYTE> &pixels) {
  const auto pitch = static_cast<uint64_t>(std::abs(int64_t(stride)));
  if (w <= 0 || h <= 0 || w > 16384 || h > 16384 || pitch < 4ULL*w ||
      pitch*(h-1)+4ULL*w > len) return false;
  pixels.resize(size_t(w)*h*4);
  for (int y=0;y<h;++y) {
    const BYTE *row = data + (stride < 0 ? h-1-y : y)*pitch;
    auto *dst = pixels.data() + size_t(y)*w*4;
    memcpy(dst, row, size_t(w)*4);
    for (int x=0;x<w;++x) dst[x*4+3] = 255;
  }
  return true;
}

int capture(Session c, uint64_t epoch, Request wish) {
  { std::lock_guard guard(c->lock); if (epoch != c->turn) return 4; }
  ComPtr<IMFAttributes> attrs;
  ComPtr<IMFMediaSource> source;
  ComPtr<IMFSourceReader> reader;
  if (FAILED(MFCreateAttributes(&attrs, 2)) ||
      FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID)) ||
      FAILED(attrs->SetString(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK, wish.id.c_str()))) return 12;
  HRESULT hr = MFCreateDeviceSource(attrs.Get(), &source);
  if (FAILED(hr)) return error_code(hr);
  {
    std::unique_lock guard(c->lock);
    if (epoch != c->turn) { guard.unlock(); source->Shutdown(); return 4; }
    c->active = source;
    c->deadline = GetTickCount64() + 8000;
    c->report(2);
  }
  if (FAILED(MFCreateAttributes(&attrs, 1)) ||
      FAILED(attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE))) return 9;
  hr = MFCreateSourceReaderFromMediaSource(source.Get(), attrs.Get(), &reader);
  if (FAILED(hr)) return error_code(hr);
  if (!configure(reader.Get(),wish)) return 9;
  ComPtr<IMFMediaType> actual;
  UINT32 w,h,n=0,d=0;
  if (FAILED(reader->GetCurrentMediaType(video_stream, &actual)) ||
      FAILED(MFGetAttributeSize(actual.Get(), MF_MT_FRAME_SIZE, &w,&h)) ||
      !w || !h || w > 16384 || h > 16384) return 9;
  MFGetAttributeRatio(actual.Get(), MF_MT_FRAME_RATE, &n,&d);
  LONG stride = static_cast<LONG>(MFGetAttributeUINT32(actual.Get(), MF_MT_DEFAULT_STRIDE, UINT32(-LONG(w*4))));
  std::vector<BYTE> pixels;
  for (;;) {
    { std::lock_guard guard(c->lock); if (c->turn != epoch) return 4; }
    ComPtr<IMFSample> sample;
    DWORD flags = 0;
    hr = reader->ReadSample(video_stream, 0, nullptr, &flags, nullptr, &sample);
    if (FAILED(hr)) return error_code(hr);
    if (flags & (MF_SOURCE_READERF_ERROR | MF_SOURCE_READERF_ENDOFSTREAM)) return 7;
    if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) return 10;
    if (!sample) continue;
    ComPtr<IMFMediaBuffer> buf;
    BYTE *data = nullptr;
    DWORD len = 0;
    if (FAILED(sample->ConvertToContiguousBuffer(&buf)) || FAILED(buf->Lock(&data,nullptr,&len))) return 12;
    bool ok = unpack(data,len,int(w),int(h),stride,pixels);
    buf->Unlock();
    if (!ok) return 9;
    std::lock_guard guard(c->lock);
    if (epoch != c->turn) return 4;
    if (c->status != 3) {
      c->w = int(w); c->h = int(h); c->fps = d ? int(round(double(n)/d)) : 0;
      c->report(3);
    }
    if (c->writer && !nb_win_camera_frame(c->writer, ++c->seq, pixels.data(),int(w),int(h))) return 10;
  }
}
void stream(Session c, uint64_t epoch, Request request) {
  HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT started = SUCCEEDED(com) ? MFStartup(MF_VERSION) : com;
  int result = FAILED(started) ? 9 : capture(c, epoch, std::move(request));
  {
    std::lock_guard guard(c->lock);
    if (epoch == c->turn) c->stop(result);
  }
  if (SUCCEEDED(started)) MFShutdown();
  if (SUCCEEDED(com)) CoUninitialize();
}

void monitor(Session c) {
  HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  if (FAILED(com) || FAILED(MFStartup(MF_VERSION))) {
    std::lock_guard guard(c->lock);
    c->unsupported = true;
    c->stop(9);
    if (SUCCEEDED(com)) CoUninitialize();
    return;
  }
  uint64_t started = 0, refresh = 0;
  ComPtr<IMFAttributes> attr;
  if (SUCCEEDED(MFCreateAttributes(&attr,1))) {
    attr->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID);
  }
  for (;;) {
    auto now = GetTickCount64();
    if (now >= refresh && attr) {
      std::vector<std::wstring> names;
      if (SUCCEEDED(enumerate(names, attr.Get()))) {
        std::lock_guard guard(c->lock);
        if (names != c->names) {
          c->names = std::move(names);
          if (c->status == 3 && !c->connected())
            c->stop(7);
          else c->report(c->status);
        }
      } else {
        std::lock_guard guard(c->lock);
        if (c->status == 0) c->report(12);
      }
      refresh = now + 1000;
    }
    std::unique_lock guard(c->lock);
    if (c->turn != started && c->active) {
      auto previous = std::move(c->active);
      guard.unlock();
      previous->Shutdown();
      continue;
    }
    if (!c->app) break;
    if (c->status >= 1 && c->status <= 3 && c->hidden()) c->stop(5);
    if (c->status == 2 && now >= c->deadline) c->stop(11);
    if (c->status == 1 && c->turn != started) {
      started = c->turn;
      if (c->request.id.empty() && !c->names.empty()) c->request.id = c->names.front();
      if (!c->connected()) c->stop(7);
      else std::thread(stream,c,started,c->request).detach();
    }
    c->wake.wait_for(guard,std::chrono::milliseconds(c->active || c->status == 1 ? 100 : 1000));
  }
  attr.Reset();
  MFShutdown();
  CoUninitialize();
}
} // namespace

extern "C" int64_t nb_camera_watch(int64_t app, uint32_t win) {
  auto c = std::make_shared<Camera>();
  c->app = reinterpret_cast<NbWinAppContext *>(app);
  if (!c->app) return 0;
  {
    NbWinSrwReadGuard guard(&c->app->windows_lock);
    auto it = c->app->windows.find(win);
    if (it == c->app->windows.end()) return 0;
    c->window = it->second->hwnd;
  }
  std::thread(monitor,c).detach();
  return reinterpret_cast<int64_t>(new Session(c));
}

extern "C" void nb_camera_open(int64_t h, const wchar_t *id, int len, int w,int height,int rate,int hide) {
  auto &c = camera(h);
  std::lock_guard guard(c.lock);
  c.request = {std::wstring(id, size_t(len)),w,height,rate,hide != 0};
  c.stop(c.unsupported ? 9 : 1);
}

extern "C" int nb_camera_read(int64_t h,int i) {
  auto &c = camera(h);
  std::lock_guard guard(c.lock);
  if (i < 0) return c.changed;
  if (!i) {
    c.changed = false;
    c.snapshot = c.names;
    c.fields[0] = c.status;
    c.fields[1] = c.w;
    c.fields[2] = c.h;
    c.fields[3] = c.fps;
    c.fields[4] = int(c.names.size()/2);
  }
  return c.fields[i];
}

extern "C" int nb_camera_text(int64_t h,int i,char *buf,int cap) {
  const auto &s = camera(h).snapshot.at(size_t(i));
  return WideCharToMultiByte(CP_UTF8,0,s.data(),int(s.size()),buf,cap,nullptr,nullptr);
}

extern "C" void nb_camera_attach(int64_t h,int64_t writer) {
  auto &c = camera(h);
  std::lock_guard guard(c.lock);
  if (c.status != 3) return;
  if (c.writer) nb_frames_release(c.writer);
  nb_frames_retain(writer);
  c.writer = writer;
}
extern "C" void nb_camera_stop(int64_t h) {
  auto &c = camera(h);
  std::lock_guard guard(c.lock);
  c.stop(4);
}
extern "C" void nb_camera_close(int64_t h) {
  auto c = *reinterpret_cast<Session *>(h);
  delete reinterpret_cast<Session *>(h);
  std::lock_guard guard(c->lock);
  c->app = nullptr;
  c->stop(4);
}
