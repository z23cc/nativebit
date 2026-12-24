#define _WIN32_WINNT 0x0A00
#include "nb_win_internal.h"
#include <shellapi.h>
#include <algorithm>
#include <deque>
#include <map>
#include <memory>
#include <vector>

uint64_t nb_win_ledger_request_quit(NbWinAppContext *);

namespace {
struct Event { int kind; double x, y, w, h; };
struct Menu {
  HMENU root = CreatePopupMenu();
  std::vector<std::pair<UINT, UINT>> actions;
  ~Menu() { if (root) DestroyMenu(root); }

  // NBMN snapshots have already passed the shared menu encoder.
  bool load(const BYTE *p, int len) {
    if (!root || len < 24) return false;
    std::map<UINT, HMENU> parents{{0, root}};
    auto word = [](const BYTE *b) -> UINT { return b[0] | (b[1] << 8); };
    auto id = [&](const BYTE *b) { return word(b) | (word(b + 2) << 16); };
    const BYTE *end = p + len;
    for (p += 24; p != end; ) {
      if (end-p < 16) return false;
      UINT key = id(p), kind = p[8], flags = p[9];
      HMENU parent = parents[id(p + 4)];
      int n = static_cast<int>(word(p + 12)), skip = static_cast<int>(word(p + 14));
      p += 16;
      if (!parent || end-p < n + skip) return false;
      std::wstring text(n, 0);
      int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, reinterpret_cast<const char *>(p), n, text.data(), n);
      if (n && !size) return false;
      text.resize(size);
      for (size_t i=0; i<text.size(); ++i) if (text[i] == L'&') text.insert(i++, 1, L'&');
      p += n + skip;
      UINT style = (flags & 1 ? MF_ENABLED : MF_GRAYED) | (flags & 2 ? MF_CHECKED : 0);
      if (kind == 2) {
        if (!AppendMenuW(parent, MF_SEPARATOR, 0, nullptr)) return false;
      } else if (kind == 1 || (kind >= 16 && kind <= 18)) {
        HMENU sub = CreatePopupMenu();
        if (!sub) return false;
        if (!AppendMenuW(parent, style | MF_POPUP, reinterpret_cast<UINT_PTR>(sub), text.c_str())) {
          DestroyMenu(sub);
          return false;
        }
        parents[key] = sub;
      } else {
        actions.emplace_back(key, kind ? kind : flags >> 4);
        if (!AppendMenuW(parent, style, actions.size(), text.c_str())) return false;
      }
    }
    return true;
  }
};

struct Tray {
  NbWinAppContext *app;
  NOTIFYICONDATAW data{};
  std::shared_ptr<Menu> menu;
  std::deque<Event> events;
  UINT restart = RegisterWindowMessageW(L"TaskbarCreated");
  bool add() {
    if (!Shell_NotifyIconW(NIM_ADD, &data)) return false;
    data.uVersion = NOTIFYICON_VERSION_4;
    return Shell_NotifyIconW(NIM_SETVERSION, &data) != FALSE;
  }
  void push(Event event) {
    if (events.size() < 256) events.push_back(event);
    nb_win_ledger_wake_ui(app);
  }
  void press(bool secondary) {
    NOTIFYICONIDENTIFIER info{};
    info.cbSize = sizeof(info);
    info.hWnd = data.hWnd;
    info.uID = data.uID;
    RECT r{};
    if (FAILED(Shell_NotifyIconGetRect(&info, &r))) return;
    push({secondary ? 2 : 1, double(r.left), double(r.top), double(r.right-r.left), double(r.bottom-r.top)});
    auto popup = menu;
    if (!secondary || !popup || GetMenuItemCount(popup->root) <= 0) return;
    SetForegroundWindow(data.hWnd);
    UINT i = TrackPopupMenu(popup->root, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                            r.left, r.top, 0, data.hWnd, nullptr);
    PostMessageW(data.hWnd, WM_NULL, 0, 0);
    if (!i || i > popup->actions.size()) return;
    auto [id, role] = popup->actions[i-1];
    push({3, double(id), 0, 0, 0});
    if (role == 1) nb_win_ledger_request_quit(app);
    if (role == 2 || role == 21) {
      AcquireSRWLockShared(&app->windows_lock);
      for (const auto &entry : app->windows)
        if (entry.second->hwnd) PostMessageW(entry.second->hwnd, WM_SYSCOMMAND,
            role == 2 ? SC_MINIMIZE : SC_RESTORE, 0);
      ReleaseSRWLockShared(&app->windows_lock);
    }
  }
  ~Tray() {
    Shell_NotifyIconW(NIM_DELETE, &data);
    if (data.hIcon) DestroyIcon(data.hIcon);
    if (data.hWnd) DestroyWindow(data.hWnd);
    app->tray = nullptr;
  }
};

LRESULT CALLBACK receive(HWND h, UINT msg, WPARAM w, LPARAM l) {
  auto *s = reinterpret_cast<Tray *>(GetWindowLongPtrW(h, GWLP_USERDATA));
  if (s && msg == WM_APP) {
    UINT e = LOWORD(l);
    if (e == NIN_SELECT || e == NIN_KEYSELECT || e == WM_CONTEXTMENU) s->press(e == WM_CONTEXTMENU);
    return 0;
  }
  if (s && s->restart && msg == s->restart) s->add();
  return DefWindowProcW(h, msg, w, l);
}

}

HICON nb_tray_make_icon(const BYTE *p, int side, int stride, int d = 0) {
  UINT dpi = GetDpiForWindow(FindWindowW(L"Shell_TrayWnd", nullptr));
  if (!d) d = GetSystemMetricsForDpi(SM_CXSMICON, dpi ? dpi : GetDpiForSystem());
  if (d <= 0) return nullptr;
  BITMAPINFO b{};
  b.bmiHeader = {sizeof(BITMAPINFOHEADER), d, -d, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
  void *bits = nullptr;
  HBITMAP color = CreateDIBSection(nullptr, &b, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!color) return nullptr;
  // Integrate premultiplied BGRA over the footprint, then give HICON straight alpha.
  auto overlap = [=](int a, int b) { return std::min(a+side, b+d) - std::max(a,b); };
  for (int y=0; y<d; ++y) for (int x=0; x<d; ++x) {
    int sum[4]{};
    for (int v=y*side/d; v*d<(y+1)*side; ++v) for (int u=x*side/d; u*d<(x+1)*side; ++u) {
      int area = overlap(x*side,u*d) * overlap(y*side,v*d);
      for (int c=0; c<4; ++c) sum[c] += p[v*stride + 4*u + c] * area;
    }
    BYTE *out = static_cast<BYTE *>(bits) + 4*(y*d+x);
    out[3] = static_cast<BYTE>((sum[3] + side*side/2) / (side*side));
    for (int c=0; c<3; ++c)
      out[c] = sum[3] ? static_cast<BYTE>((255LL*sum[c] + sum[3]/2) / sum[3]) : 0;
  }
  HBITMAP mask = CreateBitmap(d, d, 1, 1, nullptr);
  ICONINFO image{TRUE, 0, 0, mask, color};
  HICON icon = mask ? CreateIconIndirect(&image) : nullptr;
  DeleteObject(color);
  if (mask) DeleteObject(mask);
  return icon;
}

extern "C" int nb_tray_accessory(int64_t) { return 0; }
extern "C" int64_t nb_tray_put(int64_t app, int64_t old, const BYTE *p, int size, int stride, int,
    const wchar_t *tip, int n, const wchar_t *, int, const BYTE *rows, int count) {
  auto *ctx = reinterpret_cast<NbWinAppContext *>(app);
  auto *s = reinterpret_cast<Tray *>(old);
  if (!ctx || (!s && ctx->tray)) return 0;
  auto menu = std::make_shared<Menu>();
  if (!menu->load(rows, count)) return 0;
  if (!s) {
    HWND h = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0,0,0,0,nullptr,nullptr,nullptr,nullptr);
    if (!h) return 0;
    s = new Tray();
    s->app = ctx;
    ctx->tray = h;
    s->data.cbSize = sizeof(s->data);
    s->data.hWnd = h;
    s->data.uID = 1;
    s->data.uFlags = NIF_ICON | NIF_TIP | NIF_SHOWTIP | NIF_MESSAGE;
    s->data.uCallbackMessage = WM_APP;
    SetWindowLongPtrW(h, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(s));
    SetWindowLongPtrW(h, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(receive));
  }
  auto before = s->data;
  s->data.hIcon = nb_tray_make_icon(p, size, stride);
  memcpy(s->data.szTip, tip, n * sizeof(wchar_t));
  s->data.szTip[n] = 0;
  if (!s->data.hIcon || !(old ? Shell_NotifyIconW(NIM_MODIFY, &s->data) : s->add())) {
    if (s->data.hIcon) DestroyIcon(s->data.hIcon);
    s->data = before;
    if (!old) delete s;
    return 0;
  }
  if (before.hIcon) DestroyIcon(before.hIcon);
  s->menu = menu;
  return reinterpret_cast<int64_t>(s);
}
extern "C" int nb_tray_take(Tray *s, double *v) {
  if (s->events.empty()) return 0;
  auto e = s->events.front();
  s->events.pop_front();
  v[0] = e.x; v[1] = e.y; v[2] = e.w; v[3] = e.h;
  return e.kind;
}
extern "C" void nb_tray_drop(Tray *s) { delete s; }
