#define _WIN32_WINNT 0x0A00
#include "nb_win_render_internal.h"
#include "../../common/nb_frames.h"
#include <d3d10.h>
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

bool nb_win_screen_frame(int64_t, uint64_t, ID3D11Texture2D *);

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
  ComPtr<ID3D11Texture2D> pending;
  void report(int status) {
    state = status;
    changed = true;
    if (app) nb_win_window_notify_surface_changed(app);
  }
  void detach() {
    if (writer) nb_frames_release(writer);
    writer = 0;
    pending.Reset();
  }
  void stop(int status) {
    if (run) run->signal();
    run.reset();
    detach();
    report(status);
  }
  void send() {
    if (writer && pending) {
      if (!nb_win_screen_frame(writer, ++seq, pending.Get())) stop(10);
      pending.Reset();
    }
  }
};
using Handle = std::shared_ptr<Session>;
Session &get(int64_t h) { return **reinterpret_cast<Handle *>(h); }

// Keep the frame pool independent of the UI thread. Only owned textures
// cross into the existing latest-frame queue, even on a static desktop.
struct Copier {
  ComPtr<ID3D11Device> gpu;
  ComPtr<ID3D11DeviceContext> context;
  ComPtr<ID2D1DeviceContext> draw;
  IDirect3DDevice device{nullptr};

  explicit Copier(int64_t app) {
    gpu = nb_win_surface_device(app);
    if (!gpu) throw winrt::hresult_error(E_FAIL);
    ComPtr<ID3D10Multithread> guard;
    check_hresult(gpu.As(&guard));
    guard->SetMultithreadProtected(TRUE);
    gpu->GetImmediateContext(&context);
    ComPtr<IDXGIDevice> dxgi;
    check_hresult(gpu.As(&dxgi));
    winrt::com_ptr<::IInspectable> wrapper;
    check_hresult(CreateDirect3D11DeviceFromDXGIDevice(dxgi.Get(), wrapper.put()));
    device = wrapper.as<IDirect3DDevice>();
    ComPtr<ID2D1Device> d2d;
    check_hresult(D2D1CreateDevice(dxgi.Get(), nullptr, &d2d));
    check_hresult(d2d->CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE, &draw));
  }
  ComPtr<ID3D11Texture2D> copy(Direct3D11CaptureFrame const &frame, SizeInt32 size) {
    auto access = frame.Surface().as<::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess>();
    ComPtr<ID3D11Texture2D> source, result;
    check_hresult(access->GetInterface(IID_PPV_ARGS(source.GetAddressOf())));
    D3D11_TEXTURE2D_DESC desc{};
    desc.Width = UINT(size.Width); desc.Height = UINT(size.Height);
    desc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
    desc.MipLevels = desc.ArraySize = desc.SampleDesc.Count = 1;
    desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
    check_hresult(gpu->CreateTexture2D(&desc, nullptr, &result));
    if (size.Width == frame.ContentSize().Width && size.Height == frame.ContentSize().Height) {
      context->CopyResource(result.Get(), source.Get());
    } else {
      ComPtr<IDXGISurface> src, dst;
      check_hresult(source.As(&src));
      check_hresult(result.As(&dst));
      ComPtr<ID2D1Bitmap1> image, target;
      auto props = D2D1::BitmapProperties1(D2D1_BITMAP_OPTIONS_NONE,
          D2D1::PixelFormat(desc.Format, D2D1_ALPHA_MODE_IGNORE), 96.0f, 96.0f);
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
    return result;
  }
};

int failure() {
  HRESULT hr = winrt::to_hresult().value;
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
    pool = Direct3D11CaptureFramePool::CreateFreeThreaded(copier->device, format, 2, size);
    session = pool.CreateCaptureSession(item);
    session.IsCursorCaptureEnabled(cursor);
    pool.FrameArrived([run](auto const &, auto const &) { run->signal(); });
    session.StartCapture();
    ULONGLONG next = 0;
    for (;;) {
      bool ready = co_await winrt::resume_on_signal(run->wake.get(), std::chrono::seconds(10));
      {
        std::lock_guard guard(c->lock);
        if (c->run != run || run->ended) break;
        if (!ready && c->state == 2) { status = 11; break; }
      }
      auto frame = pool.TryGetNextFrame();
      if (!frame) continue;
      auto actual = frame.ContentSize();
      if (actual.Width <= 0 || actual.Height <= 0) continue;
      if (actual.Width != size.Width || actual.Height != size.Height) {
        frame.Close();
        size = actual;
        pool.Recreate(copier->device, format, 2, size);
        next = 0;
        continue;
      }
      auto now = GetTickCount64();
      if (now < next) continue;
      next = now + ULONGLONG(1000 / fps);
      auto output = fit(actual, side);
      auto image = copier->copy(frame, output);
      frame.Close();
      std::lock_guard guard(c->lock);
      if (c->run != run) break;
      if (c->state != 3 || c->w != output.Width || c->h != output.Height) {
        c->detach();
        c->w = output.Width; c->h = output.Height;
        c->report(3);
      }
      c->pending = std::move(image);
      c->send();
    }
  } catch (...) { status = failure(); }
  try { if (session) session.Close(); } catch (...) {}
  try { if (pool) pool.Close(); } catch (...) {}
  std::lock_guard guard(c->lock);
  if (c->run == run) c->stop(status);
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
  c.send();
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
