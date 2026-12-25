#ifndef NATIVEBIT_HOST_WIN_H
#define NATIVEBIT_HOST_WIN_H

// Windows x64 host extensions (`docs/phase4-spec.md` §3.1).
// Layers D3D11/WARP, 3-slot SurfaceQuad, fused titlebar, async dialogs, and headless
// PR CI test hooks cleanly on top of `platform/common/nb_host_core.h`.

#include "../../common/nb_host_core.h"
#include "../../common/nb_image.h"
#include "../../common/nb_outline.h"

#ifdef __cplusplus
extern "C" {
#endif

// Explicit WARP AppContext factory for headless PR CI (standard nb_host_app_create()
// tries hardware D3D11 first and falls back to WARP when no hardware adapter exists).
int64_t nb_host_app_create_warp(void);
int32_t nb_host_app_d3d11_available(int64_t app_handle);
int32_t nb_host_app_is_warp(int64_t app_handle);
uint32_t nb_host_app_device_gen(int64_t app_handle);
int32_t nb_host_app_simulate_device_lost(int64_t app_handle);
int32_t nb_host_app_recover_device(int64_t app_handle);
// Command acknowledgements require a successful system write, even on a headless station.
int32_t nb_host_clipboard_write_system_utf16(const uint16_t *utf16, int32_t len);

// Controlled host offscreen surface 3-slot D3D11 ring (`NBEX` kind=3, D3D11_QUERY_EVENT)
int32_t nb_host_surface_create(
    int64_t app_handle,
    int32_t width_px,
    int32_t height_px,
    uint32_t storage_mode,
    uint32_t *out_ref2);
void nb_host_surface_destroy(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen);
int32_t nb_host_surface_is_alive(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen);
int32_t nb_host_surface_size_px(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t *out_wh2);
uint64_t nb_host_surface_revision(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen);
int32_t nb_host_surface_resize(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t new_width_px,
    int32_t new_height_px);
int32_t nb_host_surface_upload_bgra8(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    const uint8_t *bgra_bytes,
    int32_t byte_len,
    int32_t src_w_px,
    int32_t src_h_px,
    int32_t src_bytes_per_row);
// Premultiplied, sRGB-encoded BGRA8 rows into `x, y, w, h` of a shared surface, the first at byte
// `offset`; the rest keeps its pixels. The surface then holds straight alpha: draw it with p3 bit 8.
int32_t nb_host_surface_upload_pixels(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    const uint8_t *bytes,
    int32_t byte_len,
    int32_t offset,
    int32_t stride,
    int32_t x,
    int32_t y,
    int32_t w,
    int32_t h);
int32_t nb_host_surface_gpu_fill_rgba(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    uint32_t rgba8);
int32_t nb_host_surface_debug_state(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t *out_stats6);

// Read-only benchmark counters (`docs/phase5-spec.md` §7); never snapshots Inspector state.
// out5: mono atlas pages, color atlas pages, atlas evictions, surface slots awaiting GPU
// completion, and window plus offscreen submits accepted since the AppContext was created.
int32_t nb_host_app_resource_counts(int64_t app_handle, uint32_t *out5);

// Standard system caption, with width and height specifying the client area.
int64_t nb_win_window_create_standard(
    int64_t app_handle, const uint8_t *title_utf8, int32_t title_len, int32_t width_pt,
    int32_t height_pt);

// Fused titlebar drag regions & insets (WM_NCCALCSIZE / WM_NCHITTEST)
void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count);
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets);
void nb_win_set_controls(int64_t window_handle, uint32_t gen, const float *xywh_kind, int32_t count);
void nb_win_set_resize_regions(int64_t window_handle, uint32_t gen, const float *xywh_edge, int32_t count);
int32_t nb_win_window_action(int64_t window_handle, int32_t action);
void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled);

// Native menu hooks: return 0 on Windows W1 (`NB_SHELLCAP_NATIVE_MENUBAR == 0`) so
// `element`/`base` deterministically falls back to self-drawn Overlay menus.
int32_t nb_host_menu_set(int64_t window_handle, const uint8_t *menu_bytes, int32_t menu_len);
int32_t nb_host_menu_popup(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len,
    float x_pt,
    float y_pt,
    uint32_t trigger_seq_id);

// Non-blocking system file dialogs (`NBDG` v1, completed via NB_HOST_CMD_DIALOG_COMPLETED)
uint64_t nb_host_dialog_begin(
    int64_t app_handle,
    int64_t window_handle,
    uint32_t kind,
    const uint8_t *spec_bytes,
    int32_t spec_len);
int32_t nb_host_dialog_cancel(int64_t app_handle, uint64_t req_id);
int32_t nb_host_dialog_read(
    int64_t app_handle,
    uint64_t req_id,
    uint32_t *out_status,
    uint32_t *out_count,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes);
void nb_host_dialog_release(int64_t app_handle, uint64_t req_id);
// Opt-in file drops (DragAcceptFiles), delivered as NB_HOST_CMD_FILES_DROPPED for this window only.
int32_t nb_host_window_set_file_drop(int64_t window_handle, int32_t enabled);
typedef int32_t (*NbFileHover)(int64_t, float, float, int64_t, int32_t);
void nb_host_file_hover(int64_t window, NbFileHover cb);
void nb_host_hover_bytes(int64_t ptr, uint8_t *out, int32_t count);

// Thread CPU time (Windows GetThreadTimes) & quit handshake
uint64_t nb_host_thread_cpu_ns(void);
void nb_host_app_set_shutdown_reason(int64_t app_handle, const uint16_t *reason, int32_t length);
int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token);

// Headless PR CI test hooks (never exposed to end-user product UI):
// - Logical window creation without visible HWND (for dual-logical-window ledger/focus barrier tests)
// - Synthetic Win32 key/focus injection, TSF/UIA Accepted-geometry queries, surface starvation hook
int64_t nb_win_test_create_logical_window(
    int64_t app_handle,
    int32_t width_pt,
    int32_t height_pt,
    float scale_factor);
uint32_t nb_win_translate_vk(uint32_t vk, uint32_t extended_flag);
int32_t nb_win_test_enqueue_key(
    int64_t app_handle,
    uint32_t window_id,
    uint32_t vk,
    uint32_t extended_flag,
    uint32_t mods,
    int32_t phase,
    const uint16_t *text_utf16,
    int32_t text_len);
uint64_t nb_win_test_enqueue_focus_barrier(
    int64_t app_handle,
    uint32_t from_window_id,
    uint32_t to_window_id);
int32_t nb_win_test_query_tsf_caret_screen_rect(
    int64_t window_handle,
    int32_t *out_ltrb4,
    uint32_t *out_session_id,
    uint64_t *out_edit_seq);
int32_t nb_win_test_query_uia_node_screen_rect(
    int64_t window_handle,
    uint64_t packed_id,
    int32_t *out_ltrb4,
    uint32_t *out_rev);
void nb_win_test_set_force_surface_busy(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t busy_mask);
// Has the `n`th texture or view made for a blur from now on fail, or none for -1. Returns whether
// the last one asked for did.
int32_t nb_win_test_fail_blur(int64_t app_handle, int32_t n);
int32_t nb_win_test_window_set_origin_px(
    int64_t window_handle,
    int32_t origin_x_px,
    int32_t origin_y_px,
    float scale_factor);
int32_t nb_win_test_window_set_next_submit_retry(int64_t window_handle, int32_t force_retry);
// Pushes NUL-separated paths through the WM_DROPFILES conversion; 0 unless drops are enabled.
int32_t nb_win_test_push_files_dropped(
    int64_t window_handle,
    const uint16_t *nul_separated_utf16,
    int32_t len_u16,
    float x_pt,
    float y_pt);
int32_t nb_win_test_idle_pump_count(int64_t app_handle);
int32_t nb_win_test_tsf_compose(int64_t window_handle, const uint16_t *text, int32_t len);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_WIN_H
