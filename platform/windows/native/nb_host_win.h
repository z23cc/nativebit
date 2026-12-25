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

// Read-only benchmark counters (`docs/phase5-spec.md` §7); never snapshots Inspector state.
// out5: mono atlas pages, color atlas pages, atlas evictions, surface slots awaiting GPU
// completion, and window plus offscreen submits accepted since the AppContext was created.
int32_t nb_host_app_resource_counts(int64_t app_handle, uint32_t *out5);

// Standard system caption, with width and height specifying the client area.
int64_t nb_win_window_create_standard(
    int64_t app_handle, const uint8_t *title_utf8, int32_t title_len, int32_t width_pt,
    int32_t height_pt);

// Fused titlebar drag regions & insets (WM_NCCALCSIZE / WM_NCHITTEST)
void nb_win_set_controls(int64_t window_handle, uint32_t gen, const float *xywh_kind, int32_t count);
void nb_win_set_resize_regions(int64_t window_handle, uint32_t gen, const float *xywh_edge, int32_t count);
int32_t nb_win_window_action(int64_t window_handle, int32_t action);

// Windows shutdown screen
void nb_host_app_set_shutdown_reason(int64_t app_handle, const uint16_t *reason, int32_t length);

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
