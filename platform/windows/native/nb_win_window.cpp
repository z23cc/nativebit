// Windows x64 host (Lane B): Win32 STA shell. PerMonitorV2 DPI, zero-reentry WndProc,
// fused titlebar (WM_NCCALCSIZE / WM_NCHITTEST), 0-tick message pump, clipboard,
// non-blocking IFileDialog (NBDG v1) and the logical (HWND-less) test window hooks.

#ifndef _CRT_SECURE_NO_WARNINGS
#define _CRT_SECURE_NO_WARNINGS
#endif
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include "nb_win_views.h"
void nb_win_fonts_changed();
#include "nb_positions.h"

#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlobj.h>
#include <shldisp.h>
#include <shlwapi.h>
#include <shellscalingapi.h>
#pragma comment(lib, "Shcore.lib")
#include <shobjidl.h>
#include <windowsx.h>
#include <wincodec.h>
#include <wrl/client.h>
#include <wrl/implements.h>
#include <thread>
#include "../../common/nb_promises.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <string>
#include <utility>

// ---------------------------------------------------------------------------
// Lane B private cross-TU hooks.
// ---------------------------------------------------------------------------
void nb_win_ledger_push_pointer(
    NbWinAppContext *app, uint32_t win_id, uint32_t seq_id, uint8_t phase, uint8_t button,
    uint16_t modifiers, float x_pt, float y_pt);
void nb_win_ledger_push_scroll(
    NbWinAppContext *app, uint32_t win_id, uint8_t scroll_phase, uint8_t momentum_phase,
    uint8_t precise, uint16_t modifiers, float x_pt, float y_pt, float dx_pt, float dy_pt);
uint64_t nb_win_ledger_push_signal(
    NbWinAppContext *app, uint32_t win_id, uint32_t skind, uint32_t arg0, float arg1, float arg2,
    bool is_barrier);
void nb_win_ledger_purge_window(NbWinAppContext *app, uint32_t window_id, uint32_t new_session_id);
bool nb_win_ledger_is_busy(NbWinAppContext *app);
size_t nb_win_ledger_entry_count(NbWinAppContext *app);
HANDLE nb_win_ledger_wake_handle(NbWinAppContext *app);
uint64_t nb_win_ledger_request_quit(NbWinAppContext *app);

void nb_win_tsf_emit_key(
    NbWinWindowContext *win, uint32_t keycode, uint16_t mods, uint8_t phase,
    const uint32_t *selectors, size_t selector_count, const uint16_t *text, size_t text_len,
    const uint16_t *unmod, size_t unmod_len);
void nb_win_tsf_on_submit_begin(NbWinWindowContext *win);
void nb_win_tsf_on_window_moved(NbWinWindowContext *win);
void nb_win_uia_on_submit_begin(NbWinWindowContext *win);
void nb_win_uia_on_window_moved(NbWinWindowContext *win);
void nb_win_uia_on_live_sizing_end(NbWinWindowContext *win);

namespace {

constexpr wchar_t kWindowClassName[] = L"NativeBitWin32Window";
constexpr wchar_t kClipboardClassName[] = L"NativeBitWin32Clipboard";

struct NbBlockedKey {
  uint32_t window_id = 0U;
  uint32_t vk = 0U;
  uint32_t extended = 0U;
  uint32_t mods = 0U;
  int32_t phase = 0;
  std::vector<uint16_t> text;
};

struct NbDialogRec {
  uint32_t window_id = 0U;
  uint32_t kind = 0U;
  bool pending = true;
  uint32_t status = 0U;
  DWORD thread_id = 0U;
  std::vector<std::string> paths;
};

// Shared between the UI thread and IFileDialog worker STAs. `app` is nulled on app destroy so
// late worker completions never touch a freed AppContext. The hub lock is never acquired while
// holding windows_lock / ledger_lock.
struct NbDialogHub {
  SRWLOCK lock = SRWLOCK_INIT;
  NbWinAppContext *app = nullptr;
  uint64_t next_req_id = 0ULL;
  std::map<uint64_t, NbDialogRec> recs;
};

struct NbShellApp {
  std::deque<NbBlockedKey> blocked_keys;
  std::shared_ptr<NbDialogHub> dialogs;
  std::atomic<uint64_t> surface_serial{0ULL};
  uint64_t seen_surface_serial = 0ULL;
};

struct NbExport {
  std::wstring name,path;
  HWND window=nullptr;
  int64_t size=-1;
  std::atomic<bool> asked{false}, replied{false};
  bool released=false;
  HANDLE event=CreateEventW(nullptr,TRUE,FALSE,nullptr);
  ~NbExport() { if (event) CloseHandle(event); }
};

struct NbDrag {
  std::unique_ptr<NbExport> file;
  const DWORD ui = GetCurrentThreadId();
  std::atomic<DWORD> worker{0};
  std::atomic<bool> cancelled{false};
  std::atomic<int> result{0};

  void cancel() {
    cancelled = true;
    if (file) SetEvent(file->event);
    // A stationary drag can be asleep in OLE, with keyboard focus on the source.
    if (DWORD id = worker.load()) PostThreadMessageW(id, WM_KEYDOWN, VK_ESCAPE, 1);
  }
};

struct NbWindowExtra {
  std::shared_ptr<NbDrag> drag;
  uint32_t active_seq[5]{};
  bool quiet_show = false;
  int32_t cursor_kind = 0;
  bool cursor_hidden_typing = false;
  bool has_last_move = false;
  LONG last_move_x = 0;
  LONG last_move_y = 0;
  bool tracking_leave = false;
  bool tracking_nc = false;
  bool pending_leave = false;
  bool lone_alt = false;
  bool pointer_inside = false;
  bool in_dpi_change = false;
  bool placing = false;
  bool accepts_file_drops = false;
  bool panel = false;
  LONG_PTR overlay_style = 0;
  bool registered = false;
  NbFileHover hover = nullptr;
  bool edited = false;
  double limits[5]{};
  LONG_PTR saved_style = 0;
  WINDOWPLACEMENT placement{};
};

SRWLOCK g_shell_lock = SRWLOCK_INIT;
std::unordered_map<NbWinAppContext *, NbShellApp *> g_shell_apps;
std::unordered_map<NbWinWindowContext *, NbWindowExtra> g_window_extras;

SRWLOCK g_clip_lock = SRWLOCK_INIT;
std::vector<uint16_t> g_clip_fallback;
std::vector<uint8_t> g_clip_fallback_html;
bool g_clip_fallback_valid = false;
// The clipboard that the fallback stands for. Any write since then is newer.
DWORD g_clip_fallback_seq = 0U;

NbShellApp *nb_shell(NbWinAppContext *app) {
  if (app == nullptr) return nullptr;
  NbWinSrwWriteGuard g(&g_shell_lock);
  auto it = g_shell_apps.find(app);
  if (it != g_shell_apps.end()) return it->second;
  NbShellApp *s = new NbShellApp();
  s->dialogs = std::make_shared<NbDialogHub>();
  s->dialogs->app = app;
  g_shell_apps[app] = s;
  return s;
}

NbWindowExtra &nb_extra(NbWinWindowContext *win) {
  NbWinSrwWriteGuard g(&g_shell_lock);
  return g_window_extras[win];
}

NbWinWindowContext *nb_win_from_handle(int64_t h) {
  return reinterpret_cast<NbWinWindowContext *>(static_cast<uintptr_t>(h));
}

NbWinAppContext *nb_app_from_handle(int64_t h) {
  return reinterpret_cast<NbWinAppContext *>(static_cast<uintptr_t>(h));
}

void nb_bump_metrics_gen(NbWinWindowContext *win) {
  uint32_t g = win->metrics_gen.load() + 1U;
  if (g == 0U) g = 1U;
  win->metrics_gen.store(g);
}

void nb_emit_origin(NbWinWindowContext *win);

void nb_emit_viewport(NbWinWindowContext *win) {
  nb_win_ledger_push_signal(
      win->app, win->window_id, 4U, static_cast<uint32_t>(win->width_px),
      static_cast<float>(win->height_px), win->scale_factor, false);
  // A window that was never moved still reports where it is.
  nb_emit_origin(win);
}

// HostSignal 6 (WindowMoved): the client origin in screen logical points, so a
// dock tab dropped outside can be placed where the pointer is. Physical pixels
// are divided by the window display's scale, which differs per monitor.
void nb_emit_origin(NbWinWindowContext *win) {
  const float s = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
  const float x = static_cast<float>(win->client_origin_x_px) / s;
  const float y = static_cast<float>(win->client_origin_y_px) / s;
  uint32_t bits = 0;
  std::memcpy(&bits, &x, sizeof(bits));
  nb_win_ledger_push_signal(win->app, win->window_id, 6U, bits, y, 0.0f, false);
}

std::wstring nb_utf8_to_wide(const uint8_t *s, int32_t len) {
  if (s == nullptr || len <= 0) return std::wstring();
  const int n = MultiByteToWideChar(CP_UTF8, 0, reinterpret_cast<const char *>(s), len, nullptr, 0);
  if (n <= 0) return std::wstring();
  std::wstring w(static_cast<size_t>(n), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, reinterpret_cast<const char *>(s), len, &w[0], n);
  return w;
}

// Fails on an empty path or a lone surrogate (legal in NTFS names), which UTF-8 cannot carry:
// substituting U+FFFD would name another file.
bool nb_path_to_utf8(const wchar_t *w, std::string *out) {
  if (w == nullptr || w[0] == L'\0') return false;
  const int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, nullptr, 0, nullptr, nullptr);
  if (n <= 1) return false;
  out->assign(static_cast<size_t>(n), '\0');
  if (WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, w, -1, &(*out)[0], n, nullptr, nullptr) != n) {
    return false;
  }
  out->resize(static_cast<size_t>(n - 1));
  return true;
}

uint16_t nb_current_mods() {
  uint16_t m = 0U;
  if ((GetKeyState(VK_SHIFT) & 0x8000) != 0) m = static_cast<uint16_t>(m | NB_MOD_SHIFT);
  if ((GetKeyState(VK_CONTROL) & 0x8000) != 0) m = static_cast<uint16_t>(m | NB_MOD_CTRL);
  if ((GetKeyState(VK_MENU) & 0x8000) != 0) m = static_cast<uint16_t>(m | NB_MOD_ALT);
  if ((GetKeyState(VK_LWIN) & 0x8000) != 0 || (GetKeyState(VK_RWIN) & 0x8000) != 0) {
    m = static_cast<uint16_t>(m | NB_MOD_META);
  }
  return m;
}

HCURSOR nb_cursor_for_kind(int32_t k) {
  // By CursorKind::code (nb_host_core.h), as explicit wide resources (independent of UNICODE).
  WORD id = 32512U;  // IDC_ARROW, also for a drag that copies or links and for a menu
  switch (k) {
    case 1: id = 32513U; break;           // IDC_IBEAM
    case 2: id = 32649U; break;           // IDC_HAND
    case 3: id = 32515U; break;           // IDC_CROSS
    case 4: case 5: id = 32646U; break;   // IDC_SIZEALL: the system has no hands that grab
    case 6: case 10: id = 32644U; break;  // IDC_SIZEWE
    case 7: case 11: id = 32645U; break;  // IDC_SIZENS
    case 8: id = 32642U; break;           // IDC_SIZENWSE
    case 9: id = 32643U; break;           // IDC_SIZENESW
    case 12: id = 32648U; break;          // IDC_NO
    default: break;
  }
  return LoadCursorW(nullptr, MAKEINTRESOURCEW(id));
}



// Maps editing/navigation keys onto the frozen NSStandardKeyBindings selector codes.
size_t nb_selectors_for_key(uint32_t vk, uint16_t mods, uint32_t *out) {
  const bool shift = (mods & NB_MOD_SHIFT) != 0U;
  const bool ctrl = (mods & NB_MOD_CTRL) != 0U;
  const bool meta = (mods & NB_MOD_META) != 0U;
  if (meta) return 0U;
  uint32_t code = 0U;
  switch (vk) {
    case VK_LEFT: code = ctrl ? 20U : (shift ? 13U : 1U); break;
    case VK_RIGHT: code = ctrl ? 21U : (shift ? 14U : 2U); break;
    case VK_UP: code = shift ? 15U : 3U; break;
    case VK_DOWN: code = shift ? 16U : 4U; break;
    case VK_HOME: code = shift ? 22U : 11U; break;
    case VK_END: code = shift ? 23U : 12U; break;
    case VK_BACK: code = ctrl ? 17U : 5U; break;
    case VK_DELETE: code = ctrl ? 18U : 6U; break;
    case VK_RETURN: code = ctrl ? 0U : 7U; break;
    case VK_TAB: code = ctrl ? 0U : (shift ? 9U : 8U); break;
    case VK_ESCAPE: code = 10U; break;
    default: break;
  }
  if (code == 0U) return 0U;
  out[0] = code;
  return 1U;
}

void nb_derive_unmod(uint32_t vk, std::vector<uint16_t> &out) {
  if (vk >= 'A' && vk <= 'Z') {
    out.push_back(static_cast<uint16_t>(vk - 'A' + 'a'));
  } else if (vk >= '0' && vk <= '9') {
    out.push_back(static_cast<uint16_t>(vk));
  } else if (vk == VK_SPACE) {
    out.push_back(0x20U);
  }
}

// Single choke point for physical (WndProc) and injected (test) keys.
void nb_encode_key(
    NbWinWindowContext *win,
    uint32_t vk,
    uint32_t extended,
    uint16_t mods,
    uint8_t phase,
    const uint16_t *chars,
    size_t nchars,
    const uint16_t *unmod,
    size_t nunmod, UINT scan = 0) {
  const auto index = scan | (extended << 8);
  const uint32_t keycode = !scan ? nb_win_translate_vk(vk, extended) :
      vk == VK_PAUSE ? 130U : index < std::size(nb_position) ? nb_position[index] : 256U;
  uint32_t sels[1] = {0U};
  size_t nsel = 0U;
  std::vector<uint16_t> text;
  if (phase != 1U) {
    nsel = nb_selectors_for_key(vk, mods, sels);
    const bool ctrl = (mods & NB_MOD_CTRL) != 0U;
    const bool alt = (mods & NB_MOD_ALT) != 0U;
    const bool meta = (mods & NB_MOD_META) != 0U;
    // AltGr arrives as Ctrl+Alt and legitimately produces text; Ctrl / Win chords never do.
    const bool text_ok = !meta && (!ctrl || alt);
    if (text_ok && chars != nullptr) {
      for (size_t i = 0; i < nchars; i++) {
        const uint16_t c = chars[i];
        if (c < 0x20U || c == 0x7FU) continue;
        text.push_back(c);
      }
    }
  }
  std::vector<uint16_t> derived;
  if (!scan && (unmod == nullptr || nunmod == 0U)) {
    nb_derive_unmod(vk, derived);
    unmod = derived.data();
    nunmod = derived.size();
  }
  nb_win_tsf_emit_key(
      win, keycode, mods, phase, sels, nsel, text.data(), text.size(), unmod, nunmod);
}

NbWinWindowContext *nb_find_window(NbWinAppContext *app, uint32_t window_id) {
  NbWinSrwReadGuard g(&app->windows_lock);
  auto it = app->windows.find(window_id);
  if (it == app->windows.end() || it->second == nullptr || !it->second->alive) return nullptr;
  return it->second;
}

void nb_drain_blocked_keys(NbWinAppContext *app) {
  NbShellApp *sh = nb_shell(app);
  for (;;) {
    if (nb_win_ledger_has_pending_barrier(app)) return;
    NbBlockedKey k;
    {
      NbWinSrwWriteGuard g(&g_shell_lock);
      if (sh->blocked_keys.empty()) return;
      k = std::move(sh->blocked_keys.front());
      sh->blocked_keys.pop_front();
    }
    NbWinWindowContext *win = nb_find_window(app, k.window_id);
    if (win == nullptr) continue;
    nb_encode_key(
        win, k.vk, k.extended, static_cast<uint16_t>(k.mods & 0xFFFFU),
        static_cast<uint8_t>(k.phase), k.text.data(), k.text.size(),
        k.text.empty() ? nullptr : k.text.data(), k.text.size());
  }
}

// --- DPI / metrics ---------------------------------------------------------------------------

void nb_ensure_process_dpi_awareness() {
  static std::atomic<bool> done{false};
  if (done.exchange(true)) return;
  HMODULE user32 = GetModuleHandleW(L"user32.dll");
  if (user32 == nullptr) return;
  using SetCtxFn = BOOL(WINAPI *)(DPI_AWARENESS_CONTEXT);
  FARPROC proc = GetProcAddress(user32, "SetProcessDpiAwarenessContext");
  if (proc == nullptr) return;
  SetCtxFn fn = nullptr;
  static_assert(sizeof(fn) == sizeof(proc), "function pointer size");
  std::memcpy(&fn, &proc, sizeof(fn));
  (void)fn(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
}

float nb_scale_for_hwnd(HWND hwnd) {
  const UINT dpi = (hwnd != nullptr) ? GetDpiForWindow(hwnd) : 96U;
  return (dpi > 0U) ? static_cast<float>(dpi) / 96.0f : 1.0f;
}

// Re-reads the HWND client metrics; bumps metrics_gen at most once and emits ViewportChanged.
bool nb_sync_metrics(NbWinWindowContext *win, bool emit) {
  if (win == nullptr || win->hwnd == nullptr) return false;
  RECT rc{};
  GetClientRect(win->hwnd, &rc);
  int32_t w = static_cast<int32_t>(rc.right - rc.left);
  int32_t h = static_cast<int32_t>(rc.bottom - rc.top);
  if (w < 1) w = 1;
  if (h < 1) h = 1;
  const float s = nb_scale_for_hwnd(win->hwnd);
  POINT o{0, 0};
  ClientToScreen(win->hwnd, &o);
  const bool moved = (o.x != win->client_origin_x_px || o.y != win->client_origin_y_px);
  win->client_origin_x_px = static_cast<int32_t>(o.x);
  win->client_origin_y_px = static_cast<int32_t>(o.y);
  const bool changed =
      (w != win->width_px || h != win->height_px || std::fabs(s - win->scale_factor) > 1e-4f);
  win->width_px = w;
  win->height_px = h;
  win->scale_factor = s;
  if (changed) nb_bump_metrics_gen(win);
  if (changed && emit) nb_emit_viewport(win);
  if (moved && !changed && emit) nb_emit_origin(win);
  if (moved && !changed) {
    nb_win_tsf_on_window_moved(win);
    nb_win_uia_on_window_moved(win);
  }
  return changed;
}

int32_t nb_frame_px(UINT dpi, int metric) {
  return static_cast<int32_t>(
      GetSystemMetricsForDpi(metric, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi));
}

bool nb_is_maximized(HWND hwnd) {
  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  return GetWindowPlacement(hwnd, &wp) != 0 && wp.showCmd == SW_SHOWMAXIMIZED;
}

void nb_apply_frame_margins(NbWinWindowContext *win) {
  if (win->hwnd == nullptr) return;
  MARGINS m{0, 0, win->unified_titlebar ? 1 : 0, 0};
  if (win->material.surface) m = {-1, -1, -1, -1};
  (void)DwmExtendFrameIntoClientArea(win->hwnd, &m);
}

// --- Pointer ---------------------------------------------------------------------------------

uint32_t nb_alloc_pointer_seq(NbWinAppContext *app) {
  uint32_t s = app->next_pointer_seq_id.fetch_add(1U);
  if (s == 0U) s = app->next_pointer_seq_id.fetch_add(1U);
  return s;
}

uint16_t nb_mods_from_mk(WPARAM wp) {
  uint16_t m = 0U;
  if ((wp & MK_SHIFT) != 0U) m = static_cast<uint16_t>(m | NB_MOD_SHIFT);
  if ((wp & MK_CONTROL) != 0U) m = static_cast<uint16_t>(m | NB_MOD_CTRL);
  if ((GetKeyState(VK_MENU) & 0x8000) != 0) m = static_cast<uint16_t>(m | NB_MOD_ALT);
  if ((GetKeyState(VK_LWIN) & 0x8000) != 0 || (GetKeyState(VK_RWIN) & 0x8000) != 0) {
    m = static_cast<uint16_t>(m | NB_MOD_META);
  }
  return m;
}

void nb_pointer_leave(NbWinWindowContext *win) {
  NbWindowExtra &ex = nb_extra(win);
  if (!ex.pointer_inside) return;
  ex.pending_leave = ex.active_seq[0] || ex.active_seq[1] || ex.active_seq[2] || ex.active_seq[3] || ex.active_seq[4];
  if (ex.pending_leave) return;
  ex.pointer_inside = false;
  ex.has_last_move = false;
  ex.cursor_hidden_typing = false;
  nb_win_ledger_push_pointer(win->app, win->window_id, 0U, 1U, 0U, 0U, -1.0f, -1.0f);
}

static bool nb_pointer_xy(NbWinWindowContext *win, int cx, int cy, float &x, float &y) {
  const int px = cx + win->client_origin_x_px, py = cy + win->client_origin_y_px;
  const auto &planes = win->visible_planes;
  for (auto it = planes.rbegin(); it != planes.rend(); ++it) {
    if (it->passive || !it->contains(px, py)) continue;
    it->point(px, py, x, y);
    return true;
  }
  const float scale = win->scale_factor > 0 ? win->scale_factor : 1.f;
  x = float(cx) / scale;
  y = float(cy) / scale;
  return false;
}

void nb_pointer_button(NbWinWindowContext *win, int btn, bool down, WPARAM wp, LPARAM lp) {
  NbWindowExtra &ex = nb_extra(win);
  float x, y;
  const bool popup = nb_pointer_xy(win, GET_X_LPARAM(lp), GET_Y_LPARAM(lp), x, y);
  uint32_t seq = 0U;
  const size_t bi = static_cast<size_t>(btn);
  if (down) {
    ex.pointer_inside = true;
    seq = nb_alloc_pointer_seq(win->app);
    ex.active_seq[bi] = seq;
    SetCapture(win->hwnd);
  } else {
    seq = ex.active_seq[bi];
    ex.active_seq[bi] = 0U;
    if (ex.active_seq[0] == 0U && ex.active_seq[1] == 0U && ex.active_seq[2] == 0U &&
        !ex.active_seq[3] && !ex.active_seq[4] &&
        GetCapture() == win->hwnd) {
      ReleaseCapture();
    }
  }
  nb_win_ledger_push_pointer(
      win->app, win->window_id, seq, down ? 0U : 2U, static_cast<uint8_t>(btn), nb_mods_from_mk(wp),
      x, y);
  if (!down && !popup && (ex.pending_leave || GET_X_LPARAM(lp) < 0 || GET_Y_LPARAM(lp) < 0 ||
                GET_X_LPARAM(lp) >= static_cast<int>(win->width_px) ||
                GET_Y_LPARAM(lp) >= static_cast<int>(win->height_px))) {
    nb_pointer_leave(win);
  }
}

void nb_pointer_move(NbWinWindowContext *win, WPARAM wp, LPARAM lp, bool nc = false) {
  NbWindowExtra &ex = nb_extra(win);
  float x, y;
  const bool popup = nb_pointer_xy(win, GET_X_LPARAM(lp), GET_Y_LPARAM(lp), x, y);
  if (!popup && (!ex.tracking_leave || ex.tracking_nc != nc)) {
    ex.tracking_nc = nc;
    TRACKMOUSEEVENT tme{};
    tme.cbSize = sizeof(tme);
    tme.dwFlags = nc ? (TME_LEAVE | TME_NONCLIENT) : TME_LEAVE;
    tme.hwndTrack = win->hwnd;
    ex.tracking_leave = (TrackMouseEvent(&tme) != 0);
  }
  ex.pointer_inside = true;
  const LONG mx = GET_X_LPARAM(lp), my = GET_Y_LPARAM(lp);
  if (!ex.has_last_move || mx != ex.last_move_x || my != ex.last_move_y) {
    ex.has_last_move = true;
    ex.last_move_x = mx;
    ex.last_move_y = my;
    nb_win_set_typing_cursor_hidden(win, false);
  }
  if (popup || (mx >= 0 && my >= 0 && mx < win->width_px && my < win->height_px)) {
    ex.pending_leave = false;
  }
  uint32_t seq = 0U;
  uint8_t btn = 0U;
  for (uint8_t b = 0U; b < 5U; b++) {
    if (ex.active_seq[b] != 0U) {
      seq = ex.active_seq[b];
      btn = b;
      break;
    }
  }
  nb_win_ledger_push_pointer(
      win->app, win->window_id, seq, 1U, btn, nb_mods_from_mk(wp),
      x, y);
}

void nb_pointer_cancel_all(NbWinWindowContext *win) {
  NbWindowExtra &ex = nb_extra(win);
  bool cancelled = false;
  for (uint8_t b = 0U; b < 5U; b++) {
    if (ex.active_seq[b] == 0U) continue;
    cancelled = true;
    nb_win_ledger_push_pointer(win->app, win->window_id, ex.active_seq[b], 3U, b, 0U, 0.0f, 0.0f);
    ex.active_seq[b] = 0U;
  }
  if (cancelled && ex.pending_leave) nb_pointer_leave(win);
}

void nb_wheel(NbWinWindowContext *win, WPARAM wp, LPARAM lp, bool horizontal) {
  POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
  ScreenToClient(win->hwnd, &pt);
  float x, y;
  nb_pointer_xy(win, pt.x, pt.y, x, y);
  const int delta = GET_WHEEL_DELTA_WPARAM(wp);
  INPUT_MESSAGE_SOURCE source{};
  if (!horizontal && (GET_KEYSTATE_WPARAM(wp) & MK_CONTROL) &&
      GetCurrentInputMessageSource(&source) && source.deviceType == IMDT_TOUCHPAD &&
      !(GetAsyncKeyState(VK_CONTROL) & 0x8000)) {
    nb_win_ledger_push_scroll(win->app, win->window_id, 0, 0, 1, 0x8000,
        x, y, 0, std::exp(static_cast<float>(delta) / 240.0f));
    return;
  }
  UINT lines = 3U;
  (void)SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0, &lines, 0);
  if (lines == 0U || lines > 100U) lines = 3U;
  const float notches = static_cast<float>(delta) / static_cast<float>(WHEEL_DELTA);
  const float amount = notches * static_cast<float>(lines) * 16.0f;
  const uint8_t precise = (delta % WHEEL_DELTA) != 0 ? 1U : 0U;
  const float dx = horizontal ? amount : 0.0f;
  const float dy = horizontal ? 0.0f : -amount;
  nb_win_ledger_push_scroll(
      win->app, win->window_id, 0U, 0U, precise, nb_mods_from_mk(GET_KEYSTATE_WPARAM(wp)),
      x, y, dx, dy);
}

// --- Keyboard --------------------------------------------------------------------------------

void nb_key_message(NbWinWindowContext *win, UINT msg, WPARAM wp, LPARAM lp) {
  const uint32_t vk = static_cast<uint32_t>(wp);
  const bool down = (msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN);
  // Only left Alt. Right Alt can be AltGr, including when Ctrl is released first.
  NbWindowExtra &ex = nb_extra(win);
  const bool armed = ex.lone_alt;
  ex.lone_alt = false;
  if (vk == VK_MENU && (static_cast<uint32_t>(lp) & (1U << 24)) == 0U) {
    if (down) {
      ex.lone_alt = (static_cast<uint32_t>(lp) & (1U << 30)) == 0U &&
                    nb_current_mods() == NB_MOD_ALT &&
                    ((GetKeyState(VK_LBUTTON) | GetKeyState(VK_RBUTTON) | GetKeyState(VK_MBUTTON) |
                      GetKeyState(VK_XBUTTON1) | GetKeyState(VK_XBUTTON2)) & 0x8000) == 0;
    } else if (armed && nb_current_mods() == 0U) {
      // Option key up in the shared virtual-key space, with no text or selectors.
      nb_win_tsf_emit_key(win, 0x3AU, 0U, 1U, nullptr, 0U, nullptr, 0U, nullptr, 0U);
    }
    if (!down) return;
  }
  const uint32_t ext = (static_cast<uint32_t>(lp) >> 24) & 1U;
  const uint16_t mods = nb_current_mods();
  std::vector<uint16_t> chars;
  if (down) {
    // TranslateMessage already posted the WM_CHAR / WM_SYSCHAR for this key: fold it into the
    // SAME Key record so no WM_CHAR is ever delivered twice.
    MSG m;
    while (PeekMessageW(&m, win->hwnd, WM_CHAR, WM_DEADCHAR, PM_REMOVE)) {
      if (m.message == WM_CHAR) chars.push_back(static_cast<uint16_t>(m.wParam));
    }
    while (PeekMessageW(&m, win->hwnd, WM_SYSCHAR, WM_SYSDEADCHAR, PM_REMOVE)) {
      if (m.message == WM_SYSCHAR) chars.push_back(static_cast<uint16_t>(m.wParam));
    }
  }
  BYTE state[256] = {};
  wchar_t buf[8] = {};
  const UINT scan = (static_cast<UINT>(lp) >> 16) & 0xFFU;
  // 0x4: do not mutate the kernel keyboard state (dead keys stay intact).
  int n = ToUnicodeEx(static_cast<UINT>(vk), scan, state, buf, 8, 0x4U, GetKeyboardLayout(0));
  std::vector<uint16_t> unmod;
  if (n < 0) n = 0;
  for (int i = 0; i < n && i < 8; i++) unmod.push_back(static_cast<uint16_t>(buf[i]));
  const bool repeat = ((static_cast<uint32_t>(lp) >> 30) & 1U) != 0U;
  const uint8_t phase = down ? (repeat ? 2U : 0U) : 1U;
  nb_encode_key(
      win, vk, ext, mods, phase, chars.data(), chars.size(), unmod.empty() ? nullptr : unmod.data(),
      unmod.size(), scan);
}

// --- WndProc ---------------------------------------------------------------------------------

LRESULT nb_hit_test(NbWinWindowContext *win, HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  LRESULT dwm = 0;
  if (!win->unified_titlebar && DwmDefWindowProc(hwnd, msg, wp, lp, &dwm)) return dwm;
  const LRESULT def = DefWindowProcW(hwnd, msg, wp, lp);
  if (def != HTCLIENT && (!win->unified_titlebar || (def >= HTLEFT && def <= HTBOTTOMRIGHT))) return def;
  POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
  ScreenToClient(hwnd, &pt);
  const float s = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
  if (win->unified_titlebar && !nb_is_maximized(hwnd) && (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_THICKFRAME)) {
    const LONG border = static_cast<LONG>(8.0f * s + 0.5f);
    if (pt.y >= 0 && pt.y < border) {
      if (pt.x < border) return HTTOPLEFT;
      if (pt.x >= static_cast<LONG>(win->width_px) - border) return HTTOPRIGHT;
      return HTTOP;
    }
  }
  if (win->resize_gen == win->metrics_gen.load() && !nb_is_maximized(hwnd) &&
      (GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_THICKFRAME)) {
    const float x = static_cast<float>(pt.x) / s, y = static_cast<float>(pt.y) / s;
    for (const auto &region : win->resize_regions) {
      const auto &r = region.rect;
      if (x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h) return region.hit;
    }
  }
  if (win->unified_titlebar && win->controls_gen == win->metrics_gen.load()) {
    const float x = static_cast<float>(pt.x) / s;
    const float y = static_cast<float>(pt.y) / s;
    for (const auto &control : win->controls) {
      const auto &r = control.rect;
      if (x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h) return control.hit;
    }
  }
  if (win->drag_rects_metrics_gen == win->metrics_gen.load()) {
    const float x = static_cast<float>(pt.x) / s;
    const float y = static_cast<float>(pt.y) / s;
    for (const NbWinDragRect &r : win->drag_rects) {
      if (x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h) return HTCAPTION;
    }
  }
  return HTCLIENT;
}

constexpr UINT kMaxDroppedFiles = 8U;
constexpr UINT kMaxDroppedPathUnits = 32767U;

// Pushes FILES_DROPPED with `u32 len + UTF-8` records. A drop that is not `ok`, has more than 8
// files, or has any path that cannot cross losslessly is pushed with no paths: one failure.
void nb_push_dropped_paths(
    NbWinWindowContext *win, bool ok, const std::vector<std::wstring> &paths, POINT pt_px, bool text = false) {
  std::vector<uint8_t> packed;
  ok = ok && !paths.empty() && paths.size() <= kMaxDroppedFiles;
  for (size_t i = 0; ok && i < paths.size(); i++) {
    std::string p;
    ok = paths[i].size() <= kMaxDroppedPathUnits && nb_path_to_utf8(paths[i].c_str(), &p);
    if (!ok) break;
    const uint32_t n = static_cast<uint32_t>(p.size());
    for (int b = 0; b < 32; b += 8) packed.push_back(static_cast<uint8_t>((n >> b) & 0xFFU));
    packed.insert(packed.end(), p.begin(), p.end());
  }
  if (!ok) packed.clear();
  const float s = win->scale_factor > 0.0f ? win->scale_factor : 1.0f;
  nb_win_ledger_push_host_cmd(
      win->app, NB_HOST_CMD_FILES_DROPPED, win->window_id, text ? 1U : 0U,
      ok ? static_cast<uint32_t>(paths.size()) : 0U, 0ULL, static_cast<float>(pt_px.x) / s,
      static_cast<float>(pt_px.y) / s, packed.data(), packed.size());
}

bool nb_drop_paths(HDROP drop, std::vector<std::wstring> &paths) {
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFFU, nullptr, 0U);
  if (count == 0U) return false;
  bool ok = count <= kMaxDroppedFiles;
  for (UINT i = 0; ok && i < count; i++) {
    const UINT len = DragQueryFileW(drop, i, nullptr, 0U);
    std::wstring w(static_cast<size_t>(len) + 1U, L'\0');
    ok = len > 0U && len <= kMaxDroppedPathUnits && DragQueryFileW(drop, i, &w[0], len + 1U) == len;
    w.resize(len);
    paths.push_back(std::move(w));
  }
  return ok;
}

void nb_push_files_dropped(NbWinWindowContext *win, HDROP drop) {
  std::vector<std::wstring> paths;
  const bool ok = nb_drop_paths(drop, paths);
  POINT pt{};
  (void)DragQueryPoint(drop, &pt);
  nb_push_dropped_paths(win, ok, paths, pt);
}

#include "nb_promises.h"
struct NbFileTarget final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IDropTarget> {
  NbWinWindowContext *win = nullptr;
  std::vector<std::wstring> paths;
  std::string types;
  std::shared_ptr<NbPromise> promise;
  int visit=0;
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject *data, DWORD, POINTL pt, DWORD *effect) override {
    visit=0;
    promise=nb_extra(win).hover ? NbPromise::describe(data) : nullptr;
    paths.clear();
    types.clear();
    FORMATETC fmt{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
    STGMEDIUM medium{};
    if (SUCCEEDED(data->GetData(&fmt, &medium))) {
      const bool ok = nb_drop_paths(reinterpret_cast<HDROP>(medium.hGlobal), paths);
      ReleaseStgMedium(&medium);
      if (ok) for (const auto &path : paths) {
        const auto name = PathFindFileNameW(path.c_str());
        std::string file, mime;
        if (!nb_path_to_utf8(name, &file)) { types.clear(); break; }
        wchar_t buf[256]{};
        DWORD n = 256;
        if (AssocQueryStringW(ASSOCF_NONE, ASSOCSTR_CONTENTTYPE, PathFindExtensionW(name),
                              nullptr, buf, &n) == S_OK) nb_path_to_utf8(buf, &mime);
        if (!types.empty()) types += '\0';
        types += file + '\0' + mime;
      }
    } else if (nb_extra(win).hover) {
      for (UINT id : {RegisterClipboardFormatW(L"UniformResourceLocatorW"), static_cast<UINT>(CF_UNICODETEXT)}) {
        fmt.cfFormat = static_cast<CLIPFORMAT>(id);
        if (!id || FAILED(data->GetData(&fmt, &medium))) continue;
        if (const auto str = static_cast<const wchar_t *>(GlobalLock(medium.hGlobal))) {
          const size_t n = wcsnlen(str, GlobalSize(medium.hGlobal)/sizeof(wchar_t));
          if (n && n <= kMaxDroppedPathUnits && n < GlobalSize(medium.hGlobal)/sizeof(wchar_t)) {
            paths.emplace_back(str,n);
            types = "text/plain";
          }
          GlobalUnlock(medium.hGlobal);
        }
        ReleaseStgMedium(&medium);
        if (!types.empty()) break;
      }
    }
    return DragOver(0, pt, effect);
  }
  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL pt, DWORD *effect) override {
    POINT p{pt.x,pt.y};
    auto cb = nb_extra(win).hover;
    if (cb) nb_win_ledger_wake_ui(win->app);
    const float s = win->scale_factor;
    *effect &= DROPEFFECT_COPY;
    if (!ScreenToClient(win->hwnd,&p)) { *effect=0; return S_OK; }
    auto h=reinterpret_cast<int64_t>(win);
    if (promise && promise->count && cb) {
      if (cb(h,float(p.x)/s,float(p.y)/s,reinterpret_cast<int64_t>(promise.get()),-1)) {
        if (visit==1) cb(h,0,0,0,0);
        visit=2;
        return S_OK;
      }
      if (visit==2) cb(h,0,0,0,-3);
    }
    if (types.empty() ||
        (cb && !cb(reinterpret_cast<int64_t>(win), static_cast<float>(p.x)/s, static_cast<float>(p.y)/s,
                   reinterpret_cast<int64_t>(types.data()), static_cast<int32_t>(types.size())))) *effect = 0;
    visit=*effect ? 1 : 0;
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (auto cb=nb_extra(win).hover; cb && visit) cb(reinterpret_cast<int64_t>(win),0,0,0,visit==2 ? -3 : 0);
    visit=0;
    promise.reset();
    nb_win_ledger_wake_ui(win->app);
    paths.clear();
    types.clear();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Drop(IDataObject *data, DWORD, POINTL pt, DWORD *effect) override {
    DragOver(0, pt, effect);
    if (!*effect) return DragLeave();
    POINT p{pt.x,pt.y};
    ScreenToClient(win->hwnd, &p);
    if (std::exchange(visit,0)==2) {
      auto job=std::move(promise);
      if (nb_extra(win).hover(reinterpret_cast<int64_t>(win),float(p.x)/win->scale_factor,
          float(p.y)/win->scale_factor,reinterpret_cast<int64_t>(job.get()),-2)) job->start(data,win->hwnd);
      else *effect=0;
      return S_OK;
    }
    promise.reset();
    nb_push_dropped_paths(win, true, paths, p, types == "text/plain");
    paths.clear();
    types.clear();
    return S_OK;
  }
};

// Fit the client size along the dragged axis, respecting limits on BOTH axes.
std::pair<long, long> nb_aspect(const double *v, double scale, long w, long h, bool vertical) {
  const double ratio = v[4];
  const double lo = std::max({1.0, ratio, v[0] * scale, v[1] * scale * ratio});
  const double hi = v[2] ? std::min(v[2], v[3] * ratio) * scale : 1000000 * std::min(1.0, ratio) * scale;
  const double width = std::max(lo, std::min(hi, vertical ? h * ratio : w));
  return {std::lround(width), std::lround(width / ratio)};
}

#include "nb_pointer_lock.h"

LRESULT CALLBACK nb_wndproc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  if (msg == WM_NCCREATE) {
    // DefWindowProc recognizes WM_POINTER pans and zooms using the user's settings.
    using RegisterPad = BOOL(WINAPI *)(HWND, BOOL);
    RegisterPad pad{};
    auto proc = GetProcAddress(GetModuleHandleW(L"user32.dll"), "RegisterTouchpadCapableWindow");
    std::memcpy(&pad, &proc, sizeof(pad));
    if (pad) pad(hwnd, TRUE);
    const CREATESTRUCTW *cs = reinterpret_cast<const CREATESTRUCTW *>(lp);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return DefWindowProcW(hwnd, msg, wp, lp);
  }
  NbWinWindowContext *win =
      reinterpret_cast<NbWinWindowContext *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (win == nullptr || !win->alive || win->app == nullptr) {
    return DefWindowProcW(hwnd, msg, wp, lp);
  }
  if (!win->visible_planes.empty() &&
      (msg == WM_CANCELMODE || msg == WM_NCLBUTTONDOWN || msg == WM_NCRBUTTONDOWN ||
       msg == WM_ENTERSIZEMOVE || msg == WM_MOVE || msg == WM_DPICHANGED || msg == WM_DISPLAYCHANGE ||
       (msg == WM_SIZE && wp == SIZE_MINIMIZED) || (msg == WM_SHOWWINDOW && !wp) ||
       (msg == WM_KILLFOCUS && !IsChild(hwnd, reinterpret_cast<HWND>(wp))) ||
       (msg == WM_ACTIVATE && LOWORD(wp) == WA_INACTIVE) || (msg == WM_ACTIVATEAPP && !wp))) {
    win->close_popups = 1;
    nb_popup_finish(reinterpret_cast<int64_t>(win), 0);
    nb_win_window_notify_surface_changed(win->app);
  }
  if (win == nb_locked) {
    if (msg == WM_INPUT) {
      nb_motion(win, lp);
      return DefWindowProcW(hwnd, msg, wp, lp);
    }
    if (msg == WM_MOUSEMOVE) return 0;
    if (msg == WM_SETCURSOR) { SetCursor(nullptr); return TRUE; }
    if (msg == WM_KILLFOCUS || msg == WM_CANCELMODE || msg == WM_DESTROY ||
        msg == WM_ENTERMENULOOP || (msg == WM_ACTIVATEAPP && !wp))
      nb_unlock(win, msg != WM_KILLFOCUS || IsChild(hwnd, reinterpret_cast<HWND>(wp)));
  }
  if (msg == kPromiseReady) { win->app->service_ready=true; nb_win_ledger_wake_ui(win->app); return 0; }
  if (msg == WM_MOUSEACTIVATE && nb_extra(win).panel) return MA_NOACTIVATE;
  if (msg == WM_FONTCHANGE) nb_win_fonts_changed();
  if (win->app->watch_settings && (msg == WM_TIMECHANGE || msg == WM_SETTINGCHANGE ||
      msg == WM_THEMECHANGED || (msg == WM_ACTIVATEAPP && wp))) {
    if (msg == WM_TIMECHANGE || msg == WM_ACTIVATEAPP) win->app->clock_dirty = true;
    win->app->settings_dirty = true;
    win->app->service_ready.store(true);
    nb_win_ledger_wake_ui(win->app);
  }
  if (msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL ||
      msg == WM_KILLFOCUS || msg == WM_CANCELMODE || msg == WM_IME_STARTCOMPOSITION ||
      msg == WM_LBUTTONDOWN || msg == WM_RBUTTONDOWN || msg == WM_MBUTTONDOWN ||
      msg == WM_XBUTTONDOWN || msg == WM_NCLBUTTONDOWN || msg == WM_NCRBUTTONDOWN ||
      msg == WM_NCMBUTTONDOWN || msg == WM_NCXBUTTONDOWN ||
      (wp == VK_PROCESSKEY && (msg == WM_KEYDOWN || msg == WM_KEYUP))) {
    nb_extra(win).lone_alt = false;
  }
  LRESULT r = 0;
  if (win->views) {
    if (win->views->pointer(msg, wp, lp, r)) {
      if (msg == WM_MOUSEMOVE) nb_pointer_leave(win);
      return r;
    }
    if ((msg == WM_SETFOCUS || msg == WM_KILLFOCUS) && IsChild(hwnd, reinterpret_cast<HWND>(wp))) {
      nb_win_tsf_on_focus_changed(win, msg == WM_SETFOCUS);
      return 0;
    }
    if (msg == WM_ACTIVATE && LOWORD(wp) == WA_INACTIVE && win->is_key && IsChild(hwnd, GetFocus())) {
      win->is_key = false;
      nb_win_ledger_push_signal(win->app, win->window_id, 5U, 0U, 0, 0, false);
    }
  }
  switch (msg) {
    case WM_GETMINMAXINFO:
    case WM_SIZING: {
      if (!win->hwnd) break;
      const auto &ex = nb_extra(win);
      const double *v = ex.limits;
      if (ex.saved_style || (!v[0] && !v[2] && !v[4])) break;
      RECT wr{}, cr{};
      GetWindowRect(hwnd, &wr);
      GetClientRect(hwnd, &cr);
      const LONG dx = wr.right - wr.left - cr.right, dy = wr.bottom - wr.top - cr.bottom;
      const double s = nb_scale_for_hwnd(hwnd);
      if (msg == WM_GETMINMAXINFO) {
        auto &m = *reinterpret_cast<MINMAXINFO *>(lp);
        if (v[0]) m.ptMinTrackSize = {dx + std::lround(v[0] * s), dy + std::lround(v[1] * s)};
        if (v[2]) m.ptMaxTrackSize = {dx + std::lround(v[2] * s), dy + std::lround(v[3] * s)};
        return 0;
      }
      if (!v[4]) break;
      auto &box = *reinterpret_cast<RECT *>(lp);
      const bool vertical = wp == WMSZ_TOP || wp == WMSZ_BOTTOM;
      const auto size = nb_aspect(v, s, box.right - box.left - dx, box.bottom - box.top - dy, vertical);
      if (wp == WMSZ_LEFT || wp == WMSZ_TOPLEFT || wp == WMSZ_BOTTOMLEFT)
        box.left = box.right - size.first - dx;
      else box.right = box.left + size.first + dx;
      if (wp == WMSZ_TOP || wp == WMSZ_TOPLEFT || wp == WMSZ_TOPRIGHT)
        box.top = box.bottom - size.second - dy;
      else box.bottom = box.top + size.second + dy;
      return TRUE;
    }
    case WM_NCCALCSIZE:
      if (wp == TRUE && win->unified_titlebar) {
        if (!(GetWindowLongPtrW(hwnd, GWL_STYLE) & WS_THICKFRAME)) return 0;
        NCCALCSIZE_PARAMS *p = reinterpret_cast<NCCALCSIZE_PARAMS *>(lp);
        const UINT dpi = GetDpiForWindow(hwnd);
        const int32_t fx = nb_frame_px(dpi, SM_CXFRAME);
        const int32_t fy = nb_frame_px(dpi, SM_CYFRAME);
        p->rgrc[0].left += fx;
        p->rgrc[0].right -= fx;
        p->rgrc[0].bottom -= fy;
        // Maximized windows overhang the monitor by the frame: inset the top too.
        if (nb_is_maximized(hwnd)) p->rgrc[0].top += fy;
        return 0;
      }
      break;
    case WM_NCPAINT:
      if (win->unified_titlebar) return 0;
      break;
    case WM_NCACTIVATE:
      // Keep activation semantics without repainting the system caption over the app.
      if (win->unified_titlebar) return DefWindowProcW(hwnd, msg, wp, -1);
      break;
    case WM_NCMOUSEMOVE:
    case WM_NCLBUTTONDOWN:
    case WM_NCLBUTTONDBLCLK:
    case WM_NCLBUTTONUP:
      if (win->unified_titlebar && (wp == HTMINBUTTON || wp == HTMAXBUTTON || wp == HTCLOSE)) {
        // Expose caption semantics to Windows, but leave activation to the Signal button.
        POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        ScreenToClient(hwnd, &pt);
        const LPARAM client = MAKELPARAM(pt.x, pt.y);
        const WPARAM keys = ((GetKeyState(VK_SHIFT) & 0x8000) ? MK_SHIFT : 0U) |
                            ((GetKeyState(VK_CONTROL) & 0x8000) ? MK_CONTROL : 0U);
        if (msg == WM_NCMOUSEMOVE) nb_pointer_move(win, keys, client, true);
        else nb_pointer_button(win, 0, msg != WM_NCLBUTTONUP, keys, client);
        return 0;
      }
      break;
    case WM_NCHITTEST:
      if (win->unified_titlebar || !win->drag_rects.empty() || !win->resize_regions.empty())
        return nb_hit_test(win, hwnd, msg, wp, lp);
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_PAINT: {
      PAINTSTRUCT ps;
      BeginPaint(hwnd, &ps);
      EndPaint(hwnd, &ps);
      return 0;
    }
    case WM_GETOBJECT:
      if (nb_win_uia_handle_getobject(win, wp, lp, &r)) return r;
      break;
    case WM_SETCURSOR:
      if (LOWORD(lp) == HTCLIENT) {
        const NbWindowExtra &ex = nb_extra(win);
        SetCursor(ex.cursor_hidden_typing ? nullptr : nb_cursor_for_kind(ex.cursor_kind));
        return TRUE;
      }
      break;
    case WM_SETFOCUS:
      win->is_key = true;
      (void)nb_win_ledger_begin_focus_barrier(win->app, win->window_id);
      nb_win_tsf_on_focus_changed(win, true);
      return 0;
    case WM_SHOWWINDOW:
      if (!wp) nb_pointer_leave(win);
      break;
    case WM_KILLFOCUS:
      nb_pointer_leave(win);
      win->is_key = false;
      (void)nb_win_ledger_push_signal(win->app, win->window_id, 5U, 0U, 0.0f, 0.0f, false);
      nb_win_tsf_on_focus_changed(win, false);
      return 0;
    case WM_DROPFILES: {
      // Delivered only after nb_host_window_set_file_drop enabled DragAcceptFiles.
      HDROP drop = reinterpret_cast<HDROP>(wp);
      if (nb_extra(win).accepts_file_drops) nb_push_files_dropped(win, drop);
      DragFinish(drop);
      return 0;
    }
    case WM_QUERYENDSESSION: {
      NbWinAppContext *app = win->app;
      if (app->quitting || app->shutdown_reason.empty() || (lp & ENDSESSION_CRITICAL)) return TRUE;
      if (!nb_win_ledger_request_quit(app)) return TRUE;
      if (!app->quit_reason) app->quit_reason = lp & ENDSESSION_LOGOFF ? 1 : 4;
      if (!app->shutdown_blocker && ShutdownBlockReasonCreate(hwnd, app->shutdown_reason.c_str())) {
        app->shutdown_blocker = hwnd;
      }
      // No deferred reply in Win32. Never pump application callbacks in the query.
      return FALSE;
    }
    case WM_ENDSESSION:
      if (wp) {
        win->app->quitting = true;
        win->app->clear_shutdown_reason();
      }
      return 0;
    case WM_CLOSE:
      // Never destroy behind MoonBit's back: it handles CloseRequested.
      (void)nb_win_ledger_push_signal(win->app, win->window_id, 1U, 0U, 0.0f, 0.0f, false);
      return 0;
    case WM_ENTERSIZEMOVE:
      win->in_live_sizing = true;
      return 0;
    case WM_EXITSIZEMOVE:
      win->in_live_sizing = false;
      (void)nb_sync_metrics(win, true);
      nb_win_d3d11_window_on_resize(win, win->width_px, win->height_px);
      nb_win_uia_on_live_sizing_end(win);
      return 0;
    case WM_SIZE: {
      if (wp == SIZE_MINIMIZED) {
        nb_pointer_leave(win);
        (void)nb_win_ledger_push_signal(win->app, win->window_id, 2U, 0U, 0.0f, 0.0f, false);
        return 0;
      }
      NbWindowExtra &ex = nb_extra(win);
      if (ex.in_dpi_change) return 0;  // WM_DPICHANGED emits the single coalesced metrics_gen.
      const bool changed = nb_sync_metrics(win, true);
      if (changed) {
        nb_win_d3d11_window_on_resize(win, win->width_px, win->height_px);
      }
      if (wp == SIZE_RESTORED || wp == SIZE_MAXIMIZED) {
        (void)nb_win_ledger_push_signal(win->app, win->window_id, 3U, 0U, 0.0f, 0.0f, false);
      }
      return 0;
    }
    case WM_MOVE:
      (void)nb_sync_metrics(win, true);
      return 0;
    case WM_DPICHANGED: {
      NbWindowExtra &ex = nb_extra(win);
      if (ex.placing) return 0;  // The outer SetWindowPos already uses destination pixels.
      ex.in_dpi_change = true;
      const RECT *sug = reinterpret_cast<const RECT *>(lp);
      SetWindowPos(
          hwnd, nullptr, sug->left, sug->top, sug->right - sug->left, sug->bottom - sug->top,
          SWP_NOZORDER | SWP_NOACTIVATE);
      nb_extra(win).in_dpi_change = false;
      if (nb_sync_metrics(win, true) && !win->in_live_sizing) {
        nb_win_d3d11_window_on_resize(win, win->width_px, win->height_px);
      }
      return 0;
    }
    case WM_INPUTLANGCHANGE:
      if (win->app->machine) SendMessageW(win->app->machine, msg, wp, lp);
      break;
    case WM_SETTINGCHANGE:
      if (win->material.surface) {
        win->material.reduced = nb_host_prefers_reduced_transparency() != 0;
      }
      // A settings broadcast may identify a category instead of an SPI action.
      nb_emit_viewport(win);
      if (lp != 0 && std::wcscmp(reinterpret_cast<const wchar_t *>(lp), L"ImmersiveColorSet") == 0) {
        DWORD light = 1U;
        DWORD sz = sizeof(light);
        (void)RegGetValueW(
            HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
            L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &sz);
        (void)nb_win_ledger_push_signal(
            win->app, win->window_id, 0U, light == 0U ? 1U : 0U, 0.0f, 0.0f, false);
      }
      break;
    case WM_KEYDOWN:
    case WM_KEYUP:
      if (wp == VK_ESCAPE) {
        auto drag = nb_extra(win).drag;
        if (drag && !drag->result.load()) {
          if (msg == WM_KEYDOWN) drag->cancel();
          return 0;
        }
      }
      if (wp == VK_PROCESSKEY) return 0;  // TSF / IME owns this keystroke.
      nb_key_message(win, msg, wp, lp);
      return 0;
    case WM_SYSKEYDOWN:
    case WM_SYSKEYUP:
      nb_key_message(win, msg, wp, lp);
      // Keep Alt+F4 (close) and Alt+Space (system menu); swallow menu-bar activation (Alt / F10).
      if (msg == WM_SYSKEYDOWN && (wp == VK_F4 || wp == VK_SPACE)) break;
      return 0;
    case WM_CHAR:
    case WM_SYSCHAR:
    case WM_DEADCHAR:
    case WM_SYSDEADCHAR:
      return 0;  // Folded into the originating key record (or produced via TSF / IMM).
    case WM_LBUTTONDOWN: nb_pointer_button(win, 0, true, wp, lp); return 0;
    case WM_LBUTTONUP: nb_pointer_button(win, 0, false, wp, lp); return 0;
    case WM_RBUTTONDOWN: nb_pointer_button(win, 1, true, wp, lp); return 0;
    case WM_RBUTTONUP: nb_pointer_button(win, 1, false, wp, lp); return 0;
    case WM_MBUTTONDOWN: nb_pointer_button(win, 2, true, wp, lp); return 0;
    case WM_MBUTTONUP: nb_pointer_button(win, 2, false, wp, lp); return 0;
    case WM_XBUTTONDOWN:
    case WM_XBUTTONUP: {
      const auto x = GET_XBUTTON_WPARAM(wp);
      if (x == XBUTTON1 || x == XBUTTON2)
        nb_pointer_button(win, x == XBUTTON1 ? 3 : 4, msg == WM_XBUTTONDOWN, wp, lp);
      return TRUE;
    }
    case WM_MOUSEMOVE: nb_pointer_move(win, wp, lp); return 0;
    case WM_NCMOUSELEAVE:
    case WM_MOUSELEAVE: {
      NbWindowExtra &ex = nb_extra(win);
      if (msg == WM_NCMOUSELEAVE && !win->unified_titlebar) break;
      if (ex.tracking_nc != (msg == WM_NCMOUSELEAVE)) return 0;
      ex.tracking_leave = false;
      nb_pointer_leave(win);
      return 0;
    }
    case WM_CAPTURECHANGED:
      if (reinterpret_cast<HWND>(lp) != hwnd) nb_pointer_cancel_all(win);
      return 0;
    case WM_MOUSEWHEEL: nb_wheel(win, wp, lp, false); return 0;
    case WM_MOUSEHWHEEL: nb_wheel(win, wp, lp, true); return 0;
    default:
      if (msg >= WM_IME_SETCONTEXT && msg <= WM_IME_KEYUP) {
        if (nb_win_tsf_handle_imm_message(win, msg, wp, lp, &r)) return r;
      } else if (msg == WM_IME_STARTCOMPOSITION || msg == WM_IME_ENDCOMPOSITION ||
                 msg == WM_IME_COMPOSITION) {
        if (nb_win_tsf_handle_imm_message(win, msg, wp, lp, &r)) return r;
      }
      break;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

bool nb_register_class() {
  static std::atomic<bool> ok{false};
  if (ok.load()) return true;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = nb_wndproc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = nullptr;
  wc.lpszClassName = kWindowClassName;
  auto icon = [&](int side) {
    return static_cast<HICON>(LoadImageW(wc.hInstance, MAKEINTRESOURCEW(1), IMAGE_ICON,
                                         side, side, LR_SHARED));
  };
  wc.hIcon = icon(GetSystemMetrics(SM_CXICON));
  if (wc.hIcon) wc.hIconSm = icon(GetSystemMetrics(SM_CXSMICON));
  else wc.hIcon = LoadIconW(nullptr, MAKEINTRESOURCEW(32512));
  if (RegisterClassExW(&wc) == 0 && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;
  ok.store(true);
  return true;
}

void nb_register_window(NbWinWindowContext *win) {
  NbWinSrwWriteGuard g(&win->app->windows_lock);
  win->app->windows[win->window_id] = win;
}

NbWinWindowContext *nb_new_window_ctx(NbWinAppContext *app) {
  NbWinWindowContext *win = new NbWinWindowContext();
  win->app = app;
  win->window_id = app->next_window_id.fetch_add(1U);
  win->window_gen = app->next_window_gen.fetch_add(1U);
  return win;
}

// --- Dialogs (NBDG v1) -----------------------------------------------------------------------

bool nb_valid_utf8_no_nul(const uint8_t *s, uint32_t n) {
  uint32_t i = 0U;
  while (i < n) {
    const uint8_t c = s[i];
    if (c == 0U) return false;
    if (c < 0x80U) {
      i += 1U;
      continue;
    }
    uint32_t need = 0U;
    uint32_t cp = 0U;
    if ((c & 0xE0U) == 0xC0U) {
      need = 1U;
      cp = c & 0x1FU;
    } else if ((c & 0xF0U) == 0xE0U) {
      need = 2U;
      cp = c & 0x0FU;
    } else if ((c & 0xF8U) == 0xF0U) {
      need = 3U;
      cp = c & 0x07U;
    } else {
      return false;
    }
    if (i + need >= n) return false;
    for (uint32_t k = 1U; k <= need; k++) {
      const uint8_t cc = s[i + k];
      if ((cc & 0xC0U) != 0x80U) return false;
      cp = (cp << 6) | (cc & 0x3FU);
    }
    if ((need == 1U && cp < 0x80U) || (need == 2U && cp < 0x800U) || (need == 3U && cp < 0x10000U) ||
        cp > 0x10FFFFU || (cp >= 0xD800U && cp <= 0xDFFFU)) {
      return false;
    }
    i += need + 1U;
  }
  return true;
}

uint32_t nb_rd_u32(const uint8_t *p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) | (static_cast<uint32_t>(p[3]) << 24);
}

bool nb_read_lp_utf8(const uint8_t *buf, size_t total, size_t *off, std::wstring *out) {
  if (*off + 4U > total) return false;
  const uint32_t slen = nb_rd_u32(buf + *off);
  *off += 4U;
  if (slen > 65536U || *off + slen > total) return false;
  if (!nb_valid_utf8_no_nul(buf + *off, slen)) return false;
  *out = nb_utf8_to_wide(buf + *off, static_cast<int32_t>(slen));
  *off += slen;
  return true;
}

struct NbDialogJob {
  std::shared_ptr<NbDialogHub> hub;
  uint64_t req_id = 0ULL;
  uint32_t kind = 0U;
  bool choose_dirs = false;
  HWND owner = nullptr;
  std::wstring title;
  std::wstring prompt;
  std::wstring default_name;
  std::wstring default_dir;
  std::vector<std::wstring> exts;
};

void nb_dialog_finalize(
    const std::shared_ptr<NbDialogHub> &hub, uint64_t req_id, uint32_t status,
    std::vector<std::string> &&paths) {
  NbWinSrwWriteGuard g(&hub->lock);
  auto it = hub->recs.find(req_id);
  if (it == hub->recs.end() || !it->second.pending) return;
  it->second.pending = false;
  it->second.status = status;
  it->second.paths = std::move(paths);
  if (hub->app != nullptr) {
    // App-global (window 0) terminal completion: window teardown can never drop a Selected result.
    nb_win_ledger_push_host_cmd(
        hub->app, NB_HOST_CMD_DIALOG_COMPLETED, 0U, 0U, status, req_id, 0.0f, 0.0f, nullptr, 0U);
  }
}

BOOL CALLBACK nb_close_thread_window(HWND hwnd, LPARAM) {
  PostMessageW(hwnd, WM_CLOSE, 0, 0);
  return TRUE;
}

bool nb_item_path(IShellItem *item, std::string *out) {
  PWSTR p = nullptr;
  if (item == nullptr || FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &p)) || p == nullptr) {
    return false;
  }
  const bool ok = nb_path_to_utf8(p, out);
  CoTaskMemFree(p);
  return ok;
}

DWORD WINAPI nb_dialog_thread(LPVOID param) {
  std::unique_ptr<NbDialogJob> job(static_cast<NbDialogJob *>(param));
  const HRESULT init = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
  uint32_t status = 2U;
  std::vector<std::string> paths;
  IFileDialog *dlg = nullptr;
  const bool save = (job->kind == 3U);
  HRESULT hr = CoCreateInstance(
      save ? CLSID_FileSaveDialog : CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
      save ? __uuidof(IFileSaveDialog) : __uuidof(IFileOpenDialog), reinterpret_cast<void **>(&dlg));
  if (SUCCEEDED(hr) && dlg != nullptr) {
    FILEOPENDIALOGOPTIONS opts = 0;
    (void)dlg->GetOptions(&opts);
    opts |= FOS_FORCEFILESYSTEM;
    if (!save) {
      opts |= FOS_PATHMUSTEXIST | FOS_FILEMUSTEXIST;
      if (job->kind == 2U) opts |= FOS_ALLOWMULTISELECT;
      // IFileOpenDialog cannot pick files and folders at once: can_choose_dirs selects folders.
      if (job->choose_dirs) opts |= FOS_PICKFOLDERS;
    }
    (void)dlg->SetOptions(opts);
    if (!job->title.empty()) (void)dlg->SetTitle(job->title.c_str());
    if (!job->prompt.empty()) (void)dlg->SetOkButtonLabel(job->prompt.c_str());
    if (!job->default_name.empty()) (void)dlg->SetFileName(job->default_name.c_str());
    if (!job->default_dir.empty()) {
      IShellItem *folder = nullptr;
      if (SUCCEEDED(SHCreateItemFromParsingName(
              job->default_dir.c_str(), nullptr, __uuidof(IShellItem),
              reinterpret_cast<void **>(&folder))) &&
          folder != nullptr) {
        (void)dlg->SetFolder(folder);
        folder->Release();
      }
    }
    std::wstring pattern;
    if (!job->exts.empty() && !job->choose_dirs) {
      for (const std::wstring &e : job->exts) {
        if (!pattern.empty()) pattern += L";";
        pattern += L"*.";
        pattern += e;
      }
      COMDLG_FILTERSPEC spec[1] = {{L"Supported files", pattern.c_str()}};
      (void)dlg->SetFileTypes(1U, spec);
      if (save) (void)dlg->SetDefaultExtension(job->exts[0].c_str());
    }
    hr = dlg->Show(job->owner);
    if (hr == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
      status = 0U;
    } else if (SUCCEEDED(hr)) {
      // Any item without a lossless file system path fails the whole pick: no partial batch.
      bool ok = false;
      if (job->kind == 2U) {
        IFileOpenDialog *od = nullptr;
        IShellItemArray *arr = nullptr;
        if (SUCCEEDED(dlg->QueryInterface(__uuidof(IFileOpenDialog), reinterpret_cast<void **>(&od))) &&
            od != nullptr && SUCCEEDED(od->GetResults(&arr)) && arr != nullptr) {
          DWORD count = 0U;
          ok = SUCCEEDED(arr->GetCount(&count));
          for (DWORD i = 0; ok && i < count; i++) {
            IShellItem *it = nullptr;
            std::string p;
            ok = SUCCEEDED(arr->GetItemAt(i, &it)) && it != nullptr && nb_item_path(it, &p);
            if (ok) paths.push_back(std::move(p));
            if (it != nullptr) it->Release();
          }
          arr->Release();
        }
        if (od != nullptr) od->Release();
      } else {
        IShellItem *it = nullptr;
        std::string p;
        ok = SUCCEEDED(dlg->GetResult(&it)) && it != nullptr && nb_item_path(it, &p);
        if (ok) paths.push_back(std::move(p));
        if (it != nullptr) it->Release();
      }
      if (ok) {
        status = 1U;
      } else {
        paths.assign(1U, "dialog_path_failed");
      }
    } else {
      paths.push_back("dialog_show_failed");
    }
    dlg->Release();
  } else {
    paths.push_back("dialog_create_failed");
  }
  nb_dialog_finalize(job->hub, job->req_id, status, std::move(paths));
  if (SUCCEEDED(init)) CoUninitialize();
  return 0U;
}

void nb_dialog_cancel_for_window(NbWinAppContext *app, uint32_t window_id) {
  NbShellApp *sh = nb_shell(app);
  std::vector<uint64_t> reqs;
  {
    NbWinSrwReadGuard g(&sh->dialogs->lock);
    for (const auto &kv : sh->dialogs->recs) {
      if (kv.second.window_id == window_id && kv.second.pending) reqs.push_back(kv.first);
    }
  }
  for (uint64_t req : reqs) (void)nb_host_dialog_cancel(static_cast<int64_t>(reinterpret_cast<uintptr_t>(app)), req);
}

struct NbClipboard {
  NbWinAppContext *app;
  UINT_PTR secret = 0;
  bool watching = false, changed = false;
};
thread_local NbClipboard *nbClip = nullptr;

UINT concealedFormat() {
  return RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
}

void disarmClip(HWND hwnd) {
  if (nbClip && nbClip->secret) KillTimer(hwnd,std::exchange(nbClip->secret,UINT_PTR(0)));
}

void expireClip(HWND hwnd) {
  if (!nbClip || !nbClip->secret) return;
  if (!OpenClipboard(hwnd)) { SetTimer(hwnd,nbClip->secret,100,nullptr); return; }
  if (GetClipboardOwner()==hwnd && nbClip->secret && IsClipboardFormatAvailable(concealedFormat()))
    EmptyClipboard();
  CloseClipboard();
  disarmClip(hwnd);
}

LRESULT CALLBACK clipProc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  // Synthesized formats can advance the sequence without replacing the item.
  // EmptyClipboard revokes it even when the next writer is this same window.
  if (msg==WM_DESTROYCLIPBOARD) { disarmClip(hwnd); return 0; }
  if (nbClip && msg==WM_CLIPBOARDUPDATE && nbClip->watching && GetClipboardOwner()!=hwnd) {
    nbClip->changed=true;
    if (nbClip->app) nb_win_ledger_wake_ui(nbClip->app);
  }
  if (msg==WM_TIMER && nbClip && w==nbClip->secret) expireClip(hwnd);
  return DefWindowProcW(hwnd,msg,w,l);
}

HWND nb_clipboard_owner() {
  thread_local HWND owner = nullptr;
  if (owner != nullptr) return owner;
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = clipProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = kClipboardClassName;
  (void)RegisterClassExW(&wc);
  owner = CreateWindowExW(
      0, kClipboardClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, GetModuleHandleW(nullptr),
      nullptr);
  return owner;
}

static bool nb_set_format(IDataObject *object, UINT fmt, const void *data, size_t bytes, size_t zeros = 0) {
  FORMATETC format{static_cast<CLIPFORMAT>(fmt), nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  STGMEDIUM medium{};
  medium.tymed = TYMED_HGLOBAL;
  medium.hGlobal = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes + zeros);
  if (!medium.hGlobal) return false;
  if (void *p = GlobalLock(medium.hGlobal)) {
    std::memcpy(p, data, bytes);
    GlobalUnlock(medium.hGlobal);
    if (fmt && SUCCEEDED(object->SetData(&format, &medium, TRUE))) return true;
  }
  GlobalFree(medium.hGlobal);
  return false;
}

static bool nb_clip_bitmap(IDataObject *object, const uint8_t *png, DWORD n) {
  using Microsoft::WRL::ComPtr;
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> stream;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> frame;
  ComPtr<IWICBitmapSource> source;
  UINT w = 0, h = 0;
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateStream(&stream)) ||
      FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(png), n)) ||
      FAILED(factory->CreateDecoder(GUID_ContainerFormatPng, nullptr, &decoder)) ||
      FAILED(decoder->Initialize(stream.Get(), WICDecodeMetadataCacheOnDemand)) ||
      FAILED(decoder->GetFrame(0, &frame)) || FAILED(frame->GetSize(&w, &h)) ||
      !w || !h || w > (64U << 20) / 4 / h ||
      FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppBGRA, frame.Get(), &source))) return false;
  BITMAPV5HEADER b{};
  b.bV5Size = sizeof(b);
  b.bV5Width = static_cast<LONG>(w);
  b.bV5Height = -static_cast<LONG>(h);
  b.bV5Planes = 1;
  b.bV5BitCount = 32;
  b.bV5Compression = BI_BITFIELDS;
  b.bV5SizeImage = w * h * 4;
  b.bV5RedMask = 0xff0000; b.bV5GreenMask = 0xff00; b.bV5BlueMask = 0xff; b.bV5AlphaMask = 0xff000000;
  b.bV5CSType = LCS_sRGB;
  std::vector<BYTE> dib(sizeof(b) + b.bV5SizeImage);
  std::memcpy(dib.data(), &b, sizeof(b));
  return SUCCEEDED(source->CopyPixels(nullptr, w * 4, b.bV5SizeImage, dib.data() + sizeof(b))) &&
      nb_set_format(object, RegisterClipboardFormatW(L"PNG"), png, n) &&
      nb_set_format(object, CF_DIBV5, dib.data(), dib.size());
}

static bool nb_transfer_data(IDataObject *object, const uint8_t *png, int32_t n, const uint16_t *paths,
                             int32_t units, const uint16_t *text, int32_t length) {
  if (units) {
    for (int32_t i = 0; i < units; ++i) {
      if (i + 2 >= units || !((paths[i] == '\\' && paths[i+1] == '\\') ||
          (IsCharAlphaW(paths[i]) && paths[i+1] == ':' && (paths[i+2] == '\\' || paths[i+2] == '/')))) return false;
      while (i < units && paths[i]) ++i;
    }
    DROPFILES header{};
    header.pFiles = sizeof(header);
    header.fWide = TRUE;
    std::vector<BYTE> drop(sizeof(header) + size_t(units) * 2 + 4);
    std::memcpy(drop.data(), &header, sizeof(header));
    std::memcpy(drop.data() + sizeof(header), paths, size_t(units) * 2);
    if (!nb_set_format(object, CF_HDROP, drop.data(), drop.size())) return false;
  }
  return (!n || nb_clip_bitmap(object, png, static_cast<DWORD>(n))) &&
      (!length || nb_set_format(object, CF_UNICODETEXT, text, size_t(length) * 2, 2));
}

#include "nb_export.h"
struct NbDropSource final : Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>, IDropSource> {
  std::shared_ptr<NbDrag> state;
  HRESULT STDMETHODCALLTYPE QueryContinueDrag(BOOL escape, DWORD keys) override {
    if (escape || state->cancelled.load()) return DRAGDROP_S_CANCEL;
    if (!(keys&MK_LBUTTON) && state->file) state->file->released=true;
    return (keys & MK_LBUTTON) ? S_OK : DRAGDROP_S_DROP;
  }
  HRESULT STDMETHODCALLTYPE GiveFeedback(DWORD) override { return DRAGDROP_S_USEDEFAULTCURSORS; }
};

// DoDragDrop runs its own modal loop. The worker STA owns all COM objects and
// copies of the payload. The UI can cancel without waiting for that loop.
static void nb_drag_worker(std::shared_ptr<NbDrag> state, bool url, std::vector<uint8_t> png,
                           std::u16string paths, std::u16string text, decltype(&DoDragDrop) run) {
  struct Wake {
    NbExport *file;
    ~Wake() { if (file) PostMessageW(file->window,kPromiseReady,0,0); }
  } wake{state->file.get()};
  if (FAILED(OleInitialize(nullptr))) { state->result = -1; return; }
  struct End { ~End() { OleUninitialize(); } } end;
  auto source = Microsoft::WRL::Make<NbDropSource>();
  Microsoft::WRL::ComPtr<IDataObject> object;
  Microsoft::WRL::ComPtr<NbExportObject> offered;
  if (state->file) {
    offered=Microsoft::WRL::Make<NbExportObject>();
    if (!offered) { state->result=-1; return; }
    offered->state=state;
    object=offered;
  } else if (FAILED(SHCreateDataObject(nullptr, 0, nullptr, nullptr, IID_PPV_ARGS(object.GetAddressOf()))) ||
      !nb_transfer_data(object.Get(), png.data(), static_cast<int>(png.size()),
          reinterpret_cast<const uint16_t *>(paths.data()), static_cast<int>(paths.size()),
          reinterpret_cast<const uint16_t *>(text.data()), static_cast<int>(text.size())) ||
      (url && !nb_set_format(object.Get(), RegisterClipboardFormatW(L"UniformResourceLocatorW"),
                             text.c_str(), (text.size()+1)*2))) {
    state->result=-1; return;
  }
  if (!source || (run == DoDragDrop && !(GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON) & 0x8000))) {
    state->result = -1;
    return;
  }
  // OLE's hidden window must capture the press from the foreground UI queue.
  // Create the worker's queue before attaching, and detach before publishing.
  const DWORD id = GetCurrentThreadId();
  if (run == DoDragDrop) {
    MSG msg{};
    PeekMessageW(&msg, nullptr, 0, 0, PM_NOREMOVE);
    if (!AttachThreadInput(id, state->ui, TRUE)) { state->result = -1; return; }
    state->worker = id;
  }
  source->state = state;
  DWORD effect = 0;
  HRESULT hr = state->cancelled.load() ? DRAGDROP_S_CANCEL :
      run(object.Get(), source.Get(), DROPEFFECT_COPY, &effect);
  if (state->worker.exchange(0)) AttachThreadInput(id, state->ui, FALSE);
  bool copied=hr==DRAGDROP_S_DROP && effect==DROPEFFECT_COPY;
  state->result=offered ? offered->finish(copied) : (copied ? 1 : -1);
}

// WIC's BMP decoder expects the file header that a packed CF_DIBV5 omits.
static int32_t nb_clip_dib(const void *src, DWORD size, Microsoft::WRL::ComPtr<IStream> &stream, DWORD limit) {
  using Microsoft::WRL::ComPtr;
  BITMAPV5HEADER h{};
  if (size < sizeof(h)) return 0;
  std::memcpy(&h, src, sizeof(h));
  if (h.bV5Size != sizeof(h) || h.bV5Width <= 0 || !h.bV5Height ||
      h.bV5Height == LONG_MIN || h.bV5Planes != 1 ||
      (h.bV5Compression != BI_RGB && h.bV5Compression != BI_BITFIELDS)) return 0;
  const UINT w = static_cast<UINT>(h.bV5Width), ht = static_cast<UINT>(std::abs(h.bV5Height));
  if (w > limit / 4 / ht) return 0;
  DWORD colors = h.bV5ClrUsed;
  if (!colors && h.bV5BitCount <= 8) colors = 1U << h.bV5BitCount;
  if (colors > (size - sizeof(h)) / sizeof(RGBQUAD)) return 0;
  BITMAPFILEHEADER file{};
  file.bfType = 0x4d42;
  file.bfSize = size + static_cast<DWORD>(sizeof(file));
  file.bfOffBits = static_cast<DWORD>(sizeof(file) + sizeof(h) + colors * sizeof(RGBQUAD));
  std::vector<BYTE> bmp(file.bfSize);
  std::memcpy(bmp.data(), &file, sizeof(file));
  std::memcpy(bmp.data()+sizeof(file), src, size);
  ComPtr<IWICImagingFactory> factory;
  ComPtr<IWICStream> input;
  ComPtr<IWICBitmapDecoder> decoder;
  ComPtr<IWICBitmapFrameDecode> pixels;
  ComPtr<IWICBitmapEncoder> encoder;
  ComPtr<IWICBitmapFrameEncode> frame;
  STATSTG stat{};
  if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(factory.GetAddressOf()))) ||
      FAILED(factory->CreateStream(&input)) ||
      FAILED(input->InitializeFromMemory(bmp.data(), file.bfSize)) ||
      FAILED(factory->CreateDecoder(GUID_ContainerFormatBmp, nullptr, &decoder)) ||
      FAILED(decoder->Initialize(input.Get(), WICDecodeMetadataCacheOnDemand)) ||
      FAILED(decoder->GetFrame(0, &pixels)) ||
      FAILED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) ||
      FAILED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) ||
      FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) ||
      FAILED(encoder->CreateNewFrame(&frame, nullptr)) || FAILED(frame->Initialize(nullptr)) ||
      FAILED(frame->WriteSource(pixels.Get(), nullptr)) || FAILED(frame->Commit()) ||
      FAILED(encoder->Commit()) || FAILED(stream->Stat(&stat, STATFLAG_NONAME)) ||
      stat.cbSize.QuadPart > limit) return 0;
  return static_cast<int32_t>(stat.cbSize.LowPart);
}

// Another process, such as the clipboard history, may hold the clipboard for a moment.
template <class Take>
bool nb_retry_clipboard(Take take) {
  for (int i = 0; i < 10; i++) {
    if (take()) return true;
    Sleep(5);
  }
  return false;
}

bool nb_open_clipboard() {
  HWND owner = nb_clipboard_owner();
  return nb_retry_clipboard([&] { return OpenClipboard(owner) != 0; });
}

void nb_destroy_window_internal(NbWinWindowContext *win, bool unregister) {
  if (win == nullptr) return;
  nb_unlock(win, false);
  if (nb_extra(win).registered) nb_host_window_set_file_drop(reinterpret_cast<int64_t>(win), 0);
  if (auto drag = nb_extra(win).drag) drag->cancel();
  NbWinAppContext *app = win->app;
  {
    NbWinSrwWriteGuard g(&app->windows_lock);
    win->alive = false;
    if (unregister) app->windows.erase(win->window_id);
  }
  nb_popup_finish(reinterpret_cast<int64_t>(win), 0);
  nb_dialog_cancel_for_window(app, win->window_id);
  nb_win_uia_shutdown_window(win);
  nb_win_tsf_shutdown_window(win);
  nb_win_d3d11_window_detach(win);
  if (win->hwnd != nullptr) {
    HWND h = win->hwnd;
    if (app->shutdown_blocker == h) app->clear_shutdown_reason();
    win->hwnd = nullptr;
    SetWindowLongPtrW(h, GWLP_USERDATA, 0);
    DestroyWindow(h);
  }
  NbShellApp *sh = nb_shell(app);
  {
    NbWinSrwWriteGuard g(&g_shell_lock);
    auto &keys = sh->blocked_keys;
    const auto first_removed = std::remove_if(keys.begin(), keys.end(), [win](const NbBlockedKey &key) {
      return key.window_id == win->window_id;
    });
    keys.erase(first_removed, keys.end());
    g_window_extras.erase(win);
  }
  // Disconnect event producers before purging, including any callbacks during TSF shutdown.
  nb_win_ledger_purge_window(app, win->window_id, UINT32_MAX);
  nb_win_ledger_wake_ui(app);
  delete win;
}

}  // namespace

extern "C" void nb_popup_screen(int64_t handle, float x, float y, float *out) {
  auto *win = nb_win_from_handle(handle);
  POINT o{};
  ClientToScreen(win->hwnd, &o);
  out[5] = float(o.x); out[6] = float(o.y); out[7] = win->scale_factor;
  const auto monitor = MonitorFromPoint({std::lround(x), std::lround(y)}, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  UINT dx = 96, dy = 96;
  if (!GetMonitorInfoW(monitor, &mi) || FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dx, &dy))) return;
  out[0] = float(mi.rcWork.left); out[1] = float(mi.rcWork.top);
  out[2] = float(mi.rcWork.right - mi.rcWork.left); out[3] = float(mi.rcWork.bottom - mi.rcWork.top);
  out[4] = float(dx) / 96.f;
}

static LRESULT CALLBACK nb_popup_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  auto *win = reinterpret_cast<NbWinWindowContext *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (msg == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
  if (!win || !win->alive) return DefWindowProcW(hwnd, msg, wp, lp);
  if (nb_locked) {
    if (msg == WM_NCHITTEST) return HTTRANSPARENT;
    if (msg == WM_SETCURSOR) { SetCursor(nullptr); return TRUE; }
    if ((msg >= WM_MOUSEFIRST && msg <= WM_MOUSELAST) || msg == WM_MOUSELEAVE) return 0;
  }
  if (msg == WM_GETOBJECT) {
    LRESULT result = 0;
    if (nb_win_uia_handle_getobject(win, wp, lp, &result, hwnd)) return result;
  }
  if (msg == WM_SETCURSOR) {
    SetCursor(nb_cursor_for_kind(nb_extra(win).cursor_kind));
    return TRUE;
  }
  if (msg == WM_NCHITTEST && (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TRANSPARENT))
    return HTTRANSPARENT;
  if (msg == WM_MOUSEMOVE) {
    TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, hwnd, 0};
    TrackMouseEvent(&track);
  }
  if (msg == WM_MOUSELEAVE || msg == WM_CANCELMODE || msg == WM_MOUSEWHEEL || msg == WM_MOUSEHWHEEL)
    return SendMessageW(win->hwnd, msg, wp, lp);
  if (msg >= WM_MOUSEFIRST && msg <= WM_MOUSELAST) {
    POINT pt{GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
    MapWindowPoints(hwnd, win->hwnd, &pt, 1);
    return SendMessageW(win->hwnd, msg, wp, MAKELPARAM(pt.x, pt.y));
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

extern "C" int32_t nb_popup_stage_plane(int64_t handle, int32_t idx, float x, float y, float ox,
    float oy, int32_t passive, const uint8_t *bytes, int32_t n, const uint8_t *extra, int32_t m) {
  auto *win = nb_win_from_handle(handle);
  if (!win->hwnd || win->close_popups || n < int32_t(sizeof(NbFrameHeader))) return 0;
  if (m >= int32_t(sizeof(NbSidecarHeader))) {
    NbSidecarHeader side{};
    std::memcpy(&side, extra, sizeof(side));
    if (side.required_caps & NB_CAP_BACKDROP_BLUR) return 0;
  }
  NbFrameHeader h{};
  std::memcpy(&h, bytes, sizeof(h));
  if (!h.viewport_w_px || !h.viewport_h_px || !(h.scale_factor > 0)) return 0;
  auto &pool = win->panels;
  auto &planes = win->staged_planes;
  if (!idx) planes.clear();
  if (size_t(idx) != planes.size()) return 0;
  NbPopupMap map{x, y, h.scale_factor, int(std::lround(ox + x*h.scale_factor)),
    int(std::lround(oy + y*h.scale_factor)), int(h.viewport_w_px), int(h.viewport_h_px), passive != 0};
  DWORD style = WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_NOREDIRECTIONBITMAP;
  if (passive) style |= WS_EX_TRANSPARENT;
  if (size_t(idx) == pool.size()) {
    WNDCLASSW cls{};
    cls.lpfnWndProc = nb_popup_proc;
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpszClassName = L"NativeBit.Popup";
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return 0;
    HWND panel = CreateWindowExW(style, cls.lpszClassName, L"", WS_POPUP,
        map.left, map.top, map.width, map.height, win->hwnd, nullptr, cls.hInstance, nullptr);
    if (!panel) return 0;
    auto *p = new NbWinWindowContext();
    p->hwnd = panel;
    p->app = win->app;
    p->popup_owner = win;
    SetWindowLongPtrW(panel, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(win));
    pool.push_back(p);
  }
  auto *p = pool[size_t(idx)];
  if (DWORD(GetWindowLongPtrW(p->hwnd, GWL_EXSTYLE)) != style)
    SetWindowLongPtrW(p->hwnd, GWL_EXSTYLE, style);
  if (!SetWindowPos(p->hwnd, nullptr, map.left, map.top, map.width, map.height,
                    SWP_NOACTIVATE | SWP_NOZORDER)) return 0;
  p->width_px = map.width;
  p->height_px = map.height;
  p->scale_factor = map.scale;
  if (nb_win_d3d11_window_submit_ext(p, bytes, n, extra, m) != NB_SUBMIT_ACCEPTED) return 0;
  planes.push_back(map);
  return 1;
}

extern "C" void nb_popup_finish(int64_t handle, int32_t count) {
  auto *win = nb_win_from_handle(handle);
  auto &pool = win->panels;
  const size_t keep = win->alive ? size_t(count) + 4 : 0;
  for (size_t i = pool.size(); i > size_t(count); --i) {
    auto *p = pool[i - 1];
    ShowWindow(p->hwnd, SW_HIDE);
    if (i > keep) {
      nb_win_d3d11_window_detach(p);
      DestroyWindow(p->hwnd);
      delete p;
      pool.pop_back();
    }
  }
  win->visible_planes.swap(win->staged_planes);
  win->visible_planes.resize(size_t(count));
  win->staged_planes.clear();
  for (int i = 0; i < count; ++i) {
    HWND panel = pool[size_t(i)]->hwnd;
    if (!IsWindowVisible(panel) && !SetWindowPos(panel, HWND_TOP, 0, 0, 0, 0,
        SWP_SHOWWINDOW | SWP_NOACTIVATE | SWP_NOSIZE | SWP_NOMOVE)) {
      win->close_popups = 2;
      nb_popup_finish(handle, 0);
      nb_win_window_notify_surface_changed(win->app);
      break;
    }
  }
}

extern "C" int32_t nb_popup_take_close(int64_t handle) {
  return std::exchange(nb_win_from_handle(handle)->close_popups, 0);
}

extern "C" int32_t nb_promise(int64_t key,int op,int i,int64_t limit,uint8_t *buf,int64_t *size) {
  if (!op) return 1;
  auto p=reinterpret_cast<NbPromise *>(key);
  if (op==1) return p->count;
  if (op==4) { p->ticket=p->shared_from_this(); p->left=limit; return p->count; }
  if (op==6) {
    p->stopped=true;
    auto job=std::move(p->ticket);
    if (p->ready) std::thread([job] {
      for (int j=0;j<job->count;j++) DeleteFileW(job->items[j].path.c_str());
      RemoveDirectoryW(job->root.c_str());
    }).detach();
    return 0;
  }
  if (i<0 || i>=p->count || op==3) return 0;
  auto &item=p->items[i];
  if (op==2) *size=item.size;
  else if (int status=item.status; status!=1) return status;
  std::string text;
  if (!nb_path_to_utf8((op==2 ? item.name : item.path).c_str(),&text) || text.size()>32768)
    return op==2 ? 0 : -1;
  memcpy(buf,text.data(),text.size());
  return static_cast<int>(text.size());
}

std::weak_ptr<void> nb_win_test_drag_state(int64_t h) {
  return nb_extra(nb_win_from_handle(h)).drag;
}

IDropTarget *nb_win_test_file_target(int64_t h) {
  auto target=Microsoft::WRL::Make<NbFileTarget>();
  target->win=nb_win_from_handle(h);
  return target.Detach();
}

int nb_win_test_drag(decltype(&DoDragDrop) run) {
  auto state = std::make_shared<NbDrag>();
  std::thread(nb_drag_worker, state, true, std::vector<uint8_t>{}, u"", u"https://example.org", run).join();
  return state->result.load();
}

void nb_win_set_typing_cursor_hidden(NbWinWindowContext *win, bool hidden) {
  if (win == nullptr) return;
  if (hidden) {
    BOOL vanish = TRUE;
    if (SystemParametersInfoW(SPI_GETMOUSEVANISH, 0, &vanish, 0) && !vanish) return;
  }
  NbWindowExtra &ex = nb_extra(win);
  if (ex.cursor_hidden_typing == hidden) return;
  ex.cursor_hidden_typing = hidden;
  if (win != nb_locked && win->hwnd != nullptr && ex.pointer_inside && win->is_key) {
    SetCursor(hidden ? nullptr : nb_cursor_for_kind(ex.cursor_kind));
  }
}
// ---------------------------------------------------------------------------
// Lane B private helpers exported to ledger / tsf / uia.
// ---------------------------------------------------------------------------

NbWinWindowContext *nb_win_window_find(NbWinAppContext *app, uint32_t window_id) {
  if (app == nullptr) return nullptr;
  return nb_find_window(app, window_id);
}

int32_t nb_win_window_inject_key(
    NbWinAppContext *app,
    uint32_t window_id,
    uint32_t vk,
    uint32_t extended_flag,
    uint32_t mods,
    int32_t phase,
    const uint16_t *text_utf16,
    int32_t text_len) {
  NbWinWindowContext *win = nb_find_window(app, window_id);
  if (win == nullptr) return 0;
  NbShellApp *sh = nb_shell(app);
  bool queue = nb_win_ledger_has_pending_barrier(app);
  {
    NbWinSrwWriteGuard g(&g_shell_lock);
    queue = queue || !sh->blocked_keys.empty();
    if (queue) {
      NbBlockedKey k;
      k.window_id = window_id;
      k.vk = vk;
      k.extended = extended_flag;
      k.mods = mods;
      k.phase = phase;
      if (text_utf16 != nullptr && text_len > 0) k.text.assign(text_utf16, text_utf16 + text_len);
      sh->blocked_keys.push_back(std::move(k));
    }
  }
  if (queue) return 1;
  nb_encode_key(
      win, vk, extended_flag, static_cast<uint16_t>(mods & 0xFFFFU), static_cast<uint8_t>(phase),
      text_utf16, static_cast<size_t>(text_len > 0 ? text_len : 0),
      (text_utf16 != nullptr && text_len > 0) ? text_utf16 : nullptr,
      static_cast<size_t>(text_len > 0 ? text_len : 0));
  return 1;
}

void nb_win_window_set_key(NbWinAppContext *app, uint32_t window_id, bool key) {
  NbWinWindowContext *win = nb_find_window(app, window_id);
  if (win == nullptr) return;
  win->is_key = key;
  nb_win_tsf_on_focus_changed(win, key);
}

// Single-writer pump. Never dequeues OS input while the ledger holds undrained entries or an
// unacknowledged focus barrier; sleeps in MsgWaitForMultipleObjectsEx (0 ticks when silent).
void nb_win_window_pump(NbWinAppContext *app, int32_t wait_ms) {
  if (app == nullptr) return;
  NbShellApp *sh = nb_shell(app);
  HANDLE ev = nb_win_ledger_wake_handle(app);
  if (ev != nullptr) ResetEvent(ev);
  // A callback just before ResetEvent still owns a turn.
  if (app->service_ready.exchange(false)) wait_ms = 0;
  const bool ui = (app->ui_thread_id == 0U || GetCurrentThreadId() == app->ui_thread_id);
  auto pump_os = [&]() {
    if (!ui) return;
    bool busy = nb_win_ledger_is_busy(app);
    MSG msg;
    for (int i = 0; i < 512; i++) {
      const UINT filter = busy ? (PM_QS_POSTMESSAGE | PM_QS_PAINT | PM_QS_SENDMESSAGE) : 0U;
      if (!PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE | filter)) break;
      if (msg.message == WM_QUIT) {
        (void)nb_win_ledger_request_quit(app);
        continue;
      }
      if (app->view_windows && msg.hwnd) {
        HWND root = GetAncestor(msg.hwnd, GA_ROOT);
        if (root != msg.hwnd) {
          NbWinViews *plane = nullptr;
          {
            NbWinSrwReadGuard guard(&app->windows_lock);
            for (const auto &entry : app->windows)
              if (entry.second->hwnd == root) plane = entry.second->views;
          }
          if (plane && plane->translate(msg)) continue;
        }
      }
      if (msg.message >= WM_KEYFIRST && msg.message <= WM_KEYLAST) TranslateMessage(&msg);
      DispatchMessageW(&msg);
      // Apply click/Tab ownership before taking another key from the OS queue.
      if (app->view_windows && (msg.message == WM_LBUTTONDOWN ||
          (msg.message == WM_KEYDOWN && (msg.wParam == VK_TAB || msg.wParam == VK_ESCAPE)))) break;
      if (!busy && nb_win_ledger_has_pending_barrier(app)) busy = true;
    }
  };
  nb_drain_blocked_keys(app);
  pump_os();
  if (nb_win_ledger_entry_count(app) > 0U || wait_ms == 0) return;
  const uint64_t serial = sh->surface_serial.load();
  if (serial != sh->seen_surface_serial) {
    sh->seen_surface_serial = serial;
    return;
  }
  DWORD timeout = (wait_ms < 0) ? INFINITE : static_cast<DWORD>(wait_ms);
  {
    NbWinSrwReadGuard g(&app->windows_lock);
    for (const auto &kv : app->windows) {
      if (kv.second != nullptr && kv.second->alive && kv.second->frame_demand && timeout > 16U) {
        timeout = 16U;
      }
    }
  }
  DWORD res = WAIT_TIMEOUT;
  if (ui) {
    const DWORD mask = nb_win_ledger_has_pending_barrier(app)
                           ? (QS_POSTMESSAGE | QS_PAINT | QS_SENDMESSAGE | QS_TIMER)
                           : QS_ALLINPUT;
    res = MsgWaitForMultipleObjectsEx(
        ev != nullptr ? 1U : 0U, ev != nullptr ? &ev : nullptr, timeout, mask, MWMO_INPUTAVAILABLE);
  } else if (ev != nullptr) {
    res = WaitForSingleObject(ev, timeout);
  }
  if (res == WAIT_TIMEOUT || res == WAIT_FAILED) return;
  nb_drain_blocked_keys(app);
  pump_os();
  if (nb_win_ledger_entry_count(app) == 0U && sh->surface_serial.load() == sh->seen_surface_serial) {
    app->idle_pump_ticks.fetch_add(1);
  }
}

// ---------------------------------------------------------------------------
// nb_win_internal.h contract owned by nb_win_window.cpp
// ---------------------------------------------------------------------------

void nb_win_window_cleanup_all_on_app_destroy(NbWinAppContext *app) {
  if (app == nullptr) return;
  std::vector<NbWinWindowContext *> wins;
  {
    NbWinSrwWriteGuard g(&app->windows_lock);
    for (auto &kv : app->windows) {
      if (kv.second != nullptr) wins.push_back(kv.second);
    }
    app->windows.clear();
  }
  for (NbWinWindowContext *w : wins) nb_destroy_window_internal(w, false);
  NbShellApp *sh = nullptr;
  {
    NbWinSrwWriteGuard g(&g_shell_lock);
    auto it = g_shell_apps.find(app);
    if (it != g_shell_apps.end()) {
      sh = it->second;
      g_shell_apps.erase(it);
    }
  }
  if (sh == nullptr) return;
  std::vector<DWORD> threads;
  {
    NbWinSrwWriteGuard g(&sh->dialogs->lock);
    sh->dialogs->app = nullptr;
    for (auto &kv : sh->dialogs->recs) {
      if (kv.second.pending) {
        kv.second.pending = false;
        if (kv.second.thread_id != 0U) threads.push_back(kv.second.thread_id);
      }
    }
    sh->dialogs->recs.clear();
  }
  for (DWORD t : threads) EnumThreadWindows(t, nb_close_thread_window, 0);
  delete sh;
}

void nb_win_window_notify_surface_changed(NbWinAppContext *app) {
  if (app == nullptr) return;
  nb_shell(app)->surface_serial.fetch_add(1ULL);
  nb_win_ledger_wake_ui(app);
}

static int64_t nb_create_peer_window(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt,
    bool unified_titlebar) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr) return 0;
  const DWORD thread_id = GetCurrentThreadId();
  if (app->ui_thread_id != 0U && app->ui_thread_id != thread_id) return 0;
  nb_ensure_process_dpi_awareness();
  if (!nb_register_class()) return 0;
  if (app->ui_thread_id == 0U) app->ui_thread_id = thread_id;
  (void)nb_shell(app);
  NbWinWindowContext *win = nb_new_window_ctx(app);
  // WM_NCCALCSIZE runs during CreateWindowExW, before the client area is measured.
  win->unified_titlebar = unified_titlebar;
  const std::wstring title = nb_utf8_to_wide(title_utf8, title_len);
  const DWORD style = WS_OVERLAPPEDWINDOW;
  HWND hwnd = CreateWindowExW(
      WS_EX_APPWINDOW | (app->composition ? WS_EX_NOREDIRECTIONBITMAP : 0),
      kWindowClassName, title.c_str(), style, CW_USEDEFAULT, CW_USEDEFAULT, 800,
      600, nullptr, nullptr, GetModuleHandleW(nullptr), win);
  if (hwnd == nullptr) {
    delete win;
    return 0;
  }
  win->hwnd = hwnd;
  nb_apply_frame_margins(win);
  SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
               SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  // Size the client area to width_pt x height_pt at this monitor's DPI.
  const float s = nb_scale_for_hwnd(hwnd);
  const int32_t want_w = static_cast<int32_t>(std::lround(static_cast<double>(width_pt > 0 ? width_pt : 800) * s));
  const int32_t want_h = static_cast<int32_t>(std::lround(static_cast<double>(height_pt > 0 ? height_pt : 600) * s));
  RECT wr{};
  RECT cr{};
  GetWindowRect(hwnd, &wr);
  GetClientRect(hwnd, &cr);
  SetWindowPos(
      hwnd, nullptr, 0, 0, want_w + ((wr.right - wr.left) - (cr.right - cr.left)),
      want_h + ((wr.bottom - wr.top) - (cr.bottom - cr.top)), SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
  (void)nb_sync_metrics(win, false);
  nb_register_window(win);
  nb_win_tsf_init_window(win);
  nb_win_uia_init_window(win);
  if (!nb_win_d3d11_window_attach(win)) {
    nb_destroy_window_internal(win, true);
    return 0;
  }
  return static_cast<int64_t>(reinterpret_cast<uintptr_t>(win));
}

// ---------------------------------------------------------------------------
// Public C ABI
// ---------------------------------------------------------------------------

extern "C" {

void nb_host_app_set_shutdown_reason(int64_t app_handle, const uint16_t *reason, int32_t length) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (!app) return;
  if (reason && length > 0) app->shutdown_reason.assign(reason, reason + length);
  else app->shutdown_reason.clear();
  if (HWND owner = app->shutdown_blocker) {
    app->clear_shutdown_reason();
    if (!app->shutdown_reason.empty() && ShutdownBlockReasonCreate(owner, app->shutdown_reason.c_str())) {
      app->shutdown_blocker = owner;
    }
  }
}

int64_t nb_win_window_create_standard(
    int64_t app_handle, const uint8_t *title_utf8, int32_t title_len, int32_t width_pt,
    int32_t height_pt) {
  return nb_create_peer_window(app_handle, title_utf8, title_len, width_pt, height_pt, false);
}

int64_t nb_host_window_create_ex(
    int64_t app_handle, uint32_t role, uint32_t domain_policy, uint32_t owner_window_id,
    const uint8_t *title_utf8, int32_t title_len, int32_t width_pt, int32_t height_pt) {
  (void)owner_window_id;
  if (role != NB_WINDOW_ROLE_PEER || domain_policy != NB_DOMAIN_MAIN_SHARED) return 0;
  return nb_create_peer_window(app_handle, title_utf8, title_len, width_pt, height_pt, true);
}

int64_t nb_host_window_create(
    int64_t app_handle, const uint8_t *title_utf8, int32_t title_len, int32_t width_pt,
    int32_t height_pt) {
  return nb_host_window_create_ex(
      app_handle, NB_WINDOW_ROLE_PEER, NB_DOMAIN_MAIN_SHARED, 0U, title_utf8, title_len, width_pt,
      height_pt);
}

void nb_host_window_destroy(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  nb_destroy_window_internal(win, true);
}

int32_t nb_host_peer_point(int64_t window, int32_t mode, float x, float y, uint32_t *id, float *xy) {
  auto src = nb_win_from_handle(window);
  if (mode || !src || !src->alive || !std::isfinite(x) || !std::isfinite(y)) return -1;
  POINT p{std::lround(x * src->scale_factor), std::lround(y * src->scale_factor)};
  if (!ClientToScreen(src->hwnd, &p)) return -1;
  HWND target = WindowFromPoint(p);
  RECT r{};
  if (!target || !ScreenToClient(target, &p) || !GetClientRect(target, &r) || !PtInRect(&r,p)) return -1;
  NbWinSrwReadGuard guard(&src->app->windows_lock);
  for (const auto &entry : src->app->windows) {
    auto w = entry.second;
    if (w && w->alive && w->hwnd == target) {
      *id = entry.first;
      nb_pointer_xy(w, p.x, p.y, xy[0], xy[1]);
      return 0;
    }
  }
  return -1;
}

void nb_host_file_hover(int64_t window, NbFileHover cb) {
  if (auto win = nb_win_from_handle(window)) nb_extra(win).hover = cb;
}
void nb_host_hover_bytes(int64_t ptr, uint8_t *out, int32_t count) {
  std::memcpy(out, reinterpret_cast<const void *>(ptr), static_cast<size_t>(count));
}
int32_t nb_host_window_set_file_drop(int64_t window_handle, int32_t enabled) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || !win->alive) return 0;
  auto &ex = nb_extra(win);
  ex.accepts_file_drops = enabled != 0;
  if (!enabled) ex.hover = nullptr;
  if (!win->hwnd) return 1;
  if (enabled && !ex.registered && SUCCEEDED(OleInitialize(nullptr))) {
    auto target = Microsoft::WRL::Make<NbFileTarget>();
    if (target) target->win = win;
    ex.registered = target && SUCCEEDED(RegisterDragDrop(win->hwnd, target.Get()));
    if (!ex.registered) OleUninitialize();
  } else if (!enabled && ex.registered) {
    RevokeDragDrop(win->hwnd);
    ex.registered = false;
    OleUninitialize();
  }
  if (!ex.registered) DragAcceptFiles(win->hwnd, enabled ? TRUE : FALSE);
  return 1;
}

void nb_host_window_show(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  if (win->hwnd != nullptr) {
    const bool panel = nb_extra(win).panel || nb_extra(win).quiet_show;
    nb_extra(win).quiet_show = false;
    ShowWindow(win->hwnd, panel ? SW_SHOWNOACTIVATE : SW_SHOW);
    if (!panel) SetForegroundWindow(win->hwnd);
    (void)nb_sync_metrics(win, false);
  }
  nb_emit_viewport(win);
}

uint32_t nb_host_window_id(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  return (win != nullptr) ? win->window_id : 0U;
}

int64_t nb_host_window_resource_domain(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  return (win != nullptr) ? static_cast<int64_t>(reinterpret_cast<uintptr_t>(win->app)) : 0;
}

int32_t nb_host_window_is_key(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  return (win != nullptr && win->is_key) ? 1 : 0;
}

uint32_t nb_host_window_metrics_gen(int64_t window_handle) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  return (win != nullptr) ? win->metrics_gen.load() : 0U;
}

int32_t nb_host_window_get_metrics(int64_t window_handle, int32_t *out_px_wh, float *out_scale) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || out_px_wh == nullptr || out_scale == nullptr) return 0;
  out_px_wh[0] = win->width_px;
  out_px_wh[1] = win->height_px;
  out_scale[0] = (win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
  return 1;
}

int32_t nb_host_window_submit_ext(
    int64_t window_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || !win->alive) return NB_SUBMIT_RETRY;
  nb_win_tsf_on_submit_begin(win);
  nb_win_uia_on_submit_begin(win);
  const int32_t result = std::exchange(win->force_next_submit_retry, false)
      ? NB_SUBMIT_RETRY : nb_win_d3d11_window_submit_ext(win, base_bytes, base_len, sidecar_bytes, sidecar_len);
  if (result != NB_SUBMIT_ACCEPTED) win->staged_planes.clear();
  return result;
}

int32_t nb_host_window_submit(int64_t window_handle, const uint8_t *packet_bytes, int32_t packet_len) {
  return nb_host_window_submit_ext(window_handle, packet_bytes, packet_len, nullptr, 0);
}

void nb_host_window_set_cursor(int64_t window_handle, int32_t cursor_kind) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  NbWindowExtra &ex = nb_extra(win);
  ex.cursor_kind = cursor_kind;
  if (win != nb_locked && win->hwnd != nullptr && ex.pointer_inside && win->is_key && !ex.cursor_hidden_typing) {
    SetCursor(nb_cursor_for_kind(cursor_kind));
  }
}

void nb_host_window_set_frame_demand(int64_t window_handle, int32_t active) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  win->frame_demand = (active != 0);
  if (win->frame_demand) nb_win_ledger_wake_ui(win->app);
}

void nb_host_window_set_drag_rects(
    int64_t window_handle, uint32_t metrics_gen, const float *rects_xywh, int32_t rect_count) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  if (metrics_gen != win->metrics_gen.load()) return;  // Stale generation: drop safely.
  win->drag_rects.clear();
  win->drag_rects_metrics_gen = metrics_gen;
  if (rects_xywh == nullptr || rect_count <= 0) return;
  const int32_t capped = (rect_count > 256) ? 256 : rect_count;
  for (int32_t i = 0; i < capped; i++) {
    const size_t b = static_cast<size_t>(i) * 4U;
    NbWinDragRect r{rects_xywh[b], rects_xywh[b + 1U], rects_xywh[b + 2U], rects_xywh[b + 3U]};
    if (std::isfinite(r.x) && std::isfinite(r.y) && std::isfinite(r.w) && std::isfinite(r.h) &&
        r.w > 0.0f && r.h > 0.0f) {
      win->drag_rects.push_back(r);
    }
  }
}

int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || out_insets == nullptr || win->hwnd == nullptr) return 0;
  out_insets[0] = win->unified_titlebar ? win->titlebar_height_pt : 0.0f;
  out_insets[1] = 0.0f;  // Caption buttons live on the right on Windows.
  return 1;
}

void nb_win_set_controls(int64_t window_handle, uint32_t gen, const float *xywh_kind, int32_t count) {
  auto *win = nb_win_from_handle(window_handle);
  if (!win || win->metrics_gen.load() != gen) return;
  win->controls_gen = gen;
  win->controls.clear();
  for (int32_t i = 0; xywh_kind && i < count; ++i) {
    const float *p = xywh_kind + static_cast<size_t>(i) * 5U;
    const int hit = p[4] == 1.0f ? HTMINBUTTON : p[4] == 2.0f ? HTMAXBUTTON : HTCLOSE;
    win->controls.push_back({{p[0], p[1], p[2], p[3]}, hit});
  }
}

void nb_win_set_resize_regions(int64_t window_handle, uint32_t gen, const float *xywh_edge, int32_t count) {
  auto *win = nb_win_from_handle(window_handle);
  if (!win || win->metrics_gen.load() != gen) return;
  win->resize_gen = gen;
  win->resize_regions.clear();
  for (int32_t i = 0; xywh_edge && i < count; ++i) {
    const float *p = xywh_edge + static_cast<size_t>(i) * 5U;
    const int hit = static_cast<int>(p[4]);
    if (hit >= HTLEFT && hit <= HTBOTTOMRIGHT)
      win->resize_regions.push_back({{p[0], p[1], p[2], p[3]}, hit});
  }
}

int32_t nb_win_window_action(int64_t window_handle, int32_t action) {
  auto *win = nb_win_from_handle(window_handle);
  if (!win || !win->hwnd) return 0;
  HWND hwnd = win->hwnd;
  switch (action) {
    case 0: return IsZoomed(hwnd) ? 1 : 0;
    case 1: return PostMessageW(hwnd, WM_SYSCOMMAND, SC_MINIMIZE, 0);
    case 2: return PostMessageW(hwnd, WM_SYSCOMMAND, IsZoomed(hwnd) ? SC_RESTORE : SC_MAXIMIZE, 0);
    case 3: return PostMessageW(hwnd, WM_CLOSE, 0, 0);
    default: return 0;
  }
}

void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return;
  const bool want = (enabled != 0);
  if (win->unified_titlebar == want) return;
  win->unified_titlebar = want;
  if (win->hwnd != nullptr) {
    nb_apply_frame_margins(win);
    SetWindowPos(
        win->hwnd, nullptr, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED);
  }
  nb_bump_metrics_gen(win);
  nb_emit_viewport(win);
}

int32_t nb_host_menu_set(int64_t window_handle, const uint8_t *menu_bytes, int32_t menu_len) {
  (void)window_handle;
  (void)menu_bytes;
  (void)menu_len;
  return 0;
}

int32_t nb_host_menu_popup(
    int64_t window_handle, const uint8_t *menu_bytes, int32_t menu_len, float x_pt, float y_pt,
    uint32_t trigger_seq_id) {
  (void)window_handle;
  (void)menu_bytes;
  (void)menu_len;
  (void)x_pt;
  (void)y_pt;
  (void)trigger_seq_id;
  return 0;
}

uint64_t nb_host_dialog_begin(
    int64_t app_handle, int64_t window_handle, uint32_t kind, const uint8_t *spec_bytes,
    int32_t spec_len) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (app == nullptr || win == nullptr || win->app != app || win->hwnd == nullptr ||
      spec_bytes == nullptr || spec_len < 16 || kind < 1U || kind > 3U) {
    return 0ULL;
  }
  const size_t total = static_cast<size_t>(spec_len);
  if (nb_rd_u32(spec_bytes) != 0x4E424447U || nb_rd_u32(spec_bytes + 4) != 1U) return 0ULL;
  const uint32_t flags = nb_rd_u32(spec_bytes + 8);
  if ((flags & ~1U) != 0U) return 0ULL;
  const uint32_t ext_count = nb_rd_u32(spec_bytes + 12);
  if (ext_count > 128U) return 0ULL;
  std::unique_ptr<NbDialogJob> job(new NbDialogJob());
  size_t off = 16U;
  if (!nb_read_lp_utf8(spec_bytes, total, &off, &job->title) ||
      !nb_read_lp_utf8(spec_bytes, total, &off, &job->prompt) ||
      !nb_read_lp_utf8(spec_bytes, total, &off, &job->default_name) ||
      !nb_read_lp_utf8(spec_bytes, total, &off, &job->default_dir)) {
    return 0ULL;
  }
  for (uint32_t i = 0U; i < ext_count; i++) {
    std::wstring e;
    if (!nb_read_lp_utf8(spec_bytes, total, &off, &e)) return 0ULL;
    if (!e.empty()) job->exts.push_back(std::move(e));
  }
  if (off != total) return 0ULL;
  NbShellApp *sh = nb_shell(app);
  uint64_t req = 0ULL;
  {
    NbWinSrwWriteGuard g(&sh->dialogs->lock);
    for (const auto &kv : sh->dialogs->recs) {
      if (kv.second.window_id == win->window_id && kv.second.pending) return 0ULL;
    }
    if (sh->dialogs->next_req_id == UINT64_MAX) return 0ULL;
    req = ++sh->dialogs->next_req_id;
    NbDialogRec rec;
    rec.window_id = win->window_id;
    rec.kind = kind;
    sh->dialogs->recs[req] = std::move(rec);
  }
  job->hub = sh->dialogs;
  job->req_id = req;
  job->kind = kind;
  job->choose_dirs = (flags & 1U) != 0U && kind != 3U;
  job->owner = win->hwnd;
  DWORD tid = 0U;
  NbDialogJob *raw = job.release();
  HANDLE th = CreateThread(nullptr, 0, nb_dialog_thread, raw, 0, &tid);
  if (th == nullptr) {
    delete raw;
    std::vector<std::string> err{"dialog_thread_failed"};
    nb_dialog_finalize(sh->dialogs, req, 2U, std::move(err));
    return req;
  }
  CloseHandle(th);
  {
    NbWinSrwWriteGuard g(&sh->dialogs->lock);
    auto it = sh->dialogs->recs.find(req);
    if (it != sh->dialogs->recs.end()) it->second.thread_id = tid;
  }
  return req;
}

int32_t nb_host_dialog_cancel(int64_t app_handle, uint64_t req_id) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || req_id == 0ULL) return 0;
  NbShellApp *sh = nb_shell(app);
  DWORD tid = 0U;
  {
    NbWinSrwReadGuard g(&sh->dialogs->lock);
    auto it = sh->dialogs->recs.find(req_id);
    if (it == sh->dialogs->recs.end() || !it->second.pending) return 0;
    tid = it->second.thread_id;
  }
  nb_dialog_finalize(sh->dialogs, req_id, 0U, std::vector<std::string>());
  if (tid != 0U) EnumThreadWindows(tid, nb_close_thread_window, 0);
  return 1;
}

int32_t nb_host_dialog_read(
    int64_t app_handle, uint64_t req_id, uint32_t *out_status, uint32_t *out_count,
    uint8_t *out_str_buf, int32_t str_cap, int32_t *out_str_bytes) {
  if (out_str_bytes != nullptr) *out_str_bytes = 0;
  if (out_status != nullptr) *out_status = 0U;
  if (out_count != nullptr) *out_count = 0U;
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || req_id == 0ULL || str_cap < 0) return NB_POLL_ERROR;
  NbShellApp *sh = nb_shell(app);
  NbWinSrwReadGuard g(&sh->dialogs->lock);
  auto it = sh->dialogs->recs.find(req_id);
  if (it == sh->dialogs->recs.end() || it->second.pending) return 0;
  std::vector<uint8_t> packed;
  for (const std::string &p : it->second.paths) {
    const uint32_t n = static_cast<uint32_t>(p.size());
    packed.push_back(static_cast<uint8_t>(n & 0xFFU));
    packed.push_back(static_cast<uint8_t>((n >> 8) & 0xFFU));
    packed.push_back(static_cast<uint8_t>((n >> 16) & 0xFFU));
    packed.push_back(static_cast<uint8_t>((n >> 24) & 0xFFU));
    packed.insert(packed.end(), p.begin(), p.end());
  }
  if (packed.size() > static_cast<size_t>(INT32_MAX)) return NB_POLL_ERROR;
  if (out_str_bytes != nullptr) *out_str_bytes = static_cast<int32_t>(packed.size());
  if (out_status != nullptr) *out_status = it->second.status;
  if (out_count != nullptr) *out_count = static_cast<uint32_t>(it->second.paths.size());
  if (packed.size() > static_cast<size_t>(str_cap)) return NB_POLL_BUFFER_TOO_SMALL;
  if (!packed.empty() && out_str_buf != nullptr) std::memcpy(out_str_buf, packed.data(), packed.size());
  return 1;
}

void nb_host_dialog_release(int64_t app_handle, uint64_t req_id) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || req_id == 0ULL) return;
  NbShellApp *sh = nb_shell(app);
  NbWinSrwWriteGuard g(&sh->dialogs->lock);
  auto it = sh->dialogs->recs.find(req_id);
  if (it != sh->dialogs->recs.end() && !it->second.pending) sh->dialogs->recs.erase(it);
}

static UINT nb_html_format() {
  static const UINT format = RegisterClipboardFormatW(L"HTML Format");
  return format;
}

// Puts a copy of the bytes on the open clipboard, with a zero of `terminator` bytes behind them.
static bool nb_put_clipboard(UINT format, const void *data, size_t bytes, size_t terminator) {
  if (format == 0U) return false;
  HGLOBAL mem = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, bytes + terminator);
  if (mem == nullptr) return false;
  void *dst = GlobalLock(mem);
  bool ok = false;
  if (dst != nullptr) {
    if (bytes > 0U) std::memcpy(dst, data, bytes);
    GlobalUnlock(mem);
    ok = SetClipboardData(format, mem) != nullptr;
  }
  if (!ok) GlobalFree(mem);
  return ok;
}

int nb_clip_cf_html(void) { return 1; }
int64_t nb_clip_open(int64_t app) {
  if (nbClip || !nb_clipboard_owner()) return 0;
  nbClip=new NbClipboard{reinterpret_cast<NbWinAppContext *>(app)};
  return reinterpret_cast<int64_t>(nbClip);
}

int nb_clip_watch(int64_t h,int mode) {
  auto &c=*reinterpret_cast<NbClipboard *>(h);
  if (mode==2) return std::exchange(c.changed,false);
  if (mode && !c.watching && !AddClipboardFormatListener(nb_clipboard_owner())) return 0;
  if (!mode && c.watching) RemoveClipboardFormatListener(nb_clipboard_owner());
  c.watching=mode!=0;
  c.changed=false;
  return 1;
}

void nb_clip_close(int64_t h) {
  nb_clip_watch(h,0);
  expireClip(nb_clipboard_owner());
  disarmClip(nb_clipboard_owner());
  delete std::exchange(nbClip,nullptr);
}

static UINT nb_private_type(const uint8_t *name,int len) {
  return RegisterClipboardFormatA(std::string(reinterpret_cast<const char *>(name),len).c_str());
}

int nb_clip_read(int64_t,const uint8_t *name,int len,uint8_t *out,int cap) {
  UINT fmt=nb_private_type(name,len);
  if (!fmt || !nb_open_clipboard()) return -2;
  int n=-1;
  if (HANDLE data=GetClipboardData(fmt)) {
    n=-4;
    if (auto p=static_cast<const uint8_t *>(GlobalLock(data))) {
      const size_t size=GlobalSize(data);
      uint32_t used=0;
      if (size>=4) std::memcpy(&used,p,4);
      if (size>=4 && used<=size-4 && used<=(16u<<20)) {
        n=static_cast<int>(used);
        if (out && cap>=n) std::memcpy(out,p+4,used);
      }
      GlobalUnlock(data);
    }
  }
  CloseClipboard();
  return n;
}

int nb_clip_offer(int64_t h,const uint8_t *name,int len,const uint8_t *bytes,int n,
                  const uint16_t *text,int units,const uint8_t *html,int size,int ttl) {
  if (n<0 || n>(16<<20)) return 0;
  auto &c=*reinterpret_cast<NbClipboard *>(h);
  const UINT fmt=ttl ? concealedFormat() : nb_private_type(name,len);
  // GlobalSize includes allocator padding. Preserve binary trailing zeros explicitly.
  std::vector<uint8_t> packed(4+static_cast<size_t>(n));
  std::memcpy(packed.data(),&n,4);
  if (n) std::memcpy(packed.data()+4,bytes,n);
  if (!fmt || !nb_open_clipboard()) return 0;
  const HWND hwnd=nb_clipboard_owner();
  bool ok=EmptyClipboard()!=FALSE;
  if (ok) {
    disarmClip(hwnd);
    ok=nb_put_clipboard(fmt,packed.data(),packed.size(),0) &&
       (!size || nb_put_clipboard(nb_html_format(),html,size,1)) &&
       nb_put_clipboard(CF_UNICODETEXT,text,static_cast<size_t>(units)*2,2);
    if (ok && ttl) {
      // A posted WM_TIMER from a previous copy must not expire the new one.
      static thread_local UINT_PTR next=0;
      c.secret=SetTimer(hwnd,++next,static_cast<UINT>(ttl),nullptr);
      ok=c.secret!=0;
    }
    if (!ok) EmptyClipboard();
  }
  CloseClipboard();
  return ok;
}

static int32_t nb_write_clipboard(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len, bool allow_fallback) {
  if (len < 0 || (len > 0 && utf16 == nullptr)) return 0;
  if (html_len < 0 || (html_len > 0 && html == nullptr)) return 0;
  bool ok = false;
  DWORD seq = GetClipboardSequenceNumber();
  if (nb_open_clipboard()) {
    if (EmptyClipboard()) {
      // The richest format goes first. Without it the text is still a copy.
      if (html_len > 0) {
        (void)nb_put_clipboard(nb_html_format(), html, static_cast<size_t>(html_len), 1U);
      }
      ok = nb_put_clipboard(
          CF_UNICODETEXT, utf16, static_cast<size_t>(len) * sizeof(wchar_t), sizeof(wchar_t));
    }
    CloseClipboard();
    seq = GetClipboardSequenceNumber();
  }
  NbWinSrwWriteGuard g(&g_clip_lock);
  if (ok) {
    g_clip_fallback.clear();
    g_clip_fallback_html.clear();
    g_clip_fallback_valid = false;
  } else if (allow_fallback) {
    // Headless (no interactive window station) fallback: process-local buffer.
    g_clip_fallback.clear();
    g_clip_fallback_html.clear();
    if (len > 0) g_clip_fallback.assign(utf16, utf16 + len);
    if (html_len > 0) g_clip_fallback_html.assign(html, html + html_len);
    g_clip_fallback_valid = true;
    g_clip_fallback_seq = seq;
  }
  return ok || allow_fallback ? 1 : 0;
}

int32_t nb_host_clipboard_set_utf16(const uint16_t *utf16, int32_t len) {
  return nb_write_clipboard(utf16, len, nullptr, 0, true);
}

int32_t nb_host_clipboard_write_system_utf16(const uint16_t *utf16, int32_t len) {
  return nb_write_clipboard(utf16, len, nullptr, 0, false);
}

int32_t nb_host_clipboard_set_rich(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len) {
  return nb_write_clipboard(utf16, len, html, html_len, true);
}

// The text and the HTML of one version of the clipboard. HTML of more than `max_html` bytes is left
// out, and none is asked for with 0. False when the clipboard cannot be read.
static bool nb_read_clipboard(
    std::vector<uint16_t> *text, std::vector<uint8_t> *html, size_t max_html) {
  {
    NbWinSrwReadGuard g(&g_clip_lock);
    if (g_clip_fallback_valid && g_clip_fallback_seq == GetClipboardSequenceNumber()) {
      *text = g_clip_fallback;
      if (g_clip_fallback_html.size() <= max_html) *html = g_clip_fallback_html;
      return true;
    }
  }
  if (!nb_open_clipboard()) return false;
  const auto read = [](UINT format, const auto &take) {
    HANDLE h = (format != 0U) ? GetClipboardData(format) : nullptr;
    const void *src = (h != nullptr) ? GlobalLock(h) : nullptr;
    if (src == nullptr) return;
    take(src, static_cast<size_t>(GlobalSize(h)));
    GlobalUnlock(h);
  };
  read(CF_UNICODETEXT, [text](const void *src, size_t size) {
    const uint16_t *units = static_cast<const uint16_t *>(src);
    size_t n = 0U;
    while (n < size / sizeof(uint16_t) && units[n] != 0U) n++;
    text->assign(units, units + n);
  });
  if (max_html > 0U) {
    read(nb_html_format(), [html, max_html](const void *src, size_t size) {
      const uint8_t *bytes = static_cast<const uint8_t *>(src);
      if (size <= max_html) html->assign(bytes, bytes + size);
    });
  }
  CloseClipboard();
  return true;
}

int64_t nb_win_begin_export(int64_t h,const uint16_t *name,int n,int64_t size,decltype(&DoDragDrop) run) {
  auto win=nb_win_from_handle(h);
  if (!win || !win->alive || !win->hwnd || !nb_offer_name(name,n)) return 0;
  auto &ex=nb_extra(win);
  if (run==DoDragDrop && (!ex.active_seq[0] || GetCapture()!=win->hwnd)) return 0;
  try {
    auto drag=std::make_shared<NbDrag>();
    drag->file=std::make_unique<NbExport>();
    auto &file=*drag->file;
    file.window=win->hwnd;
    file.name.assign(reinterpret_cast<const wchar_t *>(name),n);
    file.size=size;
    if (!file.event) return 0;
    auto ticket=std::make_unique<std::shared_ptr<NbDrag>>(drag);
    ex.drag=drag;
    if (run==DoDragDrop) ReleaseCapture();
    std::thread([drag,run]{ nb_drag_worker(drag,false,{},{},{},run); }).detach();
    return reinterpret_cast<int64_t>(ticket.release());
  } catch (...) { return 0; }
}

int64_t nb_offer(int64_t key,int op,uint32_t wid,const uint16_t *name,int n,const uint16_t *,int,int64_t size) {
  if (op==2) {
    if (!key) return 0;
    auto win=nb_find_window(reinterpret_cast<NbWinAppContext *>(key),wid);
    return nb_win_begin_export(reinterpret_cast<int64_t>(win),name,n,size,DoDragDrop);
  }
  auto ticket=reinterpret_cast<std::shared_ptr<NbDrag> *>(key);
  auto &drag=**ticket;
  auto &file=*drag.file;
  if (op<0) {
    if (!drag.result) drag.cancel();
    delete ticket;
    return 0;
  }
  if (op==1 && !file.replied) {
    file.path.assign(reinterpret_cast<const wchar_t *>(name),n);
    file.replied=true;
    SetEvent(file.event);
  }
  if (int status=drag.result) return status;
  return file.asked ? 1 : 0;
}

int32_t nb_host_transfer(int64_t window, int32_t kind, const uint8_t *png, int32_t n,
                         const uint16_t *paths, int32_t units, const uint16_t *text, int32_t length) {
  if (kind) {
    auto win = nb_win_from_handle(window);
    if (!win || !win->alive) return -1;
    auto &ex = nb_extra(win);
    if (kind < 0) return ex.drag ? ex.drag->result.load() : -1;
    if (!win->hwnd || !ex.active_seq[0] || GetCapture() != win->hwnd) return -1;
    try {
      ex.drag = std::make_shared<NbDrag>();
      ReleaseCapture();
      std::thread(nb_drag_worker, ex.drag, kind == 2, std::vector<uint8_t>(png, png+n),
          std::u16string(reinterpret_cast<const char16_t *>(paths), units),
          std::u16string(reinterpret_cast<const char16_t *>(text), length), DoDragDrop).detach();
      return 1;
    } catch (...) { return -1; }
  }
  if (FAILED(OleInitialize(nullptr))) return -1;
  struct End { ~End() { OleUninitialize(); } } end;
  Microsoft::WRL::ComPtr<IDataObject> object;
  if (FAILED(SHCreateDataObject(nullptr, 0, nullptr, nullptr, IID_PPV_ARGS(object.GetAddressOf())))) return -1;
  if (!nb_transfer_data(object.Get(), png, n, paths, units, text, length)) return -2;
  if (!nb_retry_clipboard([&] { return SUCCEEDED(OleSetClipboard(object.Get())); })) return 0;
  nb_retry_clipboard([] { return SUCCEEDED(OleFlushClipboard()); });
  return 1;
}

int32_t nb_host_clipboard_get_data(uint8_t *out, int32_t cap, int32_t limit) {
  // Keep WIC's encoded stream only between the size probe and its fill.
  static thread_local Microsoft::WRL::ComPtr<IStream> pending;
  static thread_local DWORD sequence;
  static thread_local int32_t encoded;
  auto saved = std::move(pending);
  {
    NbWinSrwReadGuard g(&g_clip_lock);
    if (g_clip_fallback_valid && g_clip_fallback_seq == GetClipboardSequenceNumber()) return 0;
  }
  if (limit <= 0 || !nb_open_clipboard()) return 0;
  struct Close { ~Close() { CloseClipboard(); } } close;
  const auto fill = [=](IStream *stream, int32_t n) {
    if (n > limit || (out && cap >= n && (FAILED(stream->Seek({}, STREAM_SEEK_SET, nullptr)) ||
        stream->Read(out, static_cast<ULONG>(n), nullptr) != S_OK))) return 0;
    return n;
  };
  if (cap > 0 && saved && sequence == GetClipboardSequenceNumber()) return fill(saved.Get(), encoded);
  const UINT png = RegisterClipboardFormatW(L"PNG");
  for (UINT fmt : {static_cast<UINT>(CF_HDROP), static_cast<UINT>(CF_UNICODETEXT), png, static_cast<UINT>(CF_DIBV5)}) {
    if (!fmt || !IsClipboardFormatAvailable(fmt)) continue;
    if (fmt == CF_UNICODETEXT) return 0;
    HANDLE h = GetClipboardData(fmt);
    if (!h) continue;
    const size_t size = GlobalSize(h);
    if (!size || size > static_cast<size_t>(limit)) return 0;
    if (fmt == CF_HDROP) {
      auto drop = static_cast<HDROP>(h);
      const UINT count = DragQueryFileW(drop, 0xFFFFFFFFU, nullptr, 0U);
      std::string paths;
      for (UINT i = 0; i < count; ++i) {
        const UINT len = DragQueryFileW(drop, i, nullptr, 0U);
        if (!len || len > kMaxDroppedPathUnits) return 0;
        std::wstring path(len + 1U, L'\0');
        std::string utf8;
        if (DragQueryFileW(drop, i, path.data(), len + 1U) != len ||
            !nb_path_to_utf8(path.c_str(), &utf8)) return 0;
        if (i) paths.push_back('\0');
        if (paths.size() + utf8.size() > static_cast<size_t>(limit)) return 0;
        paths += utf8;
      }
      int32_t n = static_cast<int32_t>(paths.size());
      if (out && cap >= n) std::memcpy(out, paths.data(), paths.size());
      return -n;
    }
    const void *src = GlobalLock(h);
    if (!src) return 0;
    int32_t n = static_cast<int32_t>(size);
    if (fmt == CF_DIBV5) {
      Microsoft::WRL::ComPtr<IStream> stream;
      n = nb_clip_dib(src, static_cast<DWORD>(size), stream, static_cast<DWORD>(limit));
      if (n > 0 && !cap) {
        pending = std::move(stream);
        sequence = GetClipboardSequenceNumber();
        encoded = n;
      } else if (n > 0) n = fill(stream.Get(), n);
    } else if (out && cap >= n) std::memcpy(out, src, size);
    GlobalUnlock(h);
    return n;
  }
  return 0;
}

int32_t nb_host_clipboard_get_rich(uint8_t *out_bytes, int32_t cap, int32_t max_html) {
  std::vector<uint16_t> text;
  std::vector<uint8_t> html;
  if (!nb_read_clipboard(&text, &html, max_html > 0 ? static_cast<size_t>(max_html) : 0U)) return -1;
  const uint32_t units = static_cast<uint32_t>(text.size());
  const size_t text_bytes = text.size() * sizeof(uint16_t);
  const size_t total = sizeof(units) + text_bytes + html.size();
  if (total > static_cast<size_t>(INT32_MAX)) return -1;
  if (out_bytes != nullptr && cap >= static_cast<int32_t>(total)) {
    std::memcpy(out_bytes, &units, sizeof(units));
    if (!text.empty()) std::memcpy(out_bytes + sizeof(units), text.data(), text_bytes);
    if (!html.empty()) {
      std::memcpy(out_bytes + sizeof(units) + text_bytes, html.data(), html.size());
    }
  }
  return static_cast<int32_t>(total);
}

int32_t nb_host_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16) {
  std::vector<uint16_t> text;
  std::vector<uint8_t> html;
  if (!nb_read_clipboard(&text, &html, 0U)) return -1;
  const size_t n = text.size();
  if (n > static_cast<size_t>(INT32_MAX)) return -1;
  if (out_utf16 != nullptr && cap_u16 > 0) {
    const size_t c = (n < static_cast<size_t>(cap_u16)) ? n : static_cast<size_t>(cap_u16);
    if (c > 0U) std::memcpy(out_utf16, text.data(), c * sizeof(uint16_t));
  }
  return static_cast<int32_t>(n);
}

int64_t nb_win_test_create_logical_window(
    int64_t app_handle, int32_t width_pt, int32_t height_pt, float scale_factor) {
  NbWinAppContext *app = nb_app_from_handle(app_handle);
  if (app == nullptr || width_pt <= 0 || height_pt <= 0) return 0;
  const float s = (std::isfinite(scale_factor) && scale_factor > 0.0f) ? scale_factor : 1.0f;
  if (app->ui_thread_id == 0U) app->ui_thread_id = GetCurrentThreadId();
  (void)nb_shell(app);
  NbWinWindowContext *win = nb_new_window_ctx(app);
  win->is_logical_test = true;
  win->scale_factor = s;
  win->width_px = static_cast<int32_t>(std::lround(static_cast<double>(width_pt) * s));
  win->height_px = static_cast<int32_t>(std::lround(static_cast<double>(height_pt) * s));
  nb_register_window(win);
  nb_win_tsf_init_window(win);
  nb_win_uia_init_window(win);
  if (!nb_win_d3d11_window_attach(win)) {
    nb_destroy_window_internal(win, true);
    return 0;
  }
  return static_cast<int64_t>(reinterpret_cast<uintptr_t>(win));
}

// Moves the logical client origin / scale WITHOUT touching TSF/UIA Accepted snapshots
// (simulates a monitor hop whose frame has not been Accepted yet).
int32_t nb_win_test_window_set_origin_px(
    int64_t window_handle, int32_t origin_x_px, int32_t origin_y_px, float scale_factor) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || !std::isfinite(scale_factor) || scale_factor <= 0.0f) return 0;
  win->client_origin_x_px = origin_x_px;
  win->client_origin_y_px = origin_y_px;
  if (std::fabs(scale_factor - win->scale_factor) > 1e-4f) {
    const float ratio = scale_factor / win->scale_factor;
    win->scale_factor = scale_factor;
    win->width_px = static_cast<int32_t>(std::lround(static_cast<double>(win->width_px) * ratio));
    win->height_px = static_cast<int32_t>(std::lround(static_cast<double>(win->height_px) * ratio));
    nb_bump_metrics_gen(win);
    nb_emit_viewport(win);
  }
  return 1;
}

int32_t nb_win_test_window_set_next_submit_retry(int64_t window_handle, int32_t force_retry) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr) return 0;
  win->force_next_submit_retry = (force_retry != 0);
  return 1;
}

int32_t nb_win_test_push_files_dropped(
    int64_t window_handle, const uint16_t *nul_separated_utf16, int32_t len_u16, float x_pt,
    float y_pt) {
  NbWinWindowContext *win = nb_win_from_handle(window_handle);
  if (win == nullptr || win->app == nullptr || len_u16 < 0 ||
      (len_u16 > 0 && nul_separated_utf16 == nullptr) || !nb_extra(win).accepts_file_drops) {
    return 0;
  }
  std::vector<std::wstring> paths;
  if (len_u16 > 0) paths.emplace_back();
  for (int32_t i = 0; i < len_u16; i++) {
    if (nul_separated_utf16[i] == 0U) {
      paths.emplace_back();
    } else {
      paths.back().push_back(static_cast<wchar_t>(nul_separated_utf16[i]));
    }
  }
  bool ok = true;
  for (const std::wstring &p : paths) ok = ok && !p.empty();
  const float s = win->scale_factor > 0.0f ? win->scale_factor : 1.0f;
  POINT pt{static_cast<LONG>(std::lround(x_pt * s)), static_cast<LONG>(std::lround(y_pt * s))};
  nb_push_dropped_paths(win, ok, paths, pt);
  return 1;
}

}  // extern "C"

namespace {
void nb_outer(RECT r, double *v) {
  v[0] = r.left; v[1] = r.top; v[2] = r.right - r.left; v[3] = r.bottom - r.top;
}

struct NbMonitorQuery { uint32_t skip; double *v; bool found; };

BOOL CALLBACK nb_monitor(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  auto &q = *reinterpret_cast<NbMonitorQuery *>(data);
  if (q.skip-- != 0) return TRUE;
  MONITORINFOEXW m{}; m.cbSize = sizeof(m);
  UINT x = 96, y = 96;
  if (!GetMonitorInfoW(monitor, &m) || FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &x, &y)))
    return FALSE;
  nb_outer(m.rcMonitor, q.v);
  nb_outer(m.rcWork, q.v + 4);
  uint32_t id = 0;
  for (wchar_t ch : m.szDevice) { if (!ch) break; id = id * 31U + ch; }
  q.v[8] = id; q.v[9] = x / 96.0; q.v[10] = !!(m.dwFlags & MONITORINFOF_PRIMARY);
  q.found = true;
  return FALSE;
}

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

static bool nb_win_supports_capture_exclusion() {
  using RtlGetVersionFn = LONG(WINAPI *)(OSVERSIONINFOW *);
  HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
  auto fn = ntdll ? reinterpret_cast<RtlGetVersionFn>(
                        GetProcAddress(ntdll, "RtlGetVersion"))
                  : nullptr;
  if (!fn) return false;
  OSVERSIONINFOW info{};
  info.dwOSVersionInfoSize = sizeof(info);
  return fn(&info) == 0 &&
         (info.dwMajorVersion > 10 ||
          (info.dwMajorVersion == 10 && info.dwBuildNumber >= 19041));
}
}

extern "C" int32_t nb_host_window_op(int64_t handle, uint32_t id, int32_t op, double *v,
                                     const uint16_t *text, int32_t len) {
  if (!handle) return 0;
  if (op == 32) { v[0] = GetKeyState(VK_CAPITAL) & 1; return 1; }
  if (op == 0) {
    nb_ensure_process_dpi_awareness();
    NbMonitorQuery query{id, v, false};
    EnumDisplayMonitors(nullptr, nullptr, nb_monitor, reinterpret_cast<LPARAM>(&query));
    return query.found;
  }
  auto *win = nb_find_window(nb_app_from_handle(handle), id);
  if (!win || !win->hwnd) return 0;
  if (op == 30) {
    v[0] = -1;
    if (IsWindowVisible(win->hwnd) && !IsIconic(win->hwnd)) {
      int rank = 0;
      for (HWND p = GetTopWindow(nullptr); p && rank < 65536; p = GetWindow(p, GW_HWNDNEXT), ++rank)
        if (p == win->hwnd) { v[0] = rank; break; }
    }
    return 1;
  }
  if (op == 31) { nb_extra(win).quiet_show = true; return 1; }
  if (op == 23) return nb_lock(win, static_cast<uint32_t>(v[0]), v[1] != 0);
  HWND h = win->hwnd;
  auto &ex = nb_extra(win);
  const bool on = v[0] != 0;
  const LONG_PTR style = GetWindowLongPtrW(h, GWL_STYLE);
  constexpr UINT flags = SWP_NOZORDER | SWP_NOACTIVATE;
  switch (op) {
    case 22: {
      auto &m = win->material;
      const bool enabled = m.surface != 0;
      if (win->views || win->pass_through || !win->app->composition || (on && !(v[1] >= 2 && v[1] <= 4))) return 0;
      if (!on && !enabled) return 1;
      constexpr DWORD backdrop = 38, immersive = 20;
      const int kind = on ? static_cast<int>(v[1]) : 1;
      if (FAILED(DwmSetWindowAttribute(h, backdrop, &kind, sizeof(kind)))) return 0;
      if (!enabled) DwmGetWindowAttribute(h, immersive, &m.was_dark, sizeof(m.was_dark));
      const BOOL dark = on ? (v[2] != 0) : m.was_dark;
      DwmSetWindowAttribute(h, immersive, &dark, sizeof(dark));
      m.surface = on ? static_cast<uint32_t>(v[3]) : 0;
      m.x = float(v[4]); m.y = float(v[5]); m.w = float(v[6]); m.h = float(v[7]);
      m.tint = 0.12f;
      m.reduced = nb_host_prefers_reduced_transparency() != 0;
      if (enabled != on) {
        nb_win_d3d11_window_detach(win);
        nb_apply_frame_margins(win);
        SetWindowPos(h, nullptr, 0, 0, 0, 0, flags | SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
        if (on && !nb_win_d3d11_window_attach(win)) {
          double reset[14]{};
          nb_host_window_op(handle, id, 22, reset, nullptr, 0);
          return 0;
        }
      }
      nb_emit_viewport(win);
      return 1;
    }
    case 21: {
      if (!(v[0] >= 1 && v[0] <= UINT32_MAX) || IsWindowVisible(h)) return 0;
      auto *owner = nb_find_window(win->app, static_cast<uint32_t>(v[0]));
      if (!owner || !owner->hwnd || owner == win) return 0;
      SetLastError(0);
      if (!SetWindowLongPtrW(h, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner->hwnd)) && GetLastError()) return 0;
      const auto bits = (GetWindowLongPtrW(h, GWL_EXSTYLE) & ~LONG_PTR(WS_EX_APPWINDOW)) | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW;
      if (!SetWindowLongPtrW(h, GWL_EXSTYLE, bits) && GetLastError()) return 0;
      ex.panel = true;
      return 1;
    }
    case 1: {
      RECT r{};
      if (!GetWindowRect(h, &r)) return 0;
      nb_outer(r, v);
      v[13] = nb_scale_for_hwnd(h);
      std::copy_n(ex.limits, 5, v + 4);
      v[9] = !!((win->pass_through ? ex.overlay_style : ex.saved_style ? ex.saved_style : style) & WS_THICKFRAME);
      v[10] = ex.saved_style != 0; v[11] = !!IsIconic(h); v[12] = !!IsZoomed(h);
      return 1;
    }
    case 2:
    case 3: {
      std::wstring title;
      if (op == 2) title.assign(reinterpret_cast<const wchar_t *>(text), static_cast<size_t>(len));
      else {
        if (on == ex.edited) return 1;
        title.resize(static_cast<size_t>(GetWindowTextLengthW(h)) + 1);
        title.resize(static_cast<size_t>(GetWindowTextW(h, title.data(), static_cast<int>(title.size()))));
        if (ex.edited) title.erase(0, 2);
      }
      const bool edited = op == 2 ? ex.edited : on;
      if (!SetWindowTextW(h, (edited ? L"* " + title : title).c_str())) return 0;
      ex.edited = edited;
      return 1;
    }
    case 5: {
      if (ex.saved_style) return 0;
      ex.placing = true;
      const BOOL ok = SetWindowPos(h, nullptr, std::lround(v[0]), std::lround(v[1]),
                                   std::lround(v[2]), std::lround(v[3]), flags);
      ex.placing = false;
      if (nb_sync_metrics(win, true) && !win->in_live_sizing)
        nb_win_d3d11_window_on_resize(win, win->width_px, win->height_px);
      return ok;
    }
    case 6: std::copy_n(v, 5, ex.limits); return 1;
    case 7: {
      constexpr LONG_PTR bits = WS_THICKFRAME | WS_MAXIMIZEBOX;
      if (win->pass_through) ex.overlay_style = on ? ex.overlay_style | bits : ex.overlay_style & ~bits;
      else if (ex.saved_style) ex.saved_style = on ? ex.saved_style | bits : ex.saved_style & ~bits;
      else {
        SetWindowLongPtrW(h, GWL_STYLE, on ? style | bits : style & ~bits);
        return SetWindowPos(h, nullptr, 0, 0, 0, 0, flags | SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
      }
      return 1;
    }
    case 8: {
      if (on == (ex.saved_style != 0)) return 1;
      if (win->pass_through) return 0;
      if (on) {
        MONITORINFO m{};
        m.cbSize = sizeof(m);
        ex.placement.length = sizeof(ex.placement);
        if (!GetWindowPlacement(h, &ex.placement) ||
            !GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &m)) return 0;
        ex.saved_style = style;
        SetWindowLongPtrW(h, GWL_STYLE, style & ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW));
        const RECT r = m.rcMonitor;
        return SetWindowPos(h, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                            flags | SWP_FRAMECHANGED);
      }
      SetWindowLongPtrW(h, GWL_STYLE, ex.saved_style);
      ex.saved_style = 0;
      SetWindowPlacement(h, &ex.placement);
      return SetWindowPos(h, nullptr, 0, 0, 0, 0, flags | SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
    }
    case 9: if (!!IsIconic(h) != on) ShowWindow(h, on ? SW_MINIMIZE : SW_RESTORE); return 1;
    case 10: if (!!IsZoomed(h) != on) ShowWindow(h, on ? SW_MAXIMIZE : SW_RESTORE); return 1;
    case 11: return SetWindowPos(h, on ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    case 13: {
      if (win->views || ex.saved_style || win->material.surface || !win->app->composition) return 0;
      if (win->pass_through == on) return 1;
      RECT bounds{};
      POINT origin{};
      if (!GetClientRect(h, &bounds) || !ClientToScreen(h, &origin)) return 0;
      OffsetRect(&bounds, origin.x, origin.y);
      const auto bits = GetWindowLongPtrW(h, GWL_EXSTYLE);
      const auto next = on ? bits | WS_EX_LAYERED : bits & ~LONG_PTR(WS_EX_LAYERED);
      if (!on && !AdjustWindowRectExForDpi(&bounds, static_cast<DWORD>(ex.overlay_style), FALSE,
                                           static_cast<DWORD>(next), GetDpiForWindow(h))) return 0;
      nb_win_d3d11_window_detach(win);
      SetLastError(0);
      if (!SetWindowLongPtrW(h, GWL_EXSTYLE, next) && GetLastError()) return 0;
      if (on) ex.overlay_style = style;
      auto frame = on ? LONG_PTR(WS_POPUP) : ex.overlay_style;
      frame = (frame & ~LONG_PTR(WS_VISIBLE)) | (style & WS_VISIBLE);
      if (!SetWindowLongPtrW(h, GWL_STYLE, frame) && GetLastError()) {
        SetWindowLongPtrW(h, GWL_EXSTYLE, bits);
        return 0;
      }
      win->pass_through = on;
      if (!SetWindowPos(h, nullptr, bounds.left, bounds.top, bounds.right - bounds.left, bounds.bottom - bounds.top,
                        flags | SWP_FRAMECHANGED)) {
        win->pass_through = !on;
        SetWindowLongPtrW(h, GWL_STYLE, style);
        SetWindowLongPtrW(h, GWL_EXSTYLE, bits);
        return 0;
      }
      nb_sync_metrics(win, false);
      nb_emit_viewport(win);
      return 1;
    }
    case 15: {
      bool visible = IsWindowVisible(h) != FALSE;
      LONG_PTR bits = GetWindowLongPtrW(h, GWL_EXSTYLE) & ~(WS_EX_APPWINDOW | WS_EX_TOOLWINDOW);
      if (visible) ShowWindow(h, SW_HIDE);
      SetLastError(0);
      bool ok = SetWindowLongPtrW(h, GWL_EXSTYLE, bits | (on ? WS_EX_APPWINDOW : WS_EX_TOOLWINDOW)) || !GetLastError();
      if (visible) ShowWindow(h, SW_SHOWNA);
      return ok;
    }
    case 16: {
      if (!nb_win_supports_capture_exclusion()) return 0;
      return SetWindowDisplayAffinity(
                 h, on ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE) != FALSE;
    }
    case 17: {
      if (ex.saved_style || IsZoomed(h) || IsIconic(h)) return 0;
      if (!(v[0] >= 1 && v[1] >= 1 && v[0] <= 1000000 && v[1] <= 1000000)) return 0;
      const double scale = nb_scale_for_hwnd(h);
      RECT wr{}, cr{};
      if (!GetWindowRect(h, &wr) || !GetClientRect(h, &cr)) return 0;
      const LONG dx = (wr.right - wr.left) - (cr.right - cr.left);
      const LONG dy = (wr.bottom - wr.top) - (cr.bottom - cr.top);
      LONG ow = std::lround(v[0] * scale) + dx;
      LONG oh = std::lround(v[1] * scale) + dy;
      LONG ox = wr.left, oy = wr.top;
      MONITORINFO m{};
      m.cbSize = sizeof(m);
      if (GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &m)) {
        const RECT &work = m.rcWork;
        const LONG max_w = work.right - work.left;
        const LONG max_h = work.bottom - work.top;
        if (ow > max_w) ow = max_w;
        if (oh > max_h) oh = max_h;
        if (ox + ow > work.right) ox = work.right - ow;
        if (ox < work.left) ox = work.left;
        if (oy + oh > work.bottom) oy = work.bottom - oh;
        if (oy < work.top) oy = work.top;
      }
      ex.placing = true;
      const BOOL ok = SetWindowPos(h, nullptr, ox, oy, ow, oh, flags);
      ex.placing = false;
      if (nb_sync_metrics(win, true) && !win->in_live_sizing)
        nb_win_d3d11_window_on_resize(win, win->width_px, win->height_px);
      return ok;
    }
    case 14: {
      const int code = static_cast<int>(v[0]);
      if (code == 1) return nb_win_ledger_request_quit(win->app) != 0;
      if (code == 28) { ShowWindow(h, SW_MINIMIZE); return 1; }
      if (code == 29) { ShowWindow(h, IsZoomed(h) ? SW_RESTORE : SW_MAXIMIZE); return 1; }
      if (code < 22 || code > 27) return 0;
      const uint32_t vk = "ZZXCVA"[code - 22];
      const uint32_t mods = NB_MOD_CTRL | (code == 23 ? NB_MOD_SHIFT : 0);
      for (int phase : {0, 1})
        if (!nb_win_window_inject_key(win->app, id, vk, 0, mods, phase, nullptr, 0)) return 0;
      return 1;
    }
    default: return 0;
  }
}
