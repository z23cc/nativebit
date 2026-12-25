#include "../nb_win_views.h"
#include <dwmapi.h>
#include <xinput.h>
#include <chrono>
#include <ole2.h>
#include <uiautomation.h>
#include <wrl/implements.h>
std::weak_ptr<void> nb_win_test_drag_state(int64_t);
int32_t nb_win_uia_test_notification_count(NbWinWindowContext*);
IRawElementProviderFragmentRoot* nb_win_uia_test_root(NbWinWindowContext* win);
using Microsoft::WRL::ComPtr;
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <process.h>
#include <string>

#define CHECK(c)                                                         \
  do {                                                                   \
    if (!(c)) {                                                          \
      std::fprintf(stderr, "WIN_VIEWS_FAIL line=%d %s\n", __LINE__, #c); \
      std::exit(1);                                                      \
    }                                                                    \
  } while (0)

namespace {
int failures;
volatile LONG waited;
HRESULT WINAPI noDisplay() {
  InterlockedIncrement(&waited);
  return E_FAIL;
}
HRESULT WINAPI slowDisplay() {
  Sleep(500);
  return S_OK;
}
void waitTest(NbWinViews& views) {
  LARGE_INTEGER hz{}, start{}, end{};
  QueryPerformanceFrequency(&hz);
  for (auto wait : {noDisplay, slowDisplay}) {
    views.flush = wait;
    QueryPerformanceCounter(&start);
    views.pace();
    QueryPerformanceCounter(&end);
    double ms = 1000. * double(end.QuadPart - start.QuadPart) / double(hz.QuadPart);
    std::printf("pacing %s %.2fms\n", wait == noDisplay ? "immediate failure" : "timeout", ms);
    CHECK(ms >= 10 && ms < 350 && waited == 1);
  }
  views.flush = nullptr;
}
#define EXPECT(expr)                                              \
  do {                                                            \
    if (!(expr)) {                                                \
      ++failures;                                                 \
      std::fprintf(stderr, "VIEWS_RED %d %s\n", __LINE__, #expr); \
    }                                                             \
  } while (0)
void pump(NbWinViews* views, DWORD ms = 60) {
  auto deadline = GetTickCount64() + ms;
  do {
    MSG m{};
    while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) {
      if (views && views->translate(m)) continue;
      TranslateMessage(&m);
      DispatchMessageW(&m);
    }
    Sleep(1);
  } while (GetTickCount64() < deadline);
}
COLORREF pixelNow(HWND w, int x, int y) {
  POINT pt{x, y};
  ClientToScreen(w, &pt);
  HDC dc = GetDC(nullptr);
  auto rgb = GetPixel(dc, pt.x, pt.y);
  ReleaseDC(nullptr, dc);
  std::printf("WARP immediate (%d,%d) colorref=%06lx\n", x, y, rgb);
  return rgb;
}
struct Picture {
  NbFrameHeader header{};
  NbCmdWire commands[4]{{NB_CMD_PUSH_CLIP, 128, 24, 272, 160, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 0, 1, 0, 0, 0, 0, 0},
                        {NB_CMD_POP_CLIP, 0, 0, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 1, 4, 0, 0, 0, 0, 0}};
  NbQuad quads[5]{};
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

int submit(int64_t handle, float x, bool stage, uint32_t id = 1, bool caret = false) {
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
  h.quad_count = 5;
  h.cmd_offset = offsetof(Picture, commands);
  h.quad_offset = offsetof(Picture, quads);
  h.total_bytes = sizeof(p);
  p.quads[0] = box(x, 32, 240, 132, 24, win->pass_through ? 0x80ffffff : 0xff0077ee);
  if (x == -300) {
    p.commands[0].w1 = 0;
    p.quads[0].w = 400;
    const float a[]{x, 32, 400, 132, 0, 32, 100, 132, 1, 2, 0, 32, 100, 132, 0};
    nb_views_begin(handle, id, win->metrics_gen.load(), h.scale_factor);
    CHECK(nb_views_place(handle, 1, 99, 1, 0, a, 15));
  }
  p.quads[1] = box(200, 84, 136, 66, 10, 0x66000000);
  p.quads[2] = box(218, 102, 99, 8, 4, 0xff653c19);
  p.quads[3] = box(218, 122, 68, 8, 4, 0xff885638);
  p.quads[4] = box(440, 240, 1, 20, 0, caret ? 0xffffffff : 0);
  if (stage) {
    const float left = x < 128 ? 128 : x;
    const float values[]{
        x, 32, 240, 132, left, 32, x + 240 - left, 132, 1, 1, left, 32, x + 240 - left, 132, 0};
    nb_views_begin(handle, id, win->metrics_gen.load(), h.scale_factor);
    CHECK(nb_views_place(handle, 1, 99, 1, 0, values, 15));
  }
  return nb_host_window_submit(handle, reinterpret_cast<const uint8_t*>(&p), sizeof(p));
}

// What the engine sends for two panels that blur, one over the control and one below it. The first
// is flat, on every host: the window has a hole there. The other reads nothing of the control.
struct BlurPicture {
  NbFrameHeader header{};
  NbCmdWire commands[4]{{NB_CMD_DRAW_QUAD_RANGE, 0, 1, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 1, 2, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 3, 1, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 4, 1, 0, 0, 0, 0, 0}};
  NbQuad quads[5]{};
};
struct BlurEntry {
  NbSidecarHeader header{};
  NbSidecarEntry entry{};
};

void blurredPanels(int64_t handle, uint32_t id) {
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  BlurPicture p;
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
  h.quad_count = 5;
  h.cmd_offset = offsetof(BlurPicture, commands);
  h.quad_offset = offsetof(BlurPicture, quads);
  h.total_bytes = sizeof(p);
  p.quads[0] = box(132, 32, 240, 132, 0, 0xff0077ee);
  p.quads[1] = box(0, 164, 100, 76, 0, 0xffffffff);
  p.quads[2] = box(100, 164, 100, 76, 0, 0xff000000);
  p.quads[3] = box(40, 184, 120, 44, 0, 0xff0000ff);
  p.quads[4] = box(300, 100, 110, 40, 0, 0xff60a040);
  BlurEntry s;
  s.header.magic = NB_SIDECAR_MAGIC;
  s.header.version = NB_SIDECAR_VERSION;
  s.header.frame_id = id;
  s.header.required_caps = NB_CAP_BACKDROP_BLUR;
  s.header.entry_count = 1;
  s.header.total_bytes = sizeof(s);
  const float sigma = 6;
  s.entry = {2, NB_EXT_BACKDROP_BLUR, {0, 22, 166, 156, 74, 2 | 0xffff0000u, 0, id, 0, 0}};
  std::memcpy(&s.entry.p[0], &sigma, sizeof(sigma));
  const float values[]{132, 32, 240, 132, 132, 32, 240, 132, 1, 1, 132, 32, 240, 132, 0};
  nb_views_begin(handle, id, win->metrics_gen.load(), h.scale_factor);
  CHECK(nb_views_place(handle, 1, 99, 0, 0, values, 15));
  CHECK(nb_host_window_submit_ext(handle, reinterpret_cast<const uint8_t*>(&p), sizeof(p),
                                  reinterpret_cast<const uint8_t*>(&s),
                                  sizeof(s)) == NB_SUBMIT_ACCEPTED);
  auto grey = [&](int x, int want) {
    const auto c = pixelNow(win->hwnd, x, 206);
    for (int shift : {0, 8, 16}) EXPECT(std::abs(int((c >> shift) & 255u) - want) <= 5);
  };
  // Half a pixel to either side of the edge between white and black, and far from it.
  grey(50, 255);
  grey(99, 136);
  grey(100, 119);
  grey(150, 0);
  EXPECT(pixelNow(win->hwnd, 160, 72) == 0xffffff);
  EXPECT(pixelNow(win->hwnd, 320, 120) == 0x60a040);
  EXPECT(pixelNow(win->hwnd, 395, 120) == 0x60a040);
}

void capture(HWND hwnd, int right = 312) {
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
    unsigned bg = pixel(20, 20), inside = pixel(160, 72), menu = pixel(232, 95),
             arc = pixel(right - 3, 34);
    auto grey = [](unsigned c) { return std::abs(int(c & 255u) - 203) <= 4; };
    if (bg == 0x263348 && inside == 0xffffff && grey(menu) && grey(menu >> 8) && grey(menu >> 16) &&
        arc == bg && pixel(122, 72) == bg && pixel(right - 2, 72) == inside &&
        pixel(right + 7, 72) == bg) {
      std::printf("WARP bg=%06x hole=%06x menu=%06x corner=%06x\n", bg, inside, menu, arc);
      seen = true;
      break;
    }
    Sleep(20);
  } while (GetTickCount64() < deadline);
  if (!seen) {
    auto pixel = [&](int x, int y) { return static_cast<unsigned*>(data)[y * w + x] & 0xffffffu; };
    std::fprintf(stderr, "WARP bg=%06x hole=%06x menu=%06x arc=%06x left=%06x inside=%06x right=%06x\n",
                 pixel(20, 20), pixel(160, 72), pixel(232, 95), pixel(right - 3, 34), pixel(122, 72),
                 pixel(right - 2, 72), pixel(right + 7, 72));
  }
  CHECK(seen);
  BITMAPFILEHEADER bmp{};
  bmp.bfType = 0x4d42;
  bmp.bfOffBits = sizeof(bmp) + sizeof(b);
  bmp.bfSize = bmp.bfOffBits + w * h * 4;
  HANDLE file = CreateFileW(right == 312 ? L"_build/windows/views.bmp" : L"_build/windows/retry.bmp",
                            GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, 0, nullptr);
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
HWND editField, button;
WNDPROC original;
int downs, doubles, wheels, leaves, panelDown, clicks, menus, ncDown;
WNDPROC previousParent;
LRESULT CALLBACK parentProc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_ENTERMENULOOP) {
    ++menus;
    PostMessageW(w, WM_CANCELMODE, 0, 0);
  }
  return CallWindowProcW(previousParent, w, msg, wp, lp);
}
LRESULT CALLBACK fieldProc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_LBUTTONDOWN) ++downs;
  if (msg == WM_LBUTTONDBLCLK) ++doubles;
  if (msg == WM_MOUSELEAVE) ++leaves;
  if (msg == WM_MOUSEMOVE) {
    TRACKMOUSEEVENT t{sizeof(t), TME_LEAVE, w, 0};
    TrackMouseEvent(&t);
  }
  if (msg == WM_MOUSEWHEEL) {
    ++wheels;
    return DefWindowProcW(w, msg, wp, lp);
  }
  return CallWindowProcW(original, w, msg, wp, lp);
}
LRESULT CALLBACK panelProc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_LBUTTONDOWN) ++panelDown;
  if (msg == WM_COMMAND && HIWORD(wp) == BN_CLICKED) ++clicks;
  if (msg == WM_NCHITTEST) {
    POINT pt{short(LOWORD(lp)), short(HIWORD(lp))};
    ScreenToClient(w, &pt);
    if (pt.x >= 112) return HTVSCROLL;
  }
  if (msg == WM_NCLBUTTONDOWN && wp == HTVSCROLL) {
    ++ncDown;
    return 0;
  }
  if (msg == WM_CREATE) {
    auto style = WS_CHILD | WS_VISIBLE | WS_TABSTOP;
    editField =
        CreateWindowExW(0, L"EDIT", L"abcdef", style, 12, 6, 90, 22, w, nullptr, nullptr, nullptr);
    button = CreateWindowExW(0, L"BUTTON", L"OK", style | BS_AUTOCHECKBOX, 10, 35, 52, 22, w, nullptr,
                             nullptr, nullptr);
    original = reinterpret_cast<WNDPROC>(
        SetWindowLongPtrW(editField, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(fieldProc)));
  }
  return DefWindowProcW(w, msg, wp, lp);
}
// An external UIA client asks the window under the point, not the cloaked HWND.
struct Probe {
  POINT point;
  CONTROLTYPEID want;
};
DWORD WINAPI query_edit(void* data) {
  CHECK(SUCCEEDED(CoInitializeEx(nullptr, COINIT_MULTITHREADED)));
  {
    const CLSID automation{0xff48dba4, 0x60ef, 0x4201, {0xaa, 0x87, 0x54, 0x10, 0x3e, 0xef, 0x59, 0x4e}};
    ComPtr<IUIAutomation> client;
    CHECK(SUCCEEDED(CoCreateInstance(automation, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&client))));
    ComPtr<IUIAutomationElement> target;
    auto& probe = *static_cast<Probe*>(data);
    HRESULT hr = client->ElementFromPoint(probe.point, &target);
    CONTROLTYPEID type = 0;
    RECT box{};
    if (target) {
      target->get_CurrentControlType(&type);
      target->get_CurrentBoundingRectangle(&box);
    }
    std::printf("UIA at_point=%08lx type=%d expected=%d bounds=(%ld,%ld,%ld,%ld)\n", hr, type,
                probe.want, box.left, box.top, box.right, box.bottom);
    EXPECT(SUCCEEDED(hr) && type == probe.want);
  }
  CoUninitialize();
  return 0;
}

ComPtr<IRawElementProviderFragment> test_ax(int64_t handle) {
  auto* w = reinterpret_cast<NbWinWindowContext*>(handle);
  struct Ax {
    NbAxHeader h;
    NbAxNodeRecord group;
    wchar_t name[4];
  } ax{};
  ax.h.magic = NB_AX_MAGIC;
  ax.h.version = NB_AX_VERSION_V7;
  ax.h.hdr_bytes = NB_AX_HEADER_BYTES;
  ax.h.node_count = 1;
  ax.h.focused_idx = -1;
  ax.h.str_pool_off = offsetof(Ax, name);
  ax.h.total_bytes = sizeof(ax);
  ax.h.rev_flags = 1;
  ax.group.packed_id = 98;
  ax.group.parent_idx = -1;
  ax.group.role = 1;
  ax.group.flags = NB_AX_NODE_FLAG_ENABLED;
  ax.group.x = 128;
  ax.group.y = 32;
  ax.group.w = 240;
  ax.group.h = 132;
  ax.group.label_cu = 4;
  std::memcpy(ax.name, L"City", 8);
  CHECK(nb_host_window_publish_ax_snapshot(handle, reinterpret_cast<const uint8_t*>(&ax), sizeof(ax)));
  ComPtr<IRawElementProviderFragmentRoot> root;
  root.Attach(nb_win_uia_test_root(w));
  ComPtr<IRawElementProviderHwndOverride> over;
  CHECK(SUCCEEDED(root.As(&over)));
  ComPtr<IRawElementProviderSimple> host;
  CHECK(SUCCEEDED(over->GetOverrideProviderForHwnd(GetParent(editField), &host)) && host);
  ComPtr<IRawElementProviderFragment> top, group, panel;
  CHECK(SUCCEEDED(root.As(&top)));
  CHECK(SUCCEEDED(top->Navigate(NavigateDirection_FirstChild, &group)) && group);
  CHECK(SUCCEEDED(group->Navigate(NavigateDirection_FirstChild, &panel)) && panel);
  POINT pt{};
  CHECK(ClientToScreen(w->hwnd, &pt));
  auto at = [&](int x, int y, int want) {
    ComPtr<IRawElementProviderFragment> hit;
    CHECK(SUCCEEDED(root->ElementProviderFromPoint(pt.x + x, pt.y + y, &hit)) && hit);
    ComPtr<IRawElementProviderSimple> simple;
    CHECK(SUCCEEDED(hit.As(&simple)));
    if (!want) return hit;
    VARIANT type;
    CHECK(SUCCEEDED(simple->GetPropertyValue(UIA_ControlTypePropertyId, &type)) && type.vt == VT_I4 &&
          type.lVal == want);
    return hit;
  };
  at(220, 115, UIA_GroupControlTypeId);
  at(129, 33, UIA_GroupControlTypeId);
  at(160, 120, 0);
  auto hit = at(156, 54, 0);
  UiaRect r{};
  CHECK(SUCCEEDED(hit->get_BoundingRectangle(&r)));
  CHECK(r.left == pt.x + 152 && r.top == pt.y + 44 && r.width == 180 && r.height == 44);
  ComPtr<IRawElementProviderSimple> simple, native;
  CHECK(SUCCEEDED(hit.As(&simple)) && SUCCEEDED(simple->get_HostRawElementProvider(&native)) && native);
  auto queryAt = [&](int x, int y, CONTROLTYPEID expected) {
    Probe query{{pt.x + x, pt.y + y}, expected};
    HANDLE worker = CreateThread(nullptr, 0, query_edit, &query, 0, nullptr);
    CHECK(worker);
    auto deadline = GetTickCount64() + 30000;
    while (WaitForSingleObject(worker, 1) == WAIT_TIMEOUT) {
      CHECK(GetTickCount64() < deadline);
      MSG msg{};
      while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
      }
    }
    CloseHandle(worker);
  };
  queryAt(156, 54, UIA_EditControlTypeId);
  queryAt(160, 120, UIA_CheckBoxControlTypeId);
  HWND wpanel = GetParent(editField);
  const int events = nb_win_uia_test_notification_count(w);
  HWND extra = CreateWindowExW(0, L"BUTTON", L"Extra", WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 73, 28,
                               36, 22, wpanel, nullptr, nullptr, nullptr);
  CHECK(extra);
  pump(w->views);
  EXPECT(nb_win_uia_test_notification_count(w) > events);
  ComPtr<IRawElementProviderSimple> extraProvider;
  EXPECT(SUCCEEDED(over->GetOverrideProviderForHwnd(extra, &extraProvider)) && extraProvider);
  if (extraProvider) {
    ComPtr<IRawElementProviderFragment> fragment;
    CHECK(SUCCEEDED(extraProvider.As(&fragment)));
    CHECK(SetWindowPos(extra, nullptr, 72, 30, 32, 20, SWP_NOZORDER));
    pump(w->views);
    EXPECT(SUCCEEDED(fragment->get_BoundingRectangle(&r)) && r.left == pt.x + 272 && r.width == 64);
    ShowWindow(extra, SW_HIDE);
    pump(w->views);
    EXPECT(FAILED(fragment->get_BoundingRectangle(&r)));
  }
  DestroyWindow(extra);
  pump(w->views);
  std::puts("UIA Group > panel > EDIT at 2x, rounded corner and menu excluded");
  return hit;
}

void input(int64_t handle) {
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  HWND parent = win->hwnd;
  WNDCLASSW wc{};
  wc.lpfnWndProc = panelProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"TestPanel";
  CHECK(RegisterClassW(&wc));
  const uint8_t name[] = "TestPanel";
  CHECK(nb_views_create(handle, 2, 98, name, 9, 0) > 0 && editField && button);
  auto stage = [&](int inert) {
    float values[]{128, 32,  240, 132, 128, 32, 240, 132, 1,  2,   128, 32,  240, 132,
                   1,   128, 32,  240, 132, 24, 24,  24,  24, 200, 84,  136, 66,  0};
    nb_views_begin(handle, 8, win->metrics_gen.load(), win->scale_factor);
    CHECK(nb_views_place(handle, 2, 98, 1, inert, values, 28) > 0);
    CHECK(submit(handle, 128, false, 8) == NB_SUBMIT_ACCEPTED);
  };
  // A slot resumes after submit returns. The very first accepted frame must expose its children.
  nb_views_action(handle, 2, 2);
  CHECK(!IsWindowVisible(editField));
  stage(0);
  nb_views_action(handle, 2, 3);
  auto ax = test_ax(handle);
  auto mouse = [&](UINT msg, int x, int y) {
    SendMessageW(parent, msg, msg == WM_LBUTTONDOWN ? MK_LBUTTON : 0, MAKELPARAM(x, y));
  };
  mouse(WM_LBUTTONDOWN, 156, 54);
  CHECK(downs == 1 && GetFocus() == editField && GetCapture() == editField);
  CHECK(nb_views_focused(handle) == 2);
  float xy[2]{};
  CHECK(nb_views_press(handle, xy) == 1 && xy[0] == 156 / win->scale_factor &&
        !nb_views_press(handle, xy));
  SendMessageW(editField, WM_MOUSEMOVE, MK_LBUTTON, MAKELPARAM(45, 8));
  SendMessageW(editField, WM_LBUTTONUP, 0, MAKELPARAM(45, 8));
  CHECK(GetCapture() == nullptr);
  DWORD sel = static_cast<DWORD>(SendMessageW(editField, EM_GETSEL, 0, 0));
  CHECK(HIWORD(sel) > LOWORD(sel));
  mouse(WM_LBUTTONDOWN, 156, 54);
  CHECK(doubles == 1);
  SendMessageW(editField, WM_LBUTTONUP, 0, MAKELPARAM(2, 5));
  mouse(WM_MOUSEMOVE, 156, 54);
  mouse(WM_MOUSEMOVE, 220, 115);
  CHECK(leaves > 0);
  POINT p{156, 54};
  ClientToScreen(parent, &p);
  SendMessageW(parent, WM_MOUSEWHEEL, MAKEWPARAM(0, WHEEL_DELTA), MAKELPARAM(p.x, p.y));
  CHECK(wheels == 1);
  mouse(WM_LBUTTONDOWN, 220, 115);
  CHECK(GetCapture() == parent);
  mouse(WM_MOUSEMOVE, 156, 54);
  mouse(WM_LBUTTONUP, 156, 54);
  CHECK(downs == 1 && GetFocus() == editField);
  mouse(WM_LBUTTONDOWN, 160, 120);
  CHECK(GetFocus() == button);
  SendMessageW(button, WM_LBUTTONUP, 0, MAKELPARAM(6, 9));
  nb_views_action(handle, 2, 4);
  CHECK(GetFocus() == editField);
  SendMessageW(editField, EM_SETSEL, 1, 3);
  nb_views_action(handle, 2, 6);
  CHECK(GetFocus() == parent);
  nb_views_action(handle, 2, 7);
  CHECK(GetFocus() == editField && SendMessageW(editField, EM_GETSEL, 0, 0) == MAKELONG(1, 3));
  BYTE saved[256]{}, state[256]{};
  CHECK(GetKeyboardState(saved));
  state[VK_CONTROL] = 0x80;
  CHECK(SetKeyboardState(state));
  MSG key{editField, WM_KEYDOWN, 'A', 0, 0, {0, 0}};
  CHECK(win->views->translate(key));
  CHECK(SendMessageW(editField, EM_GETSEL, 0, 0) == MAKELONG(0, 6));
  nb_views_reserve(handle, reinterpret_cast<const uint8_t*>("p"), 1);
  key.wParam = 'P';
  CHECK(!win->views->translate(key) && key.hwnd == parent);
  key.hwnd = editField;
  key.wParam = 'C';
  CHECK(!win->views->translate(key) && key.hwnd == editField);
  nb_views_reserve(handle, reinterpret_cast<const uint8_t*>("."), 1);
  key.wParam = VK_OEM_PERIOD;
  EXPECT(!win->views->translate(key) && key.hwnd == parent);
  key.hwnd = editField;
  key.wParam = VK_DELETE;
  EXPECT(!win->views->translate(key) && key.hwnd == editField);
  key.hwnd = editField;
  state[VK_CONTROL] = 0;
  CHECK(SetKeyboardState(state));
  key.wParam = VK_ESCAPE;
  CHECK(!win->views->translate(key) && key.hwnd == parent);
  MSG tab{editField, WM_KEYDOWN, VK_TAB, 0, 0, {0, 0}};
  CHECK(win->views->translate(tab) && GetFocus() == button);
  tab.hwnd = button;
  CHECK(!win->views->translate(tab) && tab.hwnd == parent);
  nb_views_action(handle, 2, 5);
  CHECK(GetFocus() == button);
  state[VK_SHIFT] = 0x80;
  CHECK(SetKeyboardState(state));
  tab.hwnd = button;
  CHECK(win->views->translate(tab) && GetFocus() == editField);
  tab.hwnd = editField;
  CHECK(!win->views->translate(tab) && tab.hwnd == parent);
  CHECK(SetKeyboardState(saved));
  HWND panel = GetParent(editField);
  HWND hidden =
      CreateWindowExW(0, L"STATIC", L"", WS_CHILD, 0, 0, 30, 30, panel, nullptr, nullptr, nullptr);
  CHECK(hidden && CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_TABSTOP, 0, 0, 20, 20,
                                  hidden, nullptr, nullptr, nullptr));
  nb_views_action(handle, 2, 5);
  EXPECT(GetFocus() == button);
  DestroyWindow(hidden);
  nb_views_action(handle, 2, 4);
  previousParent = reinterpret_cast<WNDPROC>(
      SetWindowLongPtrW(parent, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(parentProc)));
  for (WORD vk : {WORD(VK_MENU), WORD(VK_F10)}) {
    INPUT keys[2]{};
    keys[0].type = keys[1].type = INPUT_KEYBOARD;
    keys[0].ki.wVk = keys[1].ki.wVk = vk;
    keys[1].ki.dwFlags = KEYEVENTF_KEYUP;
    CHECK(SendInput(2, keys, sizeof(INPUT)) == 2);
    pump(win->views);
  }
  EXPECT(menus == 0);
  SetWindowLongPtrW(parent, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(previousParent));
  auto real = [&](int x, int y, bool click) {
    POINT pt{x, y};
    ClientToScreen(parent, &pt);
    CHECK(SetCursorPos(pt.x, pt.y));
    pump(win->views);
    std::printf("real mouse at %d %d hit_parent=%d leaves=%d\n", x, y, WindowFromPoint(pt) == parent,
                leaves);
    EXPECT(WindowFromPoint(pt) == parent);
    if (click) {
      INPUT buttons[2]{};
      buttons[0].type = buttons[1].type = INPUT_MOUSE;
      buttons[0].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
      buttons[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
      CHECK(SendInput(2, buttons, sizeof(INPUT)) == 2);
      pump(win->views);
    }
  };
  real(220, 115, true);
  leaves = 0;
  real(156, 54, false);
  EXPECT(leaves == 0);
  mouse(WM_LBUTTONDOWN, 358, 65);
  EXPECT(ncDown == 1);
  panelDown = 0;
  for (int i = 0; i < 2; ++i) {
    mouse(WM_LBUTTONDOWN, 168, 94);
    mouse(WM_LBUTTONUP, 168, 94);
  }
  EXPECT(panelDown == 2);
  auto groupBox = CreateWindowExW(0, L"BUTTON", L"", WS_CHILD | WS_VISIBLE | BS_GROUPBOX, 2, 28, 66, 36,
                                  panel, nullptr, nullptr, nullptr);
  CHECK(groupBox && SetWindowPos(groupBox, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE));
  clicks = 0;
  mouse(WM_LBUTTONDOWN, 160, 120);
  SendMessageW(GetCapture() ? GetCapture() : groupBox, WM_LBUTTONUP, 0, MAKELPARAM(6, 9));
  EXPECT(clicks == 1);
  DestroyWindow(groupBox);
  EnableWindow(panel, FALSE);
  mouse(WM_LBUTTONDOWN, 156, 54);
  mouse(WM_LBUTTONUP, 156, 54);
  EXPECT(downs == 1);
  EnableWindow(panel, TRUE);
  if (GetCapture()) ReleaseCapture();

  SetFocus(parent);
  stage(1);
  real(157, 54, true);
  UiaRect stale{};
  CHECK(ax->get_BoundingRectangle(&stale) == static_cast<HRESULT>(0x80040201UL));
  CHECK(GetFocus() == parent);
  mouse(WM_LBUTTONDOWN, 156, 54);
  mouse(WM_LBUTTONUP, 156, 54);
  CHECK(downs == 1 && GetFocus() == parent);
  nb_views_action(handle, 2, 1);
  nb_views_action(handle, 2, 0);
  CHECK(!IsWindow(editField));
}
// Exercise the actual NC tracking loop in EDIT, including the window/client origin difference.
void scrollArrow(int64_t handle, HWND first) {
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  const uint8_t cls[] = "EDIT";
  CHECK(nb_views_create(handle, 3, 97, cls, 4, ES_MULTILINE | WS_VSCROLL | WS_BORDER | ES_AUTOVSCROLL) >
        0);
  HWND w = FindWindowExW(win->hwnd, nullptr, L"EDIT", nullptr);
  if (w == first) w = FindWindowExW(win->hwnd, w, L"EDIT", nullptr);
  CHECK(w && w != first);
  std::wstring lines;
  for (int i = 0; i < 50; ++i) lines += L"Line\r\n";
  SetWindowTextW(w, lines.c_str());
  const float a[]{128, 32, 240, 132, 128, 32, 240, 132, 1, 1, 128, 32, 240, 132, 0};
  nb_views_begin(handle, 17, win->metrics_gen.load(), win->scale_factor);
  CHECK(nb_views_place(handle, 3, 97, 1, 0, a, 15));
  CHECK(submit(handle, 128, false, 17) == NB_SUBMIT_ACCEPTED);
  pump(win->views);
  SCROLLBARINFO bar{};
  bar.cbSize = sizeof(bar);
  CHECK(GetScrollBarInfo(w, OBJID_VSCROLL, &bar));
  POINT pt{(bar.rcScrollBar.left + bar.rcScrollBar.right) / 2, bar.rcScrollBar.bottom - 5};
  CHECK(SendMessageW(w, WM_NCHITTEST, 0, MAKELPARAM(pt.x, pt.y)) == HTVSCROLL);
  CHECK(SetCursorPos(pt.x, pt.y));
  const auto before = SendMessageW(w, EM_GETFIRSTVISIBLELINE, 0, 0);
  INPUT clicksSent[2]{};
  clicksSent[0].type = clicksSent[1].type = INPUT_MOUSE;
  clicksSent[0].mi.dwFlags = MOUSEEVENTF_LEFTDOWN;
  clicksSent[1].mi.dwFlags = MOUSEEVENTF_LEFTUP;
  CHECK(SendInput(2, clicksSent, sizeof(INPUT)) == 2);
  pump(win->views);
  const auto after = SendMessageW(w, EM_GETFIRSTVISIBLELINE, 0, 0);
  std::printf("scrollbar EDIT first line %lld -> %lld\n", static_cast<long long>(before),
              static_cast<long long>(after));
  EXPECT(after > before);
  nb_views_action(handle, 3, 1);
  nb_views_action(handle, 3, 0);
}
double cpu_ms() {
  FILETIME start, endTime, kernel, user;
  CHECK(GetProcessTimes(GetCurrentProcess(), &start, &endTime, &kernel, &user));
  auto n = [](FILETIME t) { return (uint64_t(t.dwHighDateTime) << 32) | t.dwLowDateTime; };
  return double(n(kernel) + n(user)) / 10000;
}

void measure(int64_t handle) {
  auto* w = reinterpret_cast<NbWinWindowContext*>(handle);
  RECT r{};
  GetWindowRect(w->hwnd, &r);
  CHECK(SetWindowPos(w->hwnd, HWND_TOPMOST, 10, 10, 1440 + r.right - r.left - w->width_px,
                     900 + r.bottom - r.top - w->height_px, SWP_NOSENDCHANGING));
  nb_host_window_show(handle);
  CHECK(w->width_px == 1440 && w->height_px == 900);
  bool views = w->views != nullptr;
  LARGE_INTEGER hz{}, before{}, after{};
  QueryPerformanceFrequency(&hz);
  constexpr unsigned samples = 32;
  for (int scroll : {0, 1}) {
    auto frame = [&](unsigned i) {
      CHECK(submit(handle, 72.0f + float(scroll * int(i % 2) * 8), views, i + 20, !scroll && i % 2) ==
            NB_SUBMIT_ACCEPTED);
    };
    for (unsigned i = 0; i < 4; ++i) frame(i);
    double cpu = cpu_ms();
    QueryPerformanceCounter(&before);
    for (unsigned i = 0; i < samples; ++i) frame(i + 4);
    QueryPerformanceCounter(&after);
    std::printf("WARP 1440x900 %s %s frames=%u wall=%.3fms process_cpu=%.3fms per frame\n",
                views ? "views" : "opaque", scroll ? "scroll8" : "blink", samples,
                1000.0 * double(after.QuadPart - before.QuadPart) / double(hz.QuadPart) / samples,
                (cpu_ms() - cpu) / samples);
  }
}
struct DropProbe final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IDropTarget> {
  int enters = 0, overs = 0, drops = 0, leaves = 0;
  DWORD offered = 0;
  bool text(IDataObject* data) {
    FORMATETC fmt{CF_UNICODETEXT, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    if (FAILED(data->GetData(&fmt, &medium))) return false;
    auto* p = static_cast<const wchar_t*>(GlobalLock(medium.hGlobal));
    bool ok = p && !wcscmp(p, L"NativeBit");
    if (p) GlobalUnlock(medium.hGlobal);
    ReleaseStgMedium(&medium);
    return ok;
  }
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    offered = *effect;
    if (text(data)) ++enters;
    *effect &= DROPEFFECT_COPY;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    ++overs;
    *effect &= DROPEFFECT_COPY;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override { ++leaves; return S_OK; }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL, DWORD* effect) override {
    if (text(data)) ++drops;
    *effect &= DROPEFFECT_COPY;
    return S_OK;
  }
};

int fileVisits = 0;
int32_t hoverFile(int64_t w, float x, float y, int64_t ptr, int32_t n) {
  if (!n) return 0;
  CHECK(w && x > 0 && y > 0);
  std::string hints(reinterpret_cast<const char*>(ptr), static_cast<size_t>(n));
  CHECK(hints=="text/plain" || hints.substr(0, 8) == std::string("row.txt\0", 8));
  ++fileVisits;
  return 1;
}

void checkFileDrop(int64_t app, int64_t receiver, bool text) {
  for (int i = 0; i < 64; ++i) {
    NbDispatchEntry batch[32]{};
    const int n = nb_host_poll_dispatch(app, 0, batch, 32);
    CHECK(n > 0);
    for (int j = 0; j < n; ++j) {
      const auto &entry = batch[j];
      if (entry.barrier_serial) nb_host_ack_barrier(app, entry.barrier_serial);
      if (entry.channel != NB_DISPATCH_CHAN_HOST_CMD ||
          entry.window_id != nb_host_window_id(receiver)) continue;
      uint32_t meta[4]{};
      uint64_t req = 0;
      float xy[2]{};
      uint8_t buf[256]{};
      int32_t bytes = 0;
      CHECK(nb_host_take_host_command(app, entry.payload_handle, meta, &req, xy, buf, 256, &bytes) == 1);
      CHECK(meta[0] == NB_HOST_CMD_FILES_DROPPED && meta[3] == 1 && xy[0] > 0 && xy[1] > 0);
      CHECK(meta[2] == (text ? 1U : 0U));
      CHECK(bytes > 4 && std::string(reinterpret_cast<char*>(buf+4), static_cast<size_t>(bytes-4)) ==
                          (text ? "NativeBit" : "C:\\NativeBit\\row.txt"));
      std::printf("FILE_DROP_OK visits=%d\n", fileVisits);
      return;
    }
  }
  CHECK(false);
}

void realDrag(int64_t app, int mode) {
  CHECK(SUCCEEDED(OleInitialize(nullptr)));
  auto h = nb_host_window_create(app, nullptr, 0, 320, 200);
  auto* win = reinterpret_cast<NbWinWindowContext*>(h);
  CHECK(win && submit(h, 20, false) == NB_SUBMIT_ACCEPTED);
  CHECK(SetWindowPos(win->hwnd, HWND_TOPMOST, 15, 30, 320, 230, 0));
  nb_host_window_show(h);
  int64_t receiver = 0;
  HWND target;
  auto probe = Microsoft::WRL::Make<DropProbe>();
  if (mode >= 3) {
    fileVisits = 0;
    receiver = nb_host_window_create(app, nullptr, 0, 220, 220);
    CHECK(receiver);
    target = reinterpret_cast<NbWinWindowContext*>(receiver)->hwnd;
    CHECK(SetWindowPos(target, HWND_TOPMOST, 410, 30, 220, 220, 0));
    nb_host_file_hover(receiver, hoverFile);
    CHECK(nb_host_window_set_file_drop(receiver, 1));
    nb_host_window_show(receiver);
  } else {
    target = CreateWindowExW(WS_EX_TOPMOST, L"BUTTON", L"Drop", WS_POPUP | WS_VISIBLE,
                             410, 30, 220, 220, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
    CHECK(target && probe && SUCCEEDED(RegisterDragDrop(target, probe.Get())));
  }
  SetForegroundWindow(win->hwnd);
  auto sendButton = [](DWORD flags) {
    INPUT input{};
    input.type = INPUT_MOUSE;
    input.mi.dwFlags = flags;
    CHECK(SendInput(1, &input, sizeof(INPUT)) == 1);
  };
  CHECK(SetCursorPos(130, 140));
  pump(nullptr);
  CHECK(WindowFromPoint(POINT{130, 140}) == win->hwnd);
  sendButton(MOUSEEVENTF_LEFTDOWN);
  pump(nullptr);
  CHECK(GetCapture() == win->hwnd);
  CHECK(SetCursorPos(370, 140));
  pump(nullptr);
  CHECK(WindowFromPoint(POINT{460, 140}) == target);
  const uint16_t empty = 0;
  const uint8_t byte = 0;
  if (mode == 3) {
    const wchar_t path[] = L"C:\\NativeBit\\row.txt";
    CHECK(nb_host_transfer(h, 1, &byte, 0, reinterpret_cast<const uint16_t*>(path),
                           static_cast<int32_t>(wcslen(path)), &empty, 0) == 1);
  } else {
    CHECK(nb_host_transfer(h, 1, &byte, 0, &empty, 0, reinterpret_cast<const uint16_t*>(L"NativeBit"), 9) == 1);
  }
  auto state = nb_win_test_drag_state(h);
  auto poll = [&] { return nb_host_transfer(h, -1, nullptr, 0, nullptr, 0, nullptr, 0); };
  bool frame = false;
  int x = 460;
  for (auto until = GetTickCount64() + 3000; GetTickCount64() < until && !poll(); ) {
    CHECK(SetCursorPos(x, 140));
    x = 940 - x;
    pump(nullptr, 25);
    if ((receiver ? fileVisits : probe->enters) && !frame)
      frame = submit(h, 70, false, 2) == NB_SUBMIT_ACCEPTED && !poll();
    if (frame && (receiver ? fileVisits > 1 : probe->overs > 0)) break;
  }
  if (mode == 0 || receiver) sendButton(MOUSEEVENTF_LEFTUP);
  if (mode == 1) {
    INPUT esc[2]{};
    esc[0].type = esc[1].type = INPUT_KEYBOARD;
    esc[0].ki.wVk = esc[1].ki.wVk = VK_ESCAPE;
    esc[1].ki.dwFlags = KEYEVENTF_KEYUP;
    CHECK(SendInput(2, esc, sizeof(INPUT)) == 2);
  }
  if (mode == 2) nb_host_window_destroy(h);
  auto result = [&] { return mode == 2 ? (state.expired() ? -1 : 0) : poll(); };
  for (auto until = GetTickCount64() + 3000; !result() && GetTickCount64() < until; ) pump(nullptr, 10);
  std::printf("OLE_DRAG mode=%d enter=%d over=%d drop=%d leave=%d offered=%lu frame=%d result=%d\n",
              mode, probe->enters, probe->overs, probe->drops, probe->leaves, probe->offered, int(frame), result());
  if (receiver) {
    CHECK(frame && fileVisits > 1 && result() == 1);
    checkFileDrop(app, receiver, mode == 4);
    nb_host_window_destroy(receiver);
    nb_host_window_destroy(h);
    OleUninitialize();
    return;
  }
  EXPECT(probe->enters && probe->overs && frame);
  EXPECT(probe->offered == DROPEFFECT_COPY);
  EXPECT(result() == (mode == 0 ? 1 : -1));
  EXPECT(probe->drops == (mode == 0 ? 1 : 0));
  if (mode != 0) sendButton(MOUSEEVENTF_LEFTUP);
  pump(nullptr);
  CHECK(SUCCEEDED(RevokeDragDrop(target)));
  DestroyWindow(target);
  if (mode != 2) nb_host_window_destroy(h);
  OleUninitialize();
}
}  // namespace

#include "../../../common/nb_services.h"
static void test_spelling() {
  const uint16_t text[] = {'t','h','e',' ','m','i','s','p','e','l','l','e','d'};
  const uint16_t lang[] = {'e','n','-','U','S'};
  auto h = nb_spell_start(0, text, 13, lang, 5);
  CHECK(h);
  uint16_t buf[2048]{};
  for (int i = 0; i < 500 && nb_spell_poll(h, buf) < 0; ++i) Sleep(20);
  CHECK(nb_spell_poll(h, buf) >= 4 && buf[0] == 4 && buf[1] == 13);
  nb_spell_drop(h);
}

static void popup_coordinates() {
  struct State {
    int accepted_origin_x = 200, accepted_origin_y = -200;
    float accepted_scale = 1;
    std::vector<NbPopupMap> planes;
  } state;
  struct Box { float x, y, w, h; };
  for (float owner : {1.f, 1.25f, 2.f}) for (float scale : {1.f, 1.25f, 2.f}) {
    state.accepted_scale = owner;
    // An anchor on a second monitor with a negative origin.
    state.planes = {{-320.25f, 30.5f, scale, -1700, -920, 260, 160, false}};
    auto &map = state.planes.front();
    for (int k = 0; k < 2048; ++k) {
      double x = map.left + (k * 19 % 250) + .375;
      double y = map.top + (k * 37 % 150) + .625;
      Box b{0,0,1,1};
      map.point(x,y,b.x,b.y);
      int32_t r[4];
      nb_scene_rect(&state,b,r);
      CHECK(std::abs(r[0]-x) <= .5 && std::abs(r[1]-y) <= .5);
      nb_scene_rect(&state,Box{20,40,1,1},r);
      CHECK(r[0] == 200 + 20 * owner && r[1] == -200 + 40 * owner);
    }
  }
}

static void popup_windows(int64_t app) {
  auto handle = nb_host_window_create(app, nullptr, 0, 300, 180);
  auto *win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win);
  SetWindowPos(win->hwnd, HWND_TOP, 40, 40, 0, 0, SWP_NOSIZE);
  nb_host_window_show(handle);
  SetFocus(win->hwnd);
  pump(nullptr);
  CHECK(GetFocus() == win->hwnd);
  float work[8]{};
  nb_popup_screen(handle,100,100,work);
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  CHECK(GetMonitorInfoW(MonitorFromPoint({100,100},MONITOR_DEFAULTTONEAREST), &info));
  CHECK(work[0] == float(info.rcWork.left) && work[1] == float(info.rcWork.top) &&
        work[2] == float(info.rcWork.right-info.rcWork.left) &&
        work[3] == float(info.rcWork.bottom-info.rcWork.top));
  const float scale = work[4];
  const float x = float(win->width_px) / scale + 24;
  const float y = 20;
  struct Menu {
    NbFrameHeader h{};
    NbCmdWire cmd{NB_CMD_DRAW_QUAD_RANGE,0,1,0,0,0,0,0};
    NbQuad quad{};
  } menu;
  auto &h = menu.h;
  h.magic = NB_FRAME_MAGIC;
  h.version = NB_FRAME_VERSION;
  h.flags = 1;
  h.frame_id = 1;
  h.viewport_w_px = uint32_t(std::lround(120*scale));
  h.viewport_h_px = uint32_t(std::lround(60*scale));
  h.scale_factor = scale;
  h.cmd_count = h.quad_count = 1;
  h.cmd_offset = offsetof(Menu,cmd);
  h.quad_offset = offsetof(Menu,quad);
  h.total_bytes = sizeof(menu);
  menu.quad = box(0,0,120*scale,60*scale,12,0xff0088dd);
  auto stage = [&](int idx, int passive = 0) {
    return nb_popup_stage_plane(handle,idx,x+float(idx*40),y,work[5],work[6],passive,
        reinterpret_cast<const uint8_t*>(&menu),sizeof(menu),nullptr,0);
  };
  uint16_t text[]{'x'};
  nb_host_window_sync_ime_model(handle,1,7,0,text,1,1,0,-1,0);
  CHECK(stage(0));
  auto panel = win->panels.front()->hwnd;
  CHECK(!IsWindowVisible(panel));
  CHECK(submit(handle,132,false) == NB_SUBMIT_ACCEPTED);
  nb_popup_finish(handle,1);
  pump(nullptr);
  CHECK(GetWindow(panel,GW_OWNER) == win->hwnd && GetFocus() == win->hwnd);
  CHECK(IsWindowVisible(panel) && (GetWindowLongPtrW(panel,GWL_STYLE) & WS_POPUP));
  const DWORD ex = DWORD(GetWindowLongPtrW(panel,GWL_EXSTYLE));
  CHECK((ex & WS_EX_NOACTIVATE) && (ex & WS_EX_TOOLWINDOW) && !(ex & WS_EX_APPWINDOW));
  CHECK(SendMessageW(panel,WM_MOUSEACTIVATE,WPARAM(win->hwnd),0) == MA_NOACTIVATE);
  const int px = int(std::lround(40*scale)), py = int(std::lround(20*scale));
  POINT pos{px,py};
  CHECK(ClientToScreen(panel,&pos));
  RECT owner{};
  CHECK(GetWindowRect(win->hwnd,&owner) && !PtInRect(&owner,pos));
  uint8_t data[8192]{};
  SendMessageW(panel,WM_MOUSEMOVE,0,MAKELPARAM(px,py));
  SendMessageW(panel,WM_MOUSEWHEEL,MAKEWPARAM(0,WHEEL_DELTA),MAKELPARAM(pos.x,pos.y));
  bool move = false, wheel = false;
  for (int i=0; i<4 && (!move || !wheel); ++i) {
    int n = nb_host_poll_events(app,0,data,sizeof(data));
    for (int j=0; j+16<=n;) {
      auto *p = data+j;
      uint16_t len;
      uint32_t id;
      std::memcpy(&len,p+2,2);
      std::memcpy(&id,p+4,4);
      CHECK(len >= 16 && j+len <= n);
      if (id == win->window_id && (p[0] == 1 || p[0] == 2)) {
        float xy[2];
        std::memcpy(xy,p+24,sizeof(xy));
        if (std::abs(xy[0]-x-40) < 1 && std::abs(xy[1]-y-20) < 1) {
          if (p[0] == 1 && p[20] == 1) move = true;
          if (p[0] == 2) wheel = true;
        }
      }
      j += len;
    }
  }
  CHECK(move && wheel);
  SendMessageW(panel,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(px,py));
  CHECK(GetCapture() == win->hwnd && GetFocus() == win->hwnd);
  POINT up = pos;
  CHECK(ScreenToClient(win->hwnd,&up));
  SendMessageW(win->hwnd,WM_LBUTTONUP,0,MAKELPARAM(up.x,up.y));
  CHECK(GetCapture() != win->hwnd && GetFocus() == win->hwnd);
  HRGN shape = CreateRectRgn(0,0,0,0);
  CHECK(shape && GetWindowRgn(panel,shape) == ERROR);
  DeleteObject(shape);
  bool painted = false;
  for (int i = 0; i < 40 && !painted; ++i) {
    DwmFlush();
    painted = pixelNow(panel,px,py) == 0x0088dd;
    if (!painted) pump(nullptr,25);
  }
  CHECK(painted && pixelNow(panel,1,1) != 0x0088dd);

  nb_host_window_sync_ime_geometry(handle,7,1,x+40,y+20,2,16,1);
  int32_t caret[4];
  CHECK(nb_win_test_query_tsf_caret_screen_rect(handle,caret,nullptr,nullptr));
  CHECK(std::abs(caret[0]-pos.x) <= 1 && std::abs(caret[1]-pos.y) <= 1);
  struct Ax { NbAxHeader h; NbAxNodeRecord button; } ax{};
  ax.h.magic = NB_AX_MAGIC;
  ax.h.version = NB_AX_VERSION_V7;
  ax.h.hdr_bytes = NB_AX_HEADER_BYTES;
  ax.h.node_count = 1;
  ax.h.focused_idx = 0;
  ax.h.str_pool_off = ax.h.total_bytes = sizeof(ax);
  ax.h.rev_flags = 1;
  ax.button.packed_id = 77;
  ax.button.parent_idx = -1;
  ax.button.row_index = -1;
  ax.button.role = 2;
  ax.button.flags = NB_AX_NODE_FLAG_ENABLED | NB_AX_NODE_FLAG_PRESS | NB_AX_NODE_FLAG_FOCUSED;
  ax.button.x = x;
  ax.button.y = y;
  ax.button.w = 120;
  ax.button.h = 60;
  CHECK(nb_host_window_publish_ax_snapshot(handle,reinterpret_cast<const uint8_t*>(&ax),sizeof(ax)));
  ComPtr<IRawElementProviderFragmentRoot> root;
  root.Attach(nb_win_uia_test_root(win));
  ComPtr<IRawElementProviderFragment> hit, focused;
  CHECK(root && SUCCEEDED(root->ElementProviderFromPoint(pos.x,pos.y,&hit)) && hit);
  CHECK(SUCCEEDED(root->GetFocus(&focused)) && focused);
  for (auto *node : {hit.Get(), focused.Get()}) {
    SAFEARRAY *ids = nullptr;
    CHECK(SUCCEEDED(node->GetRuntimeId(&ids)) && ids);
    LONG index = 2;
    int id = 0;
    CHECK(SUCCEEDED(SafeArrayGetElement(ids,&index,&id)) && id == 77);
    SafeArrayDestroy(ids);
  }
  CHECK(stage(0) && stage(1,1));
  nb_popup_finish(handle,2);
  HWND child = win->panels.back()->hwnd;
  CHECK(IsWindowVisible(child) && (GetWindowLongPtrW(child,GWL_EXSTYLE) & WS_EX_TRANSPARENT));
  for (UINT msg : {WM_CANCELMODE, WM_NCRBUTTONDOWN, WM_ACTIVATEAPP, WM_ACTIVATE}) {
    if (msg == WM_NCRBUTTONDOWN) PostMessageW(win->hwnd,WM_CANCELMODE,0,0);
    SendMessageW(win->hwnd,msg,msg == WM_NCRBUTTONDOWN ? HTCAPTION : 0,0);
    CHECK(!IsWindowVisible(panel) && !IsWindowVisible(child));
    CHECK(nb_popup_take_close(handle) && !nb_popup_take_close(handle));
    CHECK(stage(0));
    nb_popup_finish(handle,1);
    CHECK(panel == win->panels.front()->hwnd && IsWindowVisible(panel));
  }
  win->panels.front()->force_next_submit_retry = true;
  CHECK(!stage(0));
  nb_popup_finish(handle,0);
  CHECK(!IsWindowVisible(panel) && submit(handle,132,false,2) == NB_SUBMIT_ACCEPTED);
  nb_host_window_destroy(handle);
  CHECK(!IsWindow(panel) && !IsWindow(child));
  puts("WIN_POPUP_PASS nonactivating WARP, mouse, wheel, TSF and UIA id=77");
}

// SS_BLACKRECT and SS_WHITERECT use theme colors, not RGB endpoints.
static LRESULT CALLBACK backdropProc(HWND h, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg != WM_PAINT) return DefWindowProcW(h,msg,wp,lp);
  PAINTSTRUCT paint{};
  HDC dc = BeginPaint(h,&paint);
  RECT black{0,0,300,390}, white{300,0,650,390};
  FillRect(dc,&black,reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH)));
  FillRect(dc,&white,reinterpret_cast<HBRUSH>(GetStockObject(WHITE_BRUSH)));
  EndPaint(h,&paint);
  return 0;
}

static HWND backdrop(HWND owner = nullptr) {
  WNDCLASSW cls{};
  cls.hInstance = GetModuleHandleW(nullptr);
  cls.lpfnWndProc = backdropProc;
  cls.lpszClassName = L"NativeBitAlphaFixture";
  CHECK(RegisterClassW(&cls));
  HWND back = CreateWindowExW(owner ? WS_EX_LAYERED : 0,cls.lpszClassName,L"NativeBit alpha fixture",
                              (owner ? WS_CHILD : WS_POPUP)|WS_VISIBLE,
                              0,0,650,390,owner,nullptr,cls.hInstance,nullptr);
  CHECK(back);
  if (owner) CHECK(SetLayeredWindowAttributes(back,0,255,LWA_ALPHA));
  UpdateWindow(back);
  return back;
}

// A window in a different input queue catches HTTRANSPARENT-only implementations.
static int background() {
  auto back = backdrop();
  for (auto end = GetTickCount64() + 30000; IsWindow(back) && GetTickCount64() < end;) pump(nullptr, 15);
  return 0;
}

static COLORREF desktopPixel(HWND hwnd, int x, int y) {
  POINT p{x,y};
  CHECK(ClientToScreen(hwnd,&p));
  HDC screen = GetDC(nullptr), dc = CreateCompatibleDC(screen);
  auto image = CreateCompatibleBitmap(screen,1,1);
  auto old = SelectObject(dc,image);
  CHECK(BitBlt(dc,0,0,1,1,screen,p.x,p.y,SRCCOPY | CAPTUREBLT));
  COLORREF c = GetPixel(dc,0,0);
  SelectObject(dc,old);
  DeleteObject(image);
  DeleteDC(dc);
  ReleaseDC(nullptr,screen);
  return c;
}

static void materials(int64_t app, int64_t handle) {
  auto *win = reinterpret_cast<NbWinWindowContext*>(handle);
  auto back = backdrop();
  pump(nullptr);
  CHECK(desktopPixel(back,160,210) == RGB(0,0,0) && desktopPixel(back,390,210) == RGB(255,255,255));
  CHECK(SetWindowPos(win->hwnd,HWND_TOPMOST,40,40,0,0,SWP_SHOWWINDOW|SWP_NOSIZE));
  pump(nullptr);
  EXPECT(desktopPixel(win->hwnd,160,50) == RGB(238,119,0));
  double v[14] = {1,2,0,0xfffcfaf8};
  auto apply = [&] { return nb_host_window_op(app,win->window_id,22,v,nullptr,0); };
  int prior = 0;
  if (FAILED(DwmGetWindowAttribute(win->hwnd,38,&prior,sizeof(prior)))) {
    if (!apply()) { puts("WIN_MATERIAL_UNSUPPORTED"); return; }
  } else {
    CHECK(apply());
  }
  std::printf("WIN_MATERIAL_REDUCED %d\n",int(win->material.reduced));
  CHECK(!nb_host_window_op(app,win->window_id,13,v,nullptr,0));
  CHECK(GetWindowLongPtrW(win->hwnd,GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP);
  uint32_t frame = 6;
  auto sample = [&](int x) {
    const auto px = desktopPixel(win->hwnd,x,184);
    CHECK(px != CLR_INVALID);
    return px;
  };
  auto draw = [&] {
    CHECK(submit(handle,132,false,frame++) == NB_SUBMIT_ACCEPTED);
    DwmFlush();
    pump(nullptr,250);
  };
  for (int kind : {2,4,3}) for (int dark : {0,1}) {
    v[1] = kind; v[2] = dark; v[3] = dark ? 0xff2a170f : 0xfffcfaf8;
    CHECK(apply());
    float tint = win->material.tint;
    for (int raw : {1,0}) {
      win->material.tint = raw ? 0.f : tint;
      win->material.reduced = false;
      draw();
      for (int white : {0,1}) {
        auto p = sample(white ? 350 : 100);
        std::printf("WIN_MATERIAL %d %d %d %d %d %d %d\n",kind,dark,white,raw,
                    int(GetRValue(p)),int(GetGValue(p)),int(GetBValue(p)));
        if (!raw && !nb_host_prefers_reduced_transparency()) {
          auto linear = [](int value) {
            double x = value / 255.0;
            return x <= .04045 ? x / 12.92 : std::pow((x+.055)/1.055,2.4);
          };
          auto luminance = [&](COLORREF c) {
            return .2126*linear(GetRValue(c))+.7152*linear(GetGValue(c))+.0722*linear(GetBValue(c));
          };
          double text = .05 + luminance(dark ? RGB(241,245,249) : RGB(15,23,42));
          double bg = .05 + luminance(p);
          EXPECT((dark ? text/bg : bg/text) >= 4.5);
        }
      }
    }
  }
  v[6] = 210 / win->scale_factor; v[7] = 300;
  CHECK(apply());
  win->material.reduced = true;
  draw();
  EXPECT(sample(100) == RGB(15,23,42) && sample(350) == RGB(38,51,72));
  SendMessageW(win->hwnd,WM_SETTINGCHANGE,0,0);
  CHECK(win->material.reduced == !!nb_host_prefers_reduced_transparency());
  v[0] = 0;
  CHECK(apply() && !win->material.surface);
  CHECK(GetWindowLongPtrW(win->hwnd,GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP);
  draw();
  std::printf("WIN_MATERIAL_OFF %08lx\n",sample(100));
  EXPECT(sample(100) == RGB(38,51,72));
  v[0] = 1;
  CHECK(apply());
  win->material.reduced = true;
  draw();
  EXPECT(sample(100) == RGB(15,23,42) && sample(350) == RGB(38,51,72));
  std::printf("WIN_MATERIAL_REOPEN %08lx %08lx\n",sample(100),sample(350));
  DestroyWindow(back);
}

static void overlay(int64_t app, int64_t handle, bool hosted) {
  auto *win = reinterpret_cast<NbWinWindowContext*>(handle);
  PROCESS_INFORMATION child{};
  HWND back = nullptr;
  if (hosted) {
    wchar_t exe[MAX_PATH]{}, line[] = L"test_win_views --background";
    CHECK(GetModuleFileNameW(nullptr,exe,MAX_PATH));
    STARTUPINFOW info{};
    info.cb = sizeof(info);
    CHECK(CreateProcessW(exe,line,nullptr,nullptr,FALSE,0,nullptr,nullptr,&info,&child));
    for (int i = 0; i < 100 && !back; ++i) {
      pump(nullptr,20);
      back = FindWindowW(L"NativeBitAlphaFixture",L"NativeBit alpha fixture");
    }
    DWORD pid = 0;
    CHECK(back && GetWindowThreadProcessId(back,&pid) && pid == child.dwProcessId);
    pump(nullptr);
    DwmFlush();
    CHECK(desktopPixel(back,200,90) == RGB(0,0,0) && desktopPixel(back,390,224) == RGB(255,255,255));
  }
  double option[14] = {1};
  CHECK(!nb_host_window_op(app,win->window_id,19,option,nullptr,0));
  CHECK(!nb_host_window_op(app,win->window_id,20,option,nullptr,0));
  SetEnvironmentVariableW(L"NATIVEBIT_D3D11_DAMAGE",L"1");
  CHECK(nb_host_window_op(app,win->window_id,13,option,nullptr,0));
  CHECK(GetWindowLongPtrW(win->hwnd,GWL_EXSTYLE) & WS_EX_LAYERED);
  double conflict[14] = {1,2,0,0xfffcfaf8};
  CHECK(!nb_host_window_op(app,win->window_id,22,conflict,nullptr,0));
  if (hosted) {
    CHECK(SetWindowPos(win->hwnd,HWND_TOPMOST,40,40,440,240,SWP_SHOWWINDOW));
    pump(nullptr);
  }
  CHECK(submit(handle,132,false,2) == NB_SUBMIT_ACCEPTED);
  SetEnvironmentVariableW(L"NATIVEBIT_D3D11_DAMAGE",nullptr);
  auto check = [&](bool covered) {
    if (!hosted) return;
    pump(nullptr);
    DwmFlush();
    CHECK(WindowFromPoint(POINT{70,90}) == back);
    CHECK(WindowFromPoint(POINT{200,90}) == (covered ? win->hwnd : back));
    COLORREF px = desktopPixel(win->hwnd,160,50);
    std::printf("OVERLAY_PIXEL rgb=%08lx covered=%d\n",px,int(covered));
    EXPECT(std::abs(int(GetRValue(px)) - (covered ? 128 : 0)) <= 3);
    EXPECT(std::abs(int(GetGValue(px)) - (covered ? 128 : 0)) <= 3);
    EXPECT(std::abs(int(GetBValue(px)) - (covered ? 128 : 0)) <= 3);
  };
  check(true);
  win->force_next_submit_retry = true;
  CHECK(submit(handle,230,false,3) == NB_SUBMIT_RETRY);
  check(true);
  CHECK(submit(handle,230,false,3) == NB_SUBMIT_ACCEPTED);
  check(false);
  CHECK(submit(handle,230,false,4) == NB_SUBMIT_ACCEPTED);
  option[0] = 0;
  CHECK(nb_host_window_op(app,win->window_id,13,option,nullptr,0));
  CHECK(!(GetWindowLongPtrW(win->hwnd,GWL_EXSTYLE) & WS_EX_LAYERED));
  CHECK(submit(handle,132,false,5) == NB_SUBMIT_ACCEPTED);
  if (!hosted) return;
  pump(nullptr);
  EXPECT(desktopPixel(win->hwnd,160,50) == RGB(238,119,0));
  std::printf("OVERLAY_RESTORED %08lx\n",desktopPixel(win->hwnd,160,50));
  PostMessageW(back,WM_CLOSE,0,0);
  CloseHandle(child.hThread);
  CloseHandle(child.hProcess);
  SetForegroundWindow(win->hwnd);
  pump(nullptr);
  auto panel = nb_host_window_create(app,nullptr,0,200,160);
  CHECK(panel);
  auto ph = reinterpret_cast<NbWinWindowContext*>(panel)->hwnd;
  option[0] = win->window_id;
  CHECK(nb_host_window_op(app,nb_host_window_id(panel),21,option,nullptr,0));
  auto before = GetForegroundWindow();
  nb_host_window_show(panel);
  pump(nullptr);
  CHECK(GetWindow(ph,GW_OWNER) == win->hwnd && GetForegroundWindow() == before);
  CHECK(SendMessageW(ph,WM_MOUSEACTIVATE,reinterpret_cast<WPARAM>(ph),MAKELPARAM(HTCLIENT,WM_LBUTTONDOWN)) == MA_NOACTIVATE);
  SetWindowLongPtrW(ph,GWL_STYLE,WS_POPUP|WS_VISIBLE);
  CHECK(SetWindowPos(ph,HWND_TOPMOST,50,50,320,230,SWP_NOACTIVATE|SWP_FRAMECHANGED));
  CHECK(submit(panel,132,false) == NB_SUBMIT_ACCEPTED);
  pump(nullptr);
  EXPECT(GetForegroundWindow() == before && desktopPixel(ph,160,50) == RGB(238,119,0));
  nb_host_window_destroy(panel);
}

static void ordinary(int64_t app, int64_t handle) {
  auto *win = reinterpret_cast<NbWinWindowContext*>(handle);
  HWND h = win->hwnd;
  CHECK(win->app->composition);
  CHECK(SetWindowPos(h,HWND_TOPMOST,40,40,0,0,SWP_SHOWWINDOW|SWP_NOSIZE));
  auto child = backdrop(h);
  pump(nullptr);
  auto left = desktopPixel(h,160,50), right = desktopPixel(h,350,50);
  std::printf("WARP_CHILD %08lx %08lx\n",left,right);
  EXPECT(left == RGB(0,0,0) && right == RGB(255,255,255));
  CHECK(DestroyWindow(child));
  pump(nullptr);
  EXPECT(desktopPixel(h,160,50) == RGB(238,119,0));
  SendMessageW(h,WM_ENTERSIZEMOVE,0,0);
  CHECK(SetWindowPos(h,HWND_TOPMOST,40,40,640,400,SWP_NOACTIVATE));
  CHECK(submit(handle,132,false,50) == NB_SUBMIT_RETRY);
  pump(nullptr);
  EXPECT(desktopPixel(h,540,320) == RGB(38,51,72));
  SendMessageW(h,WM_EXITSIZEMOVE,0,0);
  CHECK(submit(handle,132,false,51) == NB_SUBMIT_ACCEPTED);
  ShowWindow(h,SW_MINIMIZE);
  CHECK(IsIconic(h));
  ShowWindow(h,SW_RESTORE);
  pump(nullptr);
  CHECK(nb_host_app_simulate_device_lost(app));
  CHECK(submit(handle,132,false,52) == NB_SUBMIT_RETRY);
  CHECK(nb_host_app_recover_device(app));
  SetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS",L"1");
  CHECK(submit(handle,132,false,52) == NB_SUBMIT_ACCEPTED && win->app->composition);
  SetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS",nullptr);
  pump(nullptr);
  EXPECT(desktopPixel(h,160,50) == RGB(238,119,0));
}

static void timing(int64_t app) {
  auto *ctx = reinterpret_cast<NbWinAppContext*>(app);
  CHECK(ctx->composition);
  for (int direct : {1,0}) {
    ctx->composition = direct == 0;
    auto handle = nb_host_window_create(app,nullptr,0,440,240);
    auto *win = reinterpret_cast<NbWinWindowContext*>(handle);
    CHECK(win);
    auto h = win->hwnd;
    CHECK(!!(GetWindowLongPtrW(h,GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP) == ctx->composition);
    std::printf("WARP_CHAIN %s\n",direct ? "HWND" : "composition");
    CHECK(SetWindowPos(h,HWND_TOPMOST,40,40,0,0,SWP_SHOWWINDOW|SWP_NOSIZE));
    pump(nullptr);
    measure(handle);
    // Keep the latency sample wholly on the virtual screen, with no queued
    // presents left from the 1440x900 throughput measurement.
    CHECK(SetWindowPos(h,HWND_TOPMOST,40,40,640,400,SWP_SHOWWINDOW));
    pump(nullptr);
    CHECK(submit(handle,132,false,119) == NB_SUBMIT_ACCEPTED);
    pump(nullptr,150);
    std::printf("WARP_START %08lx\n",desktopPixel(h,160,50));
    LARGE_INTEGER hz{}, begin{}, end{};
    QueryPerformanceFrequency(&hz);
    double total = 0, flushed = 0;
    int samples = 0;
    for (int i=0;i<12;++i) {
      auto want = i%2 ? RGB(238,119,0) : RGB(38,51,72);
      QueryPerformanceCounter(&begin);
      CHECK(submit(handle,i%2 ? 132.f : 230.f,false,120U+i) == NB_SUBMIT_ACCEPTED);
      DwmFlush();
      QueryPerformanceCounter(&end);
      flushed += 1000.0 * double(end.QuadPart-begin.QuadPart) / double(hz.QuadPart);
      auto until = GetTickCount64()+3000;
      auto seen = desktopPixel(h,160,50);
      while (seen != want && GetTickCount64() < until) {
        pump(nullptr,1);
        seen = desktopPixel(h,160,50);
      }
      if (seen != want) {
        std::printf("WARP_TIMEOUT direct=%d frame=%d want=%08lx seen=%08lx\n",direct,i,want,seen);
        break;
      }
      QueryPerformanceCounter(&end);
      ++samples;
      total += 1000.0 * double(end.QuadPart-begin.QuadPart) / double(hz.QuadPart);
    }
    EXPECT(samples == 12);
    if (samples == 12)
      std::printf("WARP_SUBMIT_TO_PIXEL direct=%d mean_ms=%.3f flush_ms=%.3f\n",direct,total/12,flushed/12);
    if (direct) {
      double option[14] = {1};
      CHECK(!nb_host_window_op(app,win->window_id,13,option,nullptr,0));
      option[1] = 2; option[3] = 0xfffcfaf8;
      CHECK(!nb_host_window_op(app,win->window_id,22,option,nullptr,0));
    }
    nb_host_window_destroy(handle);
  }
}

// Every viewport report carries WindowMoved (signal 6), so show may repeat it.
// The last one is the client origin in screen points: ClientToScreen divided by
// the scale of the window's display.
static void origin_after_show() {
  auto app = nb_host_app_create_warp();
  CHECK(app);
  auto handle = nb_host_window_create(app, nullptr, 0, 320, 200);
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win && win->hwnd);
  nb_host_window_show(handle);
  uint8_t buf[8192];
  const int32_t n = nb_host_poll_events(app, 0, buf, sizeof(buf));
  CHECK(n > 0);
  int found = 0;
  float gotX = 0, gotY = 0;
  for (int32_t off = 0; off + 32 <= n;) {
    uint16_t kind = 0, len = 0;
    std::memcpy(&kind, buf + off, 2);
    std::memcpy(&len, buf + off + 2, 2);
    CHECK(len >= 32);
    if (kind == 4) {
      uint32_t skind = 0, bits = 0;
      std::memcpy(&skind, buf + off + 16, 4);
      if (skind == 6) {
        std::memcpy(&bits, buf + off + 20, 4);
        std::memcpy(&gotY, buf + off + 24, 4);
        std::memcpy(&gotX, &bits, 4);
        ++found;
      }
    }
    off += len;
  }
  POINT pt{};
  CHECK(ClientToScreen(win->hwnd, &pt));
  const float s = win->scale_factor > 0.0f ? win->scale_factor : 1.0f;
  std::printf("WIN_ORIGIN want=%.2f,%.2f got=%.2f,%.2f found=%d\n",
              pt.x / s, pt.y / s, gotX, gotY, found);
  CHECK(found >= 1);
  CHECK(std::fabs(gotX - pt.x / s) < 0.51f && std::fabs(gotY - pt.y / s) < 0.51f);
  nb_host_window_destroy(handle);
}

static void peer_coordinates(int64_t app) {
  auto a = nb_host_window_create(app,nullptr,0,200,150);
  auto b = nb_host_window_create(app,nullptr,0,200,150);
  auto src = reinterpret_cast<NbWinWindowContext *>(a);
  auto dst = reinterpret_cast<NbWinWindowContext *>(b);
  CHECK(src && dst);
  CHECK(SetWindowPos(src->hwnd,HWND_TOP,30,40,0,0,SWP_NOSIZE));
  CHECK(SetWindowPos(dst->hwnd,HWND_TOP,420,90,0,0,SWP_NOSIZE));
  nb_host_window_show(a);
  nb_host_window_show(b);
  pump(nullptr);
  POINT p{72,65};
  CHECK(ClientToScreen(dst->hwnd,&p) && ScreenToClient(src->hwnd,&p));
  float x=float(p.x)/src->scale_factor, y=float(p.y)/src->scale_factor, xy[2]{};
  uint32_t id=0;
  SetCapture(src->hwnd);
  CHECK(nb_host_peer_point(a,0,x,y,&id,xy)==0 && id==dst->window_id);
  CHECK(std::fabs(xy[0]*dst->scale_factor-72)<1 && std::fabs(xy[1]*dst->scale_factor-65)<1);
  ReleaseCapture();
  nb_host_window_destroy(b);
  CHECK(nb_host_peer_point(a,0,x,y,&id,xy)<0);
  nb_host_window_destroy(a);
}

// Two pages side by side, without WebView2.
struct PagePicture {
  NbFrameHeader header{};
  NbCmdWire commands[2]{{NB_CMD_DRAW_QUAD_RANGE, 0, 1, 0, 0, 0, 0, 0},
                        {NB_CMD_DRAW_QUAD_RANGE, 1, 1, 0, 0, 0, 0, 0}};
  NbQuad quads[2]{};
};
struct FakePage final : NbViewContent {
  std::vector<UINT> heard;
  std::vector<LONG> edges;
  bool broken = false;
  FakePage() { blocked = false; }
  HRESULT bind(IUnknown*) override { return S_OK; }
  HRESULT bounds(RECT r) override { edges.push_back(r.left); return broken ? E_FAIL : S_OK; }
  void focus(int) override {}
  void sleep(bool) override {}
  void close() override { blocked = true; }
  void timer() override {}
  void mouse(UINT msg, WPARAM, POINT, float) override { heard.push_back(msg); }
};
static POINTER_INPUT_TYPE fakeType = PT_TOUCH;
static BOOL WINAPI fakeContact(UINT32, POINTER_INPUT_TYPE* type) { *type = fakeType; return TRUE; }
static void pages(int64_t app) {
  auto handle = nb_host_window_create(app, nullptr, 0, 440, 240);
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win && nb_views_enable(handle));
  auto left = std::make_shared<FakePage>(), right = std::make_shared<FakePage>();
  nb_views_insert(handle, 1, 91, left);
  nb_views_insert(handle, 2, 92, right);
  auto stage = [&](uint32_t id, float shift) {
    // Every page has its own command, which draws the same box.
    PagePicture p;
    auto& h = p.header;
    h.magic = NB_FRAME_MAGIC;
    h.version = NB_FRAME_VERSION;
    h.flags = 1;
    h.frame_id = id;
    h.clear_rgba = 0xff483326;
    h.viewport_w_px = win->width_px;
    h.viewport_h_px = win->height_px;
    h.scale_factor = win->scale_factor;
    h.cmd_count = h.quad_count = 2;
    h.cmd_offset = offsetof(PagePicture, commands);
    h.quad_offset = offsetof(PagePicture, quads);
    h.total_bytes = sizeof(p);
    nb_views_begin(handle, id, win->metrics_gen.load(), h.scale_factor);
    for (int i = 0; i < 2; ++i) {
      const float x = 20 + shift + 200 * float(i);
      const float values[]{x, 32, 180, 132, x, 32, 180, 132, 1, 1, x, 32, 180, 132, 0};
      p.quads[i] = box(x, 32, 180, 132, 0, 0xff0077ee);
      CHECK(nb_views_place(handle, uint64_t(i + 1), uint64_t(i + 91), uint32_t(i), 0, values, 15));
    }
    return nb_host_window_submit(handle, reinterpret_cast<const uint8_t*>(&p), sizeof(p));
  };
  CHECK(stage(1, 0) == NB_SUBMIT_ACCEPTED);
  win->views->contact = fakeContact;
  auto send = [&](UINT msg, UINT finger, int x) {
    POINT at{x, 90};
    ClientToScreen(win->hwnd, &at);
    LRESULT result = 0;
    return win->views->pointer(msg, MAKEWPARAM(finger, 0), MAKELPARAM(at.x, at.y), result);
  };
  using List = std::vector<UINT>;
  // A finger stays with its page, also over the other page and outside both.
  CHECK(send(WM_POINTERDOWN, 7, 60) && send(WM_POINTERDOWN, 8, 300));
  CHECK(send(WM_POINTERUPDATE, 7, 300) && send(WM_POINTERUPDATE, 8, 60) && send(WM_POINTERUP, 7, 430));
  CHECK((left->heard == List{WM_POINTERDOWN, WM_POINTERUPDATE, WM_POINTERUP}));
  CHECK((right->heard == List{WM_POINTERDOWN, WM_POINTERUPDATE}));
  LRESULT result = 0;
  CHECK(win->views->pointer(WM_POINTERCAPTURECHANGED, MAKEWPARAM(8, 0), 0, result));
  CHECK(right->heard.back() == WM_POINTERLEAVE);
  CHECK(!send(WM_POINTERUP, 8, 430) && send(WM_POINTERUPDATE, 7, 300) && left->heard.size() == 3);
  // What is left of a contact does not move on when its page is gone.
  CHECK(send(WM_POINTERDOWN, 9, 60));
  left->blocked = true;
  const auto heard = right->heard.size();
  CHECK(send(WM_POINTERUPDATE, 9, 300) && right->heard.size() == heard);
  left->blocked = false;
  fakeType = PT_TOUCHPAD;
  CHECK(!send(WM_POINTERUPDATE, 3, 300) && right->heard.size() == heard);
  fakeType = PT_TOUCH;
  // One page is closed and stays in the frame. The other cannot be moved.
  left->close();
  left->edges.clear();
  right->edges.clear();
  right->broken = true;
  CHECK(stage(2, 10) != NB_SUBMIT_ACCEPTED);
  CHECK(left->edges.empty() && (right->edges == std::vector<LONG>{230, 220}));
  nb_host_window_destroy(handle);
}

int main(int argc, char **argv) {
  if (argc == 2 && std::string(argv[1]) == "--background") return background();
  if (argc == 1) {
    origin_after_show();
    popup_coordinates();
  }
  wchar_t runner[64]{};
  bool hosted = GetEnvironmentVariableW(L"RUNNER_ENVIRONMENT", runner, 64) &&
                wcscmp(runner, L"github-hosted") == 0;
  // One failed transition must not hide measurements of the other presenters.
  if (hosted && argc == 1) {
    wchar_t path[MAX_PATH]{};
    CHECK(GetModuleFileNameW(nullptr,path,MAX_PATH));
    for (auto mode : {L"--timing",L"--ordinary",L"--materials",L"--overlay"}) {
      std::printf("VIEWS_CASE %ls\n",mode);
      std::fflush(stdout);
      EXPECT(_wspawnl(_P_WAIT,path,L"test_win_views",mode,static_cast<const wchar_t*>(nullptr)) == 0);
    }
  }
  auto app = nb_host_app_create_warp();
  CHECK(app);
  if (hosted && argc == 1) popup_windows(app);
  if (hosted && argc == 1) peer_coordinates(app);
  if (argc == 1) pages(app);
  if (hosted && argc == 2 && std::string(argv[1]) == "--timing") {
    timing(app);
    nb_host_app_destroy(app);
    return failures != 0;
  }
  auto handle = nb_host_window_create(app, nullptr, 0, 440, 240);
  auto* win = reinterpret_cast<NbWinWindowContext*>(handle);
  CHECK(win && !win->views);
  CHECK(submit(handle, 132, false) == NB_SUBMIT_ACCEPTED && !win->views);
  if (hosted && argc == 2) {
    CHECK(win->app->composition && (GetWindowLongPtrW(win->hwnd,GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP));
    if (std::string(argv[1]) == "--ordinary") ordinary(app,handle);
    else if (std::string(argv[1]) == "--materials") materials(app,handle);
    else overlay(app,handle,true);
    nb_host_window_destroy(handle);
    nb_host_app_destroy(app);
    return failures != 0;
  }
  if (!win->app->composition) {
    double option[14] = {1};
    CHECK(!nb_host_window_op(app,win->window_id,13,option,nullptr,0));
  } else if (!hosted) {
    overlay(app,handle,false);
  }
  nb_host_window_destroy(handle);
  handle = nb_host_window_create(app, nullptr, 0, 440, 240);
  win = reinterpret_cast<NbWinWindowContext*>(handle);
  SetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS", L"1");
  CHECK(win && nb_views_enable(handle) && !nb_views_enable(handle));
  CHECK(!nb_views_reserve(handle, reinterpret_cast<const uint8_t*>("unknown"), 7));
  const uint8_t name[] = "EDIT";
  CHECK(nb_views_create(handle, 1, 99, name, 4, 0) >= 0);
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
  CHECK(submit(handle, 72, false, 3) == NB_SUBMIT_NEED_FULL);
  check(132);
  CHECK(submit(handle, 72, false, 2) == NB_SUBMIT_ACCEPTED);
  check(72);
  if (hosted) {
    SetWindowPos(win->hwnd, HWND_TOPMOST, 30, 30, 0, 0, SWP_NOSIZE);
    nb_host_window_show(handle);
    capture(win->hwnd);
    win->views->fail_before_commit = true;
    CHECK(submit(handle, 132, true, 7) == NB_SUBMIT_RETRY);
    check(72);
    capture(win->hwnd);
    CHECK(submit(handle, 132, false, 7) == NB_SUBMIT_ACCEPTED);
    check(132);
    capture(win->hwnd, 372);
    SetEnvironmentVariableW(L"NB_WIN_PRESENT_STATS", nullptr);
    SetWindowTextW(edit, L"");
    for (int i = 0; i < 100; ++i) SendMessageW(edit, WM_CHAR, 'W', 1);
    EXPECT(GetWindowTextLengthW(edit) == 100);
    EXPECT(SendMessageW(edit, WM_GETFONT, 0, 0) != 0);
    // At 2x zoom the last 50 of 200 source pixels remain visible. A white
    // parent or an empty control cannot pass the glyph check.
    CHECK(SetWindowTextW(edit, L"WWWWWWWWWWWWWWWWWWWWWWWWWWWWWWWW"));
    nb_views_action(handle, 1, 2);
    CHECK(submit(handle, -300, false, 10) == NB_SUBMIT_ACCEPTED);
    EXPECT(IsWindowVisible(edit));
    const auto restored = pixelNow(win->hwnd, 50, 72);
    EXPECT(restored == 0xffffff);
    POINT origin{0,32};
    CHECK(ClientToScreen(win->hwnd,&origin));
    HDC screen = GetDC(nullptr), dc = CreateCompatibleDC(screen);
    auto bitmap = CreateCompatibleBitmap(screen,100,32);
    auto old = SelectObject(dc,bitmap);
    CHECK(BitBlt(dc,0,0,100,32,screen,origin.x,origin.y,SRCCOPY|CAPTUREBLT));
    int ink = 0;
    for (int y=0;y<32;++y) for (int x=0;x<100;++x) {
      auto c = GetPixel(dc,x,y);
      if (GetRValue(c)<128 && GetGValue(c)<128 && GetBValue(c)<128) ++ink;
    }
    SelectObject(dc,old);
    DeleteObject(bitmap);
    DeleteDC(dc);
    ReleaseDC(nullptr,screen);
    std::printf("WARP_RETURNED_EDIT ink=%d\n",ink);
    EXPECT(ink > 0 && ink < 1600);
    SetWindowTextW(edit, L"");
    nb_views_action(handle, 1, 3);
    CHECK(submit(handle, 132, true, 11) == NB_SUBMIT_ACCEPTED);
    EXPECT(pixelNow(win->hwnd, 350, 72) == 0xffffff);
    blurredPanels(handle, 12);
    input(handle);
    scrollArrow(handle, edit);
  }
  CHECK(SetWindowPos(win->hwnd, nullptr, 0, 0, 560, 350, SWP_NOMOVE | SWP_NOZORDER));
  CHECK(submit(handle, 80, true, 4) == NB_SUBMIT_ACCEPTED);
  check(80);
  CHECK(nb_host_app_simulate_device_lost(app));
  CHECK(submit(handle, 90, true, 5) == NB_SUBMIT_RETRY);
  CHECK(nb_host_app_recover_device(app));
  CHECK(submit(handle, 90, true, 6) == NB_SUBMIT_ACCEPTED);
  check(90);
  if (hosted) {
    test_spelling();
    measure(handle);
    waitTest(*win->views);
  }
  win->force_next_submit_retry = true;
  CHECK(submit(handle, 90, true, 12) == NB_SUBMIT_RETRY);
  ++win->metrics_gen;
  EXPECT(submit(handle, 90, false, 12) == NB_SUBMIT_NEED_FULL);
  CHECK(DestroyWindow(edit));
  CHECK(nb_views_failed(handle) == 1 && !nb_views_failed(handle));
  EXPECT(submit(handle, 90, true, 13) == NB_SUBMIT_ACCEPTED);
  EXPECT(win->views->holes.size() == 1);
  CHECK(nb_host_app_simulate_device_lost(app));
  CHECK(nb_host_app_recover_device(app));
  EXPECT(submit(handle, 90, true, 14) == NB_SUBMIT_ACCEPTED);
  nb_host_window_destroy(handle);
  if (hosted) for (int mode = 0; mode < 5; ++mode) realDrag(app, mode);
  nb_host_app_destroy(app);
  CHECK(failures == 0);
  XINPUT_STATE state{};
  int empty = 0;
  using Timer = std::chrono::steady_clock;
  const auto startPad = Timer::now();
  for (int i=0; i<32; ++i) for (DWORD slot=0; slot<4; ++slot)
    if (XInputGetState(slot,&state)==ERROR_DEVICE_NOT_CONNECTED) ++empty;
  std::printf("PAD_PROBE four slots %.3f us, %d/128 empty\n",
    std::chrono::duration<double,std::micro>(Timer::now()-startPad).count()/32,empty);
  std::puts("WIN_VIEWS_TEST_PASS");
}
