#include <cstdio>
#define NB_SCREEN_TEST
#include "../nb_win_screen.cpp"
#include <windows.graphics.capture.interop.h>
#include "../../../common/tests/video_pixels.h"

#define CHECK(expr) do { if (!(expr)) { \
  fprintf(stderr, "WIN_SCREEN_FAIL line=%d %s\n", __LINE__, #expr); exit(1); \
} } while (0)

using ScreenClock = std::chrono::steady_clock;

static void wait_for(int64_t h, const char *phase, auto ready,
                     ScreenClock::time_point until = ScreenClock::now() + std::chrono::seconds(15)) {
  for (;;) {
    bool done = ready();
    if (ScreenClock::now() >= until) {
      auto &c = screen::get(h);
      std::lock_guard guard(c.lock);
      fprintf(stderr, "WIN_SCREEN_FAIL %s state=%d size=%dx%d frames=%u offers=%llu writer=%d\n",
              phase, c.state, c.w, c.h, c.observed.load(), static_cast<unsigned long long>(c.seq),
              int(c.writer != 0));
      exit(1);
    }
    if (done) return;
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
    Sleep(10);
  }
}

static void cadence() {
  using screen::Span;
  for (int fps : {30, 60}) {
    screen::Pacer pace{Span{10000000 / fps}};
    int count = 0;
    for (int i = 0; i < 600; ++i) {
      // 60 Hz with alternating 1 ms jitter.
      Span now{10000000LL * i / 60 + (i % 2) * 10000};
      if (pace.wait(now).count() == 0) { pace.advance(now); ++count; }
    }
    CHECK(std::abs(count - fps * 10) <= 1);
    auto start = Span{200000000};
    pace.advance(start);
    auto last = start + std::chrono::milliseconds(5);
    CHECK(pace.wait(last).count() > 0 && last + pace.wait(last) == pace.due);
  }
}

static COLORREF tint = RGB(255, 0, 0);
static int marker = 0;

static LRESULT CALLBACK paint(HWND window, UINT msg, WPARAM w, LPARAM l) {
  if (msg != WM_PAINT) return DefWindowProcW(window, msg, w, l);
  PAINTSTRUCT ps{};
  auto dc = BeginPaint(window, &ps);
  RECT rect{};
  GetClientRect(window, &rect);
  auto brush = reinterpret_cast<HBRUSH>(GetStockObject(DC_BRUSH));
  // Each half once: the system can take a picture between two fills.
  RECT right = rect;
  rect.right = right.left = rect.right / 2;
  SetDCBrushColor(dc, RGB(0, 0, 255));
  FillRect(dc, &right, brush);
  SetDCBrushColor(dc, tint);
  FillRect(dc, &rect, brush);
  RECT stripe{marker, 120, marker + 4, 140};
  SetDCBrushColor(dc, RGB(255, 255, 255));
  FillRect(dc, &stripe, brush);
  EndPaint(window, &ps);
  return 0;
}

static void repaint(HWND window, COLORREF color) {
  tint = color;
  marker = (marker + 7) % 500;
  CHECK(RedrawWindow(window, nullptr, nullptr, RDW_INVALIDATE | RDW_UPDATENOW));
  GdiFlush();
}

static void concurrent_frames(HWND window, int64_t app, int64_t h, int64_t writer) {
  uint32_t own[2], shared[2];
  CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, own));
  CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, shared));
  std::vector<uint32_t> pixels(320 * 180, 0xfff6bc89u);
  std::fill_n(pixels.begin() + 320 * 60, 320 * 60, 0xfffff6c9u);
  std::fill_n(pixels.begin() + 320 * 120, 320 * 60, 0xff23485cu);
  CHECK(nb_host_surface_upload_bgra8(app, own[0], own[1], reinterpret_cast<const uint8_t *>(pixels.data()),
                                    320 * 180 * 4, 320, 180, 1280));
  auto place = [&] { return nb_frames_poll(writer) && nb_frames_place(writer, shared[0], shared[1]); };
  wait_for(h, "first picture", place);
  const int red[][5] = {{40, 40, 255, 0, 0}, {260, 120, 0, 0, 255}};
  CHECK(check_video_pixels(app, shared, red, 2));
  int received = 0;
  for (int i = 0; i < 60; ++i) {
    repaint(window, RGB(255, 0, 0));
    CHECK(video_pixels(app, own));
    if (place()) {
      ++received;
      CHECK(check_video_pixels(app, shared, red, 2));
    }
    Sleep(10);
  }
  CHECK(received >= 2);
  repaint(window, RGB(255, 255, 0));
  Sleep(5);
  repaint(window, RGB(0, 255, 0));
  const int green[][5] = {{40, 40, 0, 255, 0}, {260, 120, 0, 0, 255}};
  wait_for(h, "quiet picture", [&] { return place() && check_video_pixels(app, shared, green, 2); });
  CHECK(video_pixels(app, own));
  nb_host_surface_destroy(app, shared[0], shared[1]);
  nb_host_surface_destroy(app, own[0], own[1]);
  puts("WIN_SCREEN_SCALE_AND_QUIET_PASS");
}

static int64_t resized_picture(int64_t app, int64_t h, int64_t previous, int width, int height,
                               ScreenClock::time_point until) {
  nb_frames_close(previous);
  auto writer = nb_frames_new(app, width, height);
  CHECK(writer);
  uint32_t shared[2];
  CHECK(nb_host_surface_create(app, width, height, NB_SURFACE_STORAGE_SHARED, shared));
  nb_screen_attach(h, writer);
  // The system may first send a picture from between the new size and the next paint.
  const int pixels[][5] = {{40, 40, 0, 255, 0}, {260, 120, 0, 0, 255}};
  wait_for(h, "resized picture", [&] {
    return nb_frames_poll(writer) && nb_frames_place(writer, shared[0], shared[1]) &&
           check_video_pixels(app, shared, pixels, 2);
  }, until);
  nb_host_surface_destroy(app, shared[0], shared[1]);
  return writer;
}

int main() {
  cadence();
  winrt::init_apartment();
  using screen::GraphicsCaptureItem;
  auto app = nb_host_app_create_warp();
  CHECK(app && nb_host_app_is_warp(app));
  {
    screen::Copier copier(app);
    CHECK(copier.gpu.Get() != nb_win_surface_device(app).Get());
  }
  auto c = std::make_shared<screen::Session>();
  auto h = reinterpret_cast<int64_t>(new screen::Handle(c));
  c->app = reinterpret_cast<NbWinAppContext *>(app);
  c->run = std::make_shared<screen::Run>();
  screen::capture(c, c->run, nullptr, 320, 30, true);
  CHECK(nb_screen_read(h, 0) == 6);
  CHECK(screen::fit({900, 1200}, 400).Width == 300);
  if (screen::GraphicsCaptureSession::IsSupported()) {
    // Only this test can supply an item. Its only source is its own window.
    WNDCLASSW cls{};
    cls.style = CS_HREDRAW | CS_VREDRAW;
    cls.lpfnWndProc = paint;
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpszClassName = L"NativeBitScreenTest";
    CHECK(RegisterClassW(&cls));
    HWND window = CreateWindowExW(0, cls.lpszClassName, L"NativeBit screen test", WS_POPUP | WS_VISIBLE,
        0, 0, 640, 360, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    CHECK(window);
    UpdateWindow(window);
    auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    winrt::check_hresult(interop->CreateForWindow(window, winrt::guid_of<GraphicsCaptureItem>(), winrt::put_abi(item)));
    c->run = std::make_shared<screen::Run>();
    screen::capture(c, c->run, item, 320, 10, false);
    wait_for(h, "initial size", [&]{ return nb_screen_read(h, 0) != 2; });
    fprintf(stderr, "WGC state=%d\n", nb_screen_read(h, 0));
    CHECK(nb_screen_read(h, 0) == 3 && nb_screen_read(h, 1) == 320);
    auto writer = nb_frames_new(app, 320, nb_screen_read(h, 2));
    CHECK(writer);
    nb_screen_attach(h, writer);
    concurrent_frames(window, app, h, writer);
    auto until = ScreenClock::now() + std::chrono::milliseconds(500);
    CHECK(MoveWindow(window, 0, 0, 240, 480, TRUE));
    wait_for(h, "portrait size", [&] {
      return nb_screen_read(h, 0) == 3 && nb_screen_read(h, 2) == 320 && nb_screen_read(h, 1) == 160;
    }, until);
    writer = resized_picture(app, h, writer, 160, 320, until);
    until = ScreenClock::now() + std::chrono::milliseconds(500);
    CHECK(MoveWindow(window, 0, 0, 960, 540, TRUE));
    wait_for(h, "landscape size", [&] {
      return nb_screen_read(h, 0) == 3 && nb_screen_read(h, 1) == 320 && nb_screen_read(h, 2) == 180;
    }, until);
    writer = resized_picture(app, h, writer, 320, 180, until);
    puts("WIN_SCREEN_RESIZE_PASS");
    CHECK(DestroyWindow(window));
    wait_for(h, "item closed", [&]{ return nb_screen_read(h, 0) == 4; });
    nb_frames_close(writer);
    puts("WIN_SCREEN_WINDOW_PASS");
  } else {
    puts("GraphicsCaptureSession unsupported on this desktop");
  }
  nb_screen_close(h);
  nb_host_app_destroy(app);
  puts("WIN_SCREEN_PASS");
}
