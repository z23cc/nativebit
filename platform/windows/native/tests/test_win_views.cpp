#include "../nb_win_views.h"
#include <dwmapi.h>
#include <cmath>
#include <cstdio>
#include <cstdlib>

#define CHECK(c)                                                         \
  do {                                                                   \
    if (!(c)) {                                                          \
      std::fprintf(stderr, "WIN_VIEWS_FAIL line=%d %s\n", __LINE__, #c); \
      std::exit(1);                                                      \
    }                                                                    \
  } while (0)

namespace {
struct Picture {
  NbFrameHeader header{};
  NbCmdWire commands[4]{{NB_CMD_PUSH_CLIP, 128, 24, 272, 160, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 0, 1, 0, 0, 0, 0, 0},
                        {NB_CMD_POP_CLIP, 0, 0, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 1, 3, 0, 0, 0, 0, 0}};
  NbQuad quads[4]{};
};

NbQuad box(float x, float y, float w, float h, float r, uint32_t fill) {
  NbQuad q{};
  q.x = x;
  q.y = y;
  q.w = w;
  q.h = h;
  q.r_tl = q.r_bl = q.r_tr = q.r_br = r;
  q.fill_rgba = fill;
  return q;
}

int submit(int64_t handle, float x, bool stage, uint32_t id = 1) {
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  Picture p;
  auto& h = p.header;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1;
  h.frame_id = id;
  h.clear_rgba = 0xff483326;
  h.viewport_w_px = win->width_px;
  h.viewport_h_px = win->height_px;
  h.scale_factor = win->scale_factor;
  h.cmd_count = 4;
  h.quad_count = 4;
  h.cmd_offset = offsetof(Picture, commands);
  h.quad_offset = offsetof(Picture, quads);
  h.total_bytes = sizeof(p);
  p.quads[0] = box(x, 32, 240, 132, 24, 0xff0077ee);
  p.quads[1] = box(200, 84, 136, 66, 10, 0x66000000);
  p.quads[2] = box(218, 102, 99, 8, 4, 0xff653c19);
  p.quads[3] = box(218, 122, 68, 8, 4, 0xff885638);
  if (stage) {
    const float left = x < 128 ? 128 : x;
    const float values[]{
        x, 32, 240, 132, left, 32, x + 240 - left, 132, 1, 1, left, 32, x + 240 - left, 132, 0};
    nb_views_begin(handle, id, win->metrics_gen.load(), h.scale_factor);
    CHECK(nb_views_place(handle, 1, 99, 1, 0, values, 15));
  }
  return nb_host_window_submit(handle, reinterpret_cast<const uint8_t*>(&p), sizeof(p));
}

void capture(HWND hwnd) {
  POINT origin{};
  CHECK(ClientToScreen(hwnd, &origin));
  constexpr int w = 400, h = 192;
  BITMAPINFO info{};
  auto& b = info.bmiHeader;
  b.biSize = sizeof(b);
  b.biWidth = w;
  b.biHeight = -h;
  b.biPlanes = 1;
  b.biBitCount = 32;
  HDC screen = GetDC(nullptr), dc = CreateCompatibleDC(screen);
  void* data = nullptr;
  HBITMAP image = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &data, nullptr, 0);
  CHECK(image);
  HGDIOBJ old = SelectObject(dc, image);
  bool seen = false;
  const auto deadline = GetTickCount64() + 10000;
  do {
    MSG msg{};
    while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
      TranslateMessage(&msg);
      DispatchMessageW(&msg);
    }
    DwmFlush();
    CHECK(GetForegroundWindow() == hwnd);
    CHECK(BitBlt(dc, 0, 0, w, h, screen, origin.x, origin.y, SRCCOPY | CAPTUREBLT));
    GdiFlush();
    auto pixel = [&](int x, int y) { return static_cast<unsigned*>(data)[y * w + x] & 0xffffffu; };
    unsigned bg = pixel(20, 20), inside = pixel(160, 72), menu = pixel(232, 95), arc = pixel(309, 34);
    auto grey = [](unsigned c) { return std::abs(int(c & 255u) - 203) <= 4; };
    if (bg == 0x263348 && inside == 0xffffff && grey(menu) && grey(menu >> 8) && grey(menu >> 16) &&
        arc == bg && pixel(122, 72) == bg && pixel(310, 72) == inside && pixel(319, 72) == bg) {
      std::printf("WARP bg=%06x hole=%06x menu=%06x corner=%06x\n", bg, inside, menu, arc);
      seen = true;
      break;
    }
    Sleep(20);
  } while (GetTickCount64() < deadline);
  if (!seen) {
    auto pixel = [&](int x, int y) { return static_cast<unsigned*>(data)[y * w + x] & 0xffffffu; };
    std::fprintf(stderr, "WARP bg=%06x hole=%06x menu=%06x arc=%06x left=%06x inside=%06x right=%06x\n",
                 pixel(20, 20), pixel(160, 72), pixel(232, 95), pixel(309, 34), pixel(122, 72),
                 pixel(310, 72), pixel(319, 72));
  }
  CHECK(seen);
  BITMAPFILEHEADER bmp{};
  bmp.bfType = 0x4d42;
  bmp.bfOffBits = sizeof(bmp) + sizeof(b);
  bmp.bfSize = bmp.bfOffBits + w * h * 4;
  HANDLE file =
      CreateFileW(L"_build/windows/views.bmp", GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr);
  CHECK(file != INVALID_HANDLE_VALUE);
  DWORD n;
  CHECK(WriteFile(file, &bmp, sizeof(bmp), &n, nullptr));
  CHECK(WriteFile(file, &b, sizeof(b), &n, nullptr));
  CHECK(WriteFile(file, data, w * h * 4, &n, nullptr));
  CloseHandle(file);
  SelectObject(dc, old);
  DeleteObject(image);
  DeleteDC(dc);
  ReleaseDC(nullptr, screen);
}
}  // namespace

int main() {
  auto app = nb_host_app_create_warp();
  CHECK(app);
  auto handle = nb_host_window_create(app, nullptr, 0, 440, 240);
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win && !win->views);
  CHECK(submit(handle, 132, false) == NB_SUBMIT_ACCEPTED && !win->views);
  nb_host_window_destroy(handle);
  handle = nb_host_window_create(app, nullptr, 0, 440, 240);
  win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win && nb_views_enable(handle) && !nb_views_enable(handle));
  const uint8_t name[] = "EDIT";
  CHECK(nb_views_create(handle, 1, 99, name, 4) >= 0);
  auto edit = FindWindowExW(win->hwnd, nullptr, L"EDIT", nullptr);
  CHECK(edit);
  SetWindowTextW(edit, L"         NativeBit    Windows");
  CHECK(submit(handle, 132, true) == NB_SUBMIT_ACCEPTED);
  auto check = [&](LONG x) {
    RECT r{};
    CHECK(GetWindowRect(edit, &r));
    MapWindowPoints(nullptr, win->hwnd, reinterpret_cast<POINT*>(&r), 2);
    CHECK(r.left == x && r.top == 32 && r.right == x + 240);
  };
  check(132);
  win->force_next_submit_retry = true;
  CHECK(submit(handle, 72, true, 2) == NB_SUBMIT_RETRY);
  check(132);
  CHECK(submit(handle, 72, false, 3) == NB_SUBMIT_RETRY);
  check(132);
  CHECK(submit(handle, 72, false, 2) == NB_SUBMIT_ACCEPTED);
  check(72);
  wchar_t runner[64]{};
  if (GetEnvironmentVariableW(L"RUNNER_ENVIRONMENT", runner, 64) &&
      wcscmp(runner, L"github-hosted") == 0) {
    SetWindowPos(win->hwnd, HWND_TOPMOST, 30, 30, 0, 0, SWP_NOSIZE);
    nb_host_window_show(handle);
    capture(win->hwnd);
  }
  CHECK(SetWindowPos(win->hwnd, nullptr, 0, 0, 560, 350, SWP_NOMOVE | SWP_NOZORDER));
  CHECK(submit(handle, 80, true, 4) == NB_SUBMIT_ACCEPTED);
  check(80);
  CHECK(nb_host_app_simulate_device_lost(app));
  CHECK(submit(handle, 90, true, 5) == NB_SUBMIT_RETRY);
  CHECK(nb_host_app_recover_device(app));
  CHECK(submit(handle, 90, true, 6) == NB_SUBMIT_ACCEPTED);
  check(90);
  nb_host_window_destroy(handle);
  nb_host_app_destroy(app);
  std::puts("WIN_VIEWS_TEST_PASS");
}
