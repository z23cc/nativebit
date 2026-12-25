#ifndef NATIVEBIT_WIN_INTERNAL_H
#define NATIVEBIT_WIN_INTERNAL_H

// Internal C++17 contract shared across the Windows host translation units:
//   Lane A (Rendering & Text): `nb_win_d3d11.cpp`, `nb_win_dwrite.cpp`, `nb_win_image.cpp`,
//                              `nb_win_outline.cpp`, `nb_win_effect.cpp`
//   Lane B (Win32 STA, Ledger, TSF, UIA): `nb_win_ledger.cpp`, `nb_win_window.cpp`,
//                                         `nb_win_tsf.cpp`, `nb_win_uia.cpp`
//
// Strict lock hierarchy (never acquire out of order; never hold any lock across Win32
// SendMessage, TSF ITextStoreACP sink notifications, UIA UiaRaise*Event, or MoonBit calls):
//   1. app->render_lock   (D3D11 device/PSOs/atlas/shape & icon tables)
//   2. app->windows_lock  (window map & lifecycle)
//   3. app->ledger_lock   (event ring, 24B dispatch ledger, focus barrier, spills, commands)
//   4. leaf locks         (per-surface lock, per-window TSF mirror lock, per-window AX store lock)

#include "nb_host_win.h"

#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>

#include <atomic>
#include <cmath>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

// Symbol ownership map (strictly disjoint across Lane A and Lane B; zero duplicate symbols):
//   - nb_win_d3d11.cpp  (Lane A): app_create/create_warp/destroy/caps/d3d11_available/is_warp/
//                                 device_gen/simulate_device_lost/recover_device/resource_counts;
//                                 offscreen_*; surface_*; nb_win_test_set_force_surface_busy;
//                                 nb_win_d3d11_*.
//   - nb_win_dwrite.cpp (Lane A): font_epoch/icon_epoch/configure_atlas/atlas_evictions/
//                                 shape_count/icon_count; shape_*; register_r8_icon/release_icon;
//                                 nb_win_dwrite_*.
//   - nb_win_image.cpp  (Lane A): image_*; nb_win_image_*.
//   - nb_win_effect.cpp (Lane A): effect_*; nb_win_effect_*.
//   - nb_win_ledger.cpp (Lane B): protocol_versions/shell_caps/primary_mod/now_ns/
//                                 double_click_interval_ns/thread_cpu_ns/flush_stdout/
//                                 confirm_quit/cancel_quit; poll_events/peek_dispatch/
//                                 consume_dispatch_entry/poll_dispatch/take_event_group/
//                                 take_host_command/ack_barrier/retire_barrier;
//                                 ime_spill_info/take; take_ax_action; nb_win_translate_vk;
//                                 nb_win_test_enqueue_key/focus_barrier/idle_pump_count;
//                                 nb_win_ledger_*.
//   - nb_win_window.cpp (Lane B): window_create/create_ex/destroy/show/id/resource_domain/is_key/
//                                 metrics_gen/get_metrics/submit/submit_ext/set_cursor/
//                                 set_frame_demand/set_drag_rects/get_titlebar_insets/
//                                 set_unified_titlebar; menu_set/menu_popup; dialog_*;
//                                 clipboard_*; nb_win_test_create_logical_window/
//                                 window_set_origin_px/window_set_next_submit_retry;
//                                 nb_win_window_*.
//   - nb_win_tsf.cpp    (Lane B): window_ime_edit_seq/sync_ime_model/sync_ime_geometry/discard_ime;
//                                 nb_win_test_query_tsf_caret_screen_rect; nb_win_tsf_*.
//   - nb_win_uia.cpp    (Lane B): window_ax_is_active/ax_check_inactivity/ax_stage_value_chunk/
//                                 publish_ax_snapshot; nb_win_test_query_uia_node_screen_rect;
//                                 nb_win_uia_*.

struct NbWinD3D11State;
struct NbWinDWriteState;
struct NbWinImageState;
struct NbWinEffectState;
struct NbWinSwapchainState;
struct NbWinLedgerState;
struct NbWinTsfState;
struct NbWinUiaState;
struct NbWinWindowContext;

struct NbWinSrwReadGuard {
  SRWLOCK *lock;
  explicit NbWinSrwReadGuard(SRWLOCK *l) : lock(l) { AcquireSRWLockShared(lock); }
  ~NbWinSrwReadGuard() { ReleaseSRWLockShared(lock); }
  NbWinSrwReadGuard(const NbWinSrwReadGuard &) = delete;
  NbWinSrwReadGuard &operator=(const NbWinSrwReadGuard &) = delete;
};

struct NbWinSrwWriteGuard {
  SRWLOCK *lock;
  explicit NbWinSrwWriteGuard(SRWLOCK *l) : lock(l) { AcquireSRWLockExclusive(lock); }
  ~NbWinSrwWriteGuard() { ReleaseSRWLockExclusive(lock); }
  NbWinSrwWriteGuard(const NbWinSrwWriteGuard &) = delete;
  NbWinSrwWriteGuard &operator=(const NbWinSrwWriteGuard &) = delete;
};

struct NbWinDragRect {
  float x;
  float y;
  float w;
  float h;
};

struct NbWinAppContext {
  SRWLOCK render_lock = SRWLOCK_INIT;
  SRWLOCK windows_lock = SRWLOCK_INIT;
  SRWLOCK ledger_lock = SRWLOCK_INIT;

  unsigned view_windows = 0; // UI thread
  bool force_warp = false;
  bool composition = false;
  std::atomic<uint32_t> device_gen{1};
  std::atomic<uint32_t> next_window_id{1};
  std::atomic<uint32_t> next_window_gen{1};
  std::atomic<uint32_t> next_pointer_seq_id{1};
  std::atomic<bool> service_ready{false};
  bool watch_settings = false, settings_dirty = false, clock_dirty = false; // UI thread
  std::atomic<int32_t> idle_pump_ticks{0};
  std::atomic<uint32_t> submits_accepted{0};
  DWORD ui_thread_id = 0;
  // UI-thread only. The ledger owns the single outstanding quit token.
  std::wstring shutdown_reason;
  HWND tray = nullptr;
  HWND machine = nullptr; // optional status window, UI thread only
  HWND shutdown_blocker = nullptr;
  int quit_reason = 0;
  bool quitting = false;

  void clear_shutdown_reason() {
    HWND owner = shutdown_blocker;
    shutdown_blocker = nullptr;
    if (owner) ShutdownBlockReasonDestroy(owner);
  }

  NbWinD3D11State *d3d = nullptr;
  NbWinDWriteState *dwrite = nullptr;
  NbWinImageState *images = nullptr; // UI thread only
  NbWinEffectState *effects = nullptr; // UI thread only
  NbWinLedgerState *ledger = nullptr;

  std::unordered_map<uint32_t, NbWinWindowContext *> windows;
};

// A popup preserves the scene coordinates of its anchor on a different DPI monitor.
struct NbPopupMap {
  float x, y, scale;
  int left, top, width, height;
  bool passive;
  bool contains(double px, double py) const {
    return px >= left && px < left + width && py >= top && py < top + height;
  }
  void point(double px, double py, float &sx, float &sy) const {
    sx = float(x + (px - left) / scale);
    sy = float(y + (py - top) / scale);
  }
};

// AX and TSF read immutable copies under their own snapshot locks.
template<class T, class Box>
inline void nb_scene_map(const T *state, const Box &b, double &ox, double &oy, double &scale) {
  ox = state->accepted_origin_x;
  oy = state->accepted_origin_y;
  scale = state->accepted_scale > 0 ? state->accepted_scale : 1.0;
  for (auto i = state->planes.rbegin(); i != state->planes.rend(); ++i) {
    const double dx = (b.x + b.w * .5 - i->x) * i->scale;
    const double dy = (b.y + b.h * .5 - i->y) * i->scale;
    if (!i->contains(i->left + dx, i->top + dy)) continue;
    scale = i->scale;
    ox = i->left - i->x * scale;
    oy = i->top - i->y * scale;
    break;
  }
}

template<class T, class Box>
inline void nb_scene_rect(const T *state, const Box &b, int32_t out[4]) {
  double ox, oy, scale;
  nb_scene_map(state, b, ox, oy, scale);
  out[0] = int32_t(std::floor(ox + b.x * scale + .5));
  out[1] = int32_t(std::floor(oy + b.y * scale + .5));
  out[2] = int32_t(std::floor(ox + (b.x + b.w) * scale + .5));
  out[3] = int32_t(std::floor(oy + (b.y + b.h) * scale + .5));
  if (out[2] < out[0]) out[2] = out[0];
  if (out[3] < out[1]) out[3] = out[1];
}

extern "C" {
void nb_popup_screen(int64_t, float, float, float *);
int32_t nb_popup_stage_plane(int64_t, int32_t, float, float, float, float, int32_t,
                             const uint8_t *, int32_t, const uint8_t *, int32_t);
void nb_popup_finish(int64_t, int32_t);
int32_t nb_popup_take_close(int64_t);
}

struct NbWinWindowContext {
  NbWinAppContext *app = nullptr;
  uint32_t window_id = 0;
  uint32_t window_gen = 0;
  uint32_t role = NB_WINDOW_ROLE_PEER;
  uint32_t domain_policy = NB_DOMAIN_MAIN_SHARED;
  bool is_logical_test = false;
  bool alive = true;

  HWND hwnd = nullptr;
  std::atomic<uint32_t> metrics_gen{1};
  int32_t width_px = 0;
  int32_t height_px = 0;
  float scale_factor = 1.0f;
  // Signed screen origin in physical pixels (supports negative multi-monitor coordinates).
  int32_t client_origin_x_px = 0;
  int32_t client_origin_y_px = 0;

  bool is_key = false;
  bool in_live_sizing = false;
  bool frame_demand = false;
  bool unified_titlebar = true;
  bool pass_through = false;
  struct {
    uint32_t surface = 0;
    float x = 0, y = 0, w = 0, h = 0, tint = 0;
    bool reduced = false;
    BOOL was_dark = FALSE;
  } material;
  bool force_next_submit_retry = false;
  float titlebar_height_pt = 36.0f;
  uint32_t drag_rects_metrics_gen = 0;
  std::vector<NbWinDragRect> drag_rects;
  uint32_t controls_gen = 0;
  struct CaptionControl { NbWinDragRect rect; int hit; };
  std::vector<CaptionControl> controls;
  uint32_t resize_gen = 0;
  std::vector<CaptionControl> resize_regions;

  struct NbWinViews *views = nullptr;
  NbWinWindowContext *popup_owner = nullptr;
  std::vector<NbWinWindowContext *> panels;
  std::vector<NbPopupMap> staged_planes, visible_planes;
  int32_t close_popups = 0;
  NbWinSwapchainState *swapchain = nullptr;
  NbWinTsfState *tsf = nullptr;
  NbWinUiaState *uia = nullptr;
};

// ---------------------------------------------------------------------------
// Cross-lane internal lifecycle & integration hooks
// ---------------------------------------------------------------------------

// Implemented in `nb_win_d3d11.cpp` (Lane A)
bool nb_win_d3d11_init(NbWinAppContext *app, bool force_warp);
void nb_win_d3d11_shutdown(NbWinAppContext *app);
bool nb_win_d3d11_window_attach(NbWinWindowContext *win);
void nb_win_d3d11_window_detach(NbWinWindowContext *win);
void nb_win_d3d11_window_on_resize(NbWinWindowContext *win, int32_t width_px, int32_t height_px);
bool nb_win_test_damage(int64_t handle, uint64_t *out5);
int32_t nb_win_d3d11_window_submit_ext(
    NbWinWindowContext *win,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);

// Implemented in `nb_win_dwrite.cpp` (Lane A)
bool nb_win_dwrite_init(NbWinAppContext *app);
void nb_win_dwrite_shutdown(NbWinAppContext *app);
void nb_win_dwrite_on_device_reset(NbWinAppContext *app);
// Caller holds render_lock. Writes mono pages, color pages and LRU evictions.
void nb_win_dwrite_atlas_counts(NbWinAppContext *app, uint32_t out3[3]);

// Implemented in `nb_win_image.cpp` (Lane A)
// Runs before the windows go: decodes still running no longer wake the app.
void nb_win_image_shutdown(NbWinAppContext *app);

// Implemented in `nb_win_effect.cpp` (Lane A)
// Runs before the windows go: programs still compiling no longer wake the app.
void nb_win_effect_shutdown(NbWinAppContext *app);

// Implemented in `nb_win_ledger.cpp` (Lane B)
void nb_win_ledger_init(NbWinAppContext *app);
void nb_win_ledger_shutdown(NbWinAppContext *app);
void nb_win_ledger_wake_ui(NbWinAppContext *app);
void nb_win_ledger_push_event_bytes(
    NbWinAppContext *app,
    uint32_t window_id,
    const uint8_t *record_bytes,
    size_t record_len,
    uint64_t barrier_serial);
void nb_win_ledger_push_host_cmd(
    NbWinAppContext *app,
    uint32_t cmd_kind,
    uint32_t window_id,
    uint32_t meta2,
    uint32_t meta3,
    uint64_t payload_u64,
    float x,
    float y,
    const uint8_t *str_utf8,
    size_t str_len);
// False when the action was not queued: the queue is full or the text too long.
bool nb_win_ledger_push_ax_action(
    NbWinAppContext *app,
    uint32_t window_id,
    uint32_t action_kind,
    uint32_t ax_rev,
    uint64_t packed_id,
    const uint8_t *str_utf8,
    size_t str_len);
uint64_t nb_win_ledger_store_ime_spill(
    NbWinAppContext *app,
    const uint16_t *utf16,
    int32_t utf16_len,
    const uint32_t *clauses3,
    int32_t clause_count);
uint64_t nb_win_ledger_begin_focus_barrier(NbWinAppContext *app, uint32_t target_window_id);
bool nb_win_ledger_has_pending_barrier(NbWinAppContext *app);

// Implemented in `nb_win_window.cpp` (Lane B)
void nb_win_window_cleanup_all_on_app_destroy(NbWinAppContext *app);
void nb_win_window_notify_surface_changed(NbWinAppContext *app);

// Implemented in `nb_win_tsf.cpp` (Lane B)
void nb_win_tsf_init_window(NbWinWindowContext *win);
void nb_win_tsf_shutdown_window(NbWinWindowContext *win);
void nb_win_tsf_on_focus_changed(NbWinWindowContext *win, bool focused);
void nb_win_tsf_on_frame_accepted(NbWinWindowContext *win);
void nb_win_set_typing_cursor_hidden(NbWinWindowContext *win, bool hidden);
bool nb_win_tsf_handle_imm_message(
    NbWinWindowContext *win,
    UINT msg,
    WPARAM wparam,
    LPARAM lparam,
    LRESULT *out_result);

// How many units two texts share at their start and, after those, at their end. A surrogate pair is
// never cut: many emoji have the same first unit, and half a pair is not text.
struct NbSharedEnds {
  int32_t head;
  int32_t tail;
};
inline NbSharedEnds nb_win_shared_ends(const std::vector<uint16_t> &from, const std::vector<uint16_t> &to) {
  const size_t least = from.size() < to.size() ? from.size() : to.size();
  size_t head = 0;
  while (head < least && from[head] == to[head]) head++;
  if (head == from.size() && head == to.size()) return {static_cast<int32_t>(head), 0};
  if (head > 0 && (from[head - 1] & 0xFC00U) == 0xD800U) head--;
  size_t tail = 0;
  while (tail < least - head && from[from.size() - 1 - tail] == to[to.size() - 1 - tail]) tail++;
  if (tail > 0 && (from[from.size() - tail] & 0xFC00U) == 0xDC00U) tail--;
  return {static_cast<int32_t>(head), static_cast<int32_t>(tail)};
}

// Implemented in `nb_win_uia.cpp` (Lane B)
void nb_win_uia_init_window(NbWinWindowContext *win);
void nb_win_uia_shutdown_window(NbWinWindowContext *win);
void nb_win_uia_on_frame_accepted(NbWinWindowContext *win);
bool nb_win_uia_handle_getobject(
    NbWinWindowContext *win,
    WPARAM wparam,
    LPARAM lparam,
    LRESULT *out_result, HWND target = nullptr);

// Helper: map window-local logical DIP rect (x, y, w, h) to signed physical screen pixels
// using the window's latest Accepted client origin and scale factor.
inline void nb_win_dip_rect_to_screen_px(
    const NbWinWindowContext *win,
    float x_pt,
    float y_pt,
    float w_pt,
    float h_pt,
    int32_t out_ltrb[4]) {
  const float s = (win && win->scale_factor > 0.0f) ? win->scale_factor : 1.0f;
  const int32_t ox = win ? win->client_origin_x_px : 0;
  const int32_t oy = win ? win->client_origin_y_px : 0;
  const int32_t l = ox + static_cast<int32_t>(x_pt * s + (x_pt >= 0.0f ? 0.5f : -0.5f));
  const int32_t t = oy + static_cast<int32_t>(y_pt * s + (y_pt >= 0.5f ? 0.5f : -0.5f));
  const int32_t r = ox + static_cast<int32_t>((x_pt + w_pt) * s + ((x_pt + w_pt) >= 0.0f ? 0.5f : -0.5f));
  const int32_t b = oy + static_cast<int32_t>((y_pt + h_pt) * s + ((y_pt + h_pt) >= 0.0f ? 0.5f : -0.5f));
  out_ltrb[0] = l;
  out_ltrb[1] = t;
  out_ltrb[2] = (r >= l) ? r : l;
  out_ltrb[3] = (b >= t) ? b : t;
}

#endif // NATIVEBIT_WIN_INTERNAL_H
