#include "../nb_win_screen.cpp"
#include <windows.graphics.capture.interop.h>
#include <cstdio>

#define CHECK(expr) do { if (!(expr)) { \
  fprintf(stderr, "WIN_SCREEN_FAIL line=%d %s\n", __LINE__, #expr); exit(1); \
} } while (0)

static void wait_for(auto ready) {
  auto until = GetTickCount64() + 15000;
  while (!ready()) {
    CHECK(GetTickCount64() < until);
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
    Sleep(10);
  }
}

int main() {
  winrt::init_apartment();
  using screen::GraphicsCaptureItem;
  auto app = nb_host_app_create_warp();
  CHECK(app);
  auto c = std::make_shared<screen::Session>();
  auto h = reinterpret_cast<int64_t>(new screen::Handle(c));
  c->app = reinterpret_cast<NbWinAppContext *>(app);
  c->run = std::make_shared<screen::Run>();
  screen::capture(c, c->run, nullptr, 320, 30, true);
  CHECK(nb_screen_read(h, 0) == 6);
  CHECK(screen::fit({900, 1200}, 400).Width == 300);
  if (screen::GraphicsCaptureSession::IsSupported()) {
    // Only this test can supply an item. Its only source is its own window.
    HWND window = CreateWindowExW(0, L"STATIC", L"NativeBit screen test", WS_POPUP | WS_VISIBLE,
        0, 0, 640, 360, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    CHECK(window);
    UpdateWindow(window);
    auto interop = winrt::get_activation_factory<GraphicsCaptureItem, IGraphicsCaptureItemInterop>();
    GraphicsCaptureItem item{nullptr};
    winrt::check_hresult(interop->CreateForWindow(window, winrt::guid_of<GraphicsCaptureItem>(), winrt::put_abi(item)));
    c->run = std::make_shared<screen::Run>();
    screen::capture(c, c->run, item, 320, 30, false);
    wait_for([&]{ return nb_screen_read(h, 0) != 2; });
    fprintf(stderr, "WGC state=%d\n", nb_screen_read(h, 0));
    CHECK(nb_screen_read(h, 0) == 3 && nb_screen_read(h, 1) == 320);
    auto writer = nb_frames_new(app, 320, nb_screen_read(h, 2));
    CHECK(writer);
    nb_screen_attach(h, writer);
    CHECK(nb_frames_poll(writer));
    CHECK(MoveWindow(window, 0, 0, 240, 480, TRUE));
    wait_for([&]{ return nb_screen_read(h, 0) == 3 && nb_screen_read(h, 2) == 320; });
    nb_frames_close(writer);
    CHECK(DestroyWindow(window));
    wait_for([&]{ return nb_screen_read(h, 0) == 4; });
    puts("WIN_SCREEN_WINDOW_PASS");
  } else {
    puts("GraphicsCaptureSession unsupported on this desktop");
  }
  nb_screen_close(h);
  nb_host_app_destroy(app);
  puts("WIN_SCREEN_PASS");
}
