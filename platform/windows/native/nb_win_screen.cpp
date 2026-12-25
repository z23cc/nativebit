#define _WIN32_WINNT 0x0A00
#include "nb_win_render_internal.h"
#include "../../common/nb_frames.h"
#include <dxgi1_2.h>
#include <d2d1_1.h>
#include <shobjidl.h>
#include <windows.graphics.directx.direct3d11.interop.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Graphics.h>
#include <winrt/Windows.Graphics.DirectX.h>
#include <winrt/Windows.Graphics.DirectX.Direct3D11.h>
#include <winrt/Windows.Graphics.Capture.h>
#include <algorithm>
#include <chrono>
#include <mutex>
#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "d2d1.lib")
#pragma comment(lib, "d3d11.lib")

namespace screen {
using namespace winrt::Windows::Graphics::Capture;
using winrt::Windows::Graphics::SizeInt32;
using winrt::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
using Microsoft::WRL::ComPtr;
using winrt::check_hresult;
constexpr auto format = winrt::Windows::Graphics::DirectX::DirectXPixelFormat::B8G8R8A8UIntNormalized;

SizeInt32 fit(SizeInt32 size, int side) {
  double scale = std::min(1., double(side) / std::max(size.Width, size.Height));
  return {std::max(1, int(round(size.Width * scale))), std::max(1, int(round(size.Height * scale)))};
}

struct Run {
  winrt::handle wake{CreateEventW(nullptr, FALSE, FALSE, nullptr)};
  std::atomic<bool> ended{false};
  void signal() { SetEvent(wake.get()); }
};

struct Session {
  std::mutex lock;
  NbWinAppContext *app = nullptr;
  HWND window = nullptr;
  std::shared_ptr<Run> run;
  int state = 0, w = 0, h = 0, fps = 0, fields[4]{};
  bool changed = false;
  int64_t writer = 0;
  uint64_t seq = 0;
#ifdef NB_SCREEN_TEST
  std::atomic<unsigned> observed{0};
#endif
  void report(int status) {
    state = status;
    changed = true;
    if (app) nb_win_window_notify_surface_changed(app);
  }
  void detach() {
    if (writer) nb_frames_release(writer);
    writer = 0;
  }
  void stop(int status) {
    if (run) run->signal();
    run.reset();
    detach();
    report(status);
  }
};
using Handle = std::shared_ptr<Session>;
Session &get(int64_t h) { return **reinterpret_cast<Handle *>(h); }

using Span = winrt::Windows::Foundation::TimeSpan;
struct Pacer {
  Span step, due{};
  Span wait(Span now) const { return now + step/2 < due ? due - now : Span{}; }
  void advance(Span now) {
    if (now > due + step/2) due = now; // Restart after an idle gap, never catch up in bursts.
    due += step;
  }
};

struct Slot {
  ComPtr<ID3D11Texture2D> image;
  ComPtr<IDXGIKeyedMutex> mutex;
  winrt::handle handle;
  bool acquire(ID3D11Device *gpu, SizeInt32 size) {
    D3D11_TEXTURE2D_DESC desc{};
    if (image) image->GetDesc(&desc);
    if (desc.Width != UINT(size.Width) || desc.Height != UINT(size.Height)) {
      desc.Width = UINT(size.Width); desc.Height = UINT(size.Height);
      desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
      desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
      desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
      desc.MiscFlags = D3D11_RESOURCE_MISC_SHARED_NTHANDLE | D3D11_RESOURCE_MISC_SHARED_KEYEDMUTEX;
      check_hresult(gpu->CreateTexture2D(&desc, nullptr, image.ReleaseAndGetAddressOf()));
      ComPtr<IDXGIResource1> resource;
      check_hresult(image.As(&resource));
      check_hresult(image.As(&mutex));
      check_hresult(resource->CreateSharedHandle(nullptr, DXGI_SHARED_RESOURCE_READ | DXGI_SHARED_RESOURCE_WRITE,
                                                 nullptr, handle.put()));
    }
    HRESULT hr = mutex->AcquireSync(0, 0);
    if (hr == WAIT_TIMEOUT) return false;
    if (hr != S_OK) throw winrt::hresult_error(E_FAIL);
    return true;
  }
};

// All immediate-context work stays on the capture device. Only keyed NT
// handles cross to the renderer, which owns key 1 until finish_frame.
struct Copier {
  ComPtr<ID3D11Device> gpu;
  ComPtr<ID3D11DeviceContext> context;
  ComPtr<ID2D1DeviceContext> draw;
  IDirect3DDevice device{nullptr};

  Slot slots[3];
  unsigned index = 0;
  explicit Copier(int64_t app) {
    ComPtr<IDXGIAdapter> adapter;
    if (!nb_host_app_is_warp(app)) {
      ComPtr<IDXGIDevice> renderer;
      auto host = nb_win_surface_device(app);
      if (!host) throw winrt::hresult_error(E_FAIL);
      check_hresult(host.As(&renderer));
      check_hresult(renderer->GetAdapter(&adapter));
    }
    check_hresult(D3D11CreateDevice(adapter.Get(), adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_WARP,
        nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT, nullptr, 0, D3D11_SDK_VERSION, &gpu, nullptr, &context));
    ComPtr<IDXGIDevice> dxgi;
    check_hresult(gpu.As(&dxgi));
    winrt::com_ptr<::IInspectable> wrapper;
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(), wrapper.put()));
    device = wrapper.as<IDirect3DDevice>();
    ComPtr<ID2D1Device> d2d;
    check_hresult(D2D1CreateDevice(dxgi.Get(), nullptr, &d2d));
    check_hresult(d2d->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &draw));
  }
  Slot *copy(Direct3D11CaptureFrame const &frame, SizeInt32 size) {
    auto access = frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
    ComPtr<ID3D11Texture2D> source;
    check_hresult(access->GetInterface(IID_PPV_ARGS(source.GetAddressOf())));
    Slot *slot = nullptr;
    for (int i = 0; i < 3; ++i) {
      auto &candidate = slots[index++ % 3];
      if (candidate.acquire(gpu.Get(), size)) { slot = &candidate; break; }
    }
    if (!slot) return nullptr;
    auto &result = slot->image;
    if (size.Width == frame.ContentSize().Width && size.Height == frame.ContentSize().Height) {
      context->CopyResource(result.Get(), source.Get());
    } else {
      ComPtr<IDXGISurface> src, dst;
      check_hresult(source.As(&src));
      check_hresult(result.As(&dst));
      ComPtr<ID2D1Bitmap1> image, target;
      auto props = D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
          D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_IGNORE), 96.0f, 96.0f);
      check_hresult(draw->CreateBitmapFromDxgiSurface(src.Get(), &props, &image));
      props.bitmapOptions = D2D1_BITMAP_OPTIONS_TARGET;
      check_hresult(draw->CreateBitmapFromDxgiSurface(dst.Get(), &props, &target));
      auto rect = D2D1::RectF(0, 0, float(size.Width), float(size.Height));
      draw->SetTarget(target.Get());
      draw->BeginDraw();
      draw->DrawBitmap(image.Get(), &rect, 1.0f, D2D1_INTERPOLATION_MODE_LINEAR, nullptr, nullptr);
      HRESULT hr = draw->EndDraw();
      draw->SetTarget(nullptr);
      check_hresult(hr);
    }
    check_hresult(slot->mutex->ReleaseSync(1));
    return slot;
  }
};

int failure() {
  HRESULT hr = winrt::to_hresult().value;
  if (hr == RO_E_CLOSED) return 4;
  if (hr == E_ACCESSDENIED || hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return 6;
  if (hr == E_NOINTERFACE || hr == REGDB_E_CLASSNOTREG) return 9;
  return 12;
}

winrt::fire_and_forget capture(Handle c, std::shared_ptr<Run> run, GraphicsCaptureItem item,
                               int side, int fps, bool cursor) {
  Direct3D11CaptureFramePool pool{nullptr};
  GraphicsCaptureSession session{nullptr};
  int status = 4;
  try {
    std::unique_ptr<Copier> copier;
    {
      std::lock_guard guard(c->lock);
      if (run != c->run) co_return;
      if (!item) { c->stop(6); co_return; }
      copier = std::make_unique<Copier>(reinterpret_cast<int64_t>(c->app));
      c->fps = fps;
      c->report(2);
    }
    co_await winrt::resume_background();
    auto size = item.Size();
    auto closed = item.Closed(winrt::auto_revoke, [run](auto const &, auto const &) {
      run->ended = true;
      run->signal();
    });
    auto start = [&] {
      pool = Direct3D11CaptureFramePool::CreateFreeThreaded(copier->device, format, 3, size);
      session = pool.CreateCaptureSession(item);
      session.IsCursorCaptureEnabled(cursor);
      pool.FrameArrived([run](auto const &, auto const &) { run->signal(); });
      session.StartCapture();
#ifdef NB_SCREEN_TEST
      std::fprintf(stderr, "WGC started %dx%d\n", size.Width, size.Height);
#endif
    };
    start();
    auto timestamp = [] {
      return std::chrono::duration_cast<Span>(std::chrono::steady_clock::now().time_since_epoch());
    };
    Span refresh{};
    Pacer pace{Span{10000000 / fps}};
    Span delay = std::chrono::seconds(10);
    Direct3D11CaptureFrame frame{nullptr};
    for (;;) {
      bool ready = co_await winrt::resume_on_signal(run->wake.get(), delay);
      delay = std::chrono::seconds(10);
      {
        std::lock_guard guard(c->lock);
        if (c->run != run || run->ended) break;
        if (!ready && !refresh.count() && c->state == 2) { status = 11; break; }
      }
      // Coalesced events may cover several images. Keep the newest until
      // its deadline, even if the compositor never sends another event.
      for (int i = 0; i < 3; ++i) {
        auto latest = pool.TryGetNextFrame();
        if (!latest) break;
#ifdef NB_SCREEN_TEST
        ++c->observed;
#endif
        if (frame) frame.Close();
        frame = std::move(latest);
      }
      auto actual = frame ? frame.ContentSize() : SizeInt32{};
      if (actual.Width <= 0 || actual.Height <= 0) {
        if (frame) { frame.Close(); frame = nullptr; }
        if (!refresh.count()) continue;
        auto remaining = refresh - timestamp();
        if (remaining.count() > 0) { delay = remaining; continue; }
        // Recreate discards queued frames. Request one fresh first frame
        // from the selected item only if the resize ended in silence.
        refresh = {};
        session.Close();
        session = nullptr;
        pool.Close();
        pool = nullptr;
        {
          std::lock_guard guard(c->lock);
          if (c->run != run || run->ended) break;
        }
        start();
        continue;
      }
      refresh = {};
      // A frame on its way during a resize tells the new size and still has the old buffer.
      auto buffer = frame.Surface().Description();
      if (actual.Width != size.Width || actual.Height != size.Height ||
          buffer.Width != size.Width || buffer.Height != size.Height) {
        frame.Close();
        frame = nullptr;
        size = actual;
        pool.Recreate(copier->device, format, 3, size);
#ifdef NB_SCREEN_TEST
        std::fprintf(stderr, "WGC resized pool %dx%d\n", size.Width, size.Height);
#endif
        delay = std::chrono::milliseconds(100);
        refresh = timestamp() + delay;
        pace.due = {};
        continue;
      }
      auto output = fit(actual, side);
      {
        std::lock_guard guard(c->lock);
        if (c->run != run) break;
        if (c->state != 3 || c->w != output.Width || c->h != output.Height) {
          c->detach();
          c->w = output.Width; c->h = output.Height;
          c->report(3);
        }
        if (!c->writer) continue;
      }
      // MSVC steady_clock uses QueryPerformanceCounter.
      auto now = timestamp();
      if (auto wait = pace.wait(now); wait.count() > 0) { delay = wait; continue; }
      auto slot = copier->copy(frame, output);
      if (!slot) { delay = std::chrono::milliseconds(1); continue; }
      std::lock_guard guard(c->lock);
      if (c->run != run) break;
      int result = nb_frames_offer(c->writer, ++c->seq, NB_FRAME_D3D, slot->handle.get(),
                                   [](void *, int32_t){}, nullptr);
      if (result == NB_FRAME_BUSY || result == NB_FRAME_CLOSED) {
        // An unaccepted offer has no consumer to release key 0.
        slot->image.Reset();
        if (result == NB_FRAME_CLOSED) c->detach();
        else delay = std::chrono::milliseconds(1);
        continue;
      }
      if (result != NB_FRAME_OK) { status = 10; break; }
      pace.advance(now);
      frame.Close();
      frame = nullptr;
    }
  } catch (...) { status = failure(); }
  try { if (session) session.Close(); } catch (...) {}
  try { if (pool) pool.Close(); } catch (...) {}
  std::lock_guard guard(c->lock);
  if (c->run == run) c->stop(run->ended ? 4 : status);
}

winrt::fire_and_forget pick(Handle c, std::shared_ptr<Run> run, int side, int fps, bool cursor) {
  try {
    GraphicsCapturePicker picker;
    check_hresult(picker.as<IInitializeWithWindow>()->Initialize(c->window));
    auto item = co_await picker.PickSingleItemAsync();
    capture(c, run, item, side, fps, cursor);
  } catch (...) {
    std::lock_guard guard(c->lock);
    if (run == c->run) c->stop(failure());
  }
}
} // namespace screen

extern "C" int64_t nb_screen_watch(int64_t app, uint32_t win) {
  auto c = std::make_shared<screen::Session>();
  c->app = reinterpret_cast<NbWinAppContext *>(app);
  if (!c->app) return 0;
  NbWinSrwReadGuard guard(&c->app->windows_lock);
  auto it = c->app->windows.find(win);
  if (it == c->app->windows.end()) return 0;
  c->window = it->second->hwnd;
  return reinterpret_cast<int64_t>(new screen::Handle(c));
}
extern "C" void nb_screen_pick(int64_t h, int side, int fps, int cursor) {
  auto c = *reinterpret_cast<screen::Handle *>(h);
  auto run = std::make_shared<screen::Run>();
  {
    std::lock_guard guard(c->lock);
    c->stop(1);
    c->run = run;
  }
  screen::pick(c, run, side, fps, cursor != 0);
}
extern "C" int nb_screen_read(int64_t h, int i) {
  auto &c = screen::get(h);
  std::lock_guard guard(c.lock);
  if (i < 0) return c.changed;
  if (!i) {
    c.changed = false;
    c.fields[0] = c.state; c.fields[1] = c.w; c.fields[2] = c.h; c.fields[3] = c.fps;
  }
  return c.fields[i];
}
extern "C" void nb_screen_attach(int64_t h, int64_t f) {
  auto &c = screen::get(h);
  std::lock_guard guard(c.lock);
  if (c.state != 3 || c.fields[1] != c.w || c.fields[2] != c.h) return;
  if (c.writer) nb_frames_release(c.writer);
  nb_frames_retain(f);
  c.writer = f;
  c.run->signal();
}
extern "C" void nb_screen_stop(int64_t h) {
  auto &c = screen::get(h);
  std::lock_guard guard(c.lock);
  c.stop(4);
}
extern "C" void nb_screen_close(int64_t h) {
  auto c = *reinterpret_cast<screen::Handle *>(h);
  delete reinterpret_cast<screen::Handle *>(h);
  std::lock_guard guard(c->lock);
  c->app = nullptr;
  c->stop(4);
}
