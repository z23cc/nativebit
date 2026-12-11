#ifndef NATIVEBIT_HOST_MACOS_H
#define NATIVEBIT_HOST_MACOS_H

// macOS-specific host extensions (`docs/phase4-spec.md` §2.2).
// Keeps Apple/AppKit/Metal/telemetry/test hooks out of `platform/common/nb_host_core.h`.

#include "../../common/nb_host_core.h"

#ifdef __cplusplus
extern "C" {
#endif

// ARC gate: MUST return 1 (enforced at compile time in every .m file)
int32_t nb_host_arc(void);

// Metal device queries
int32_t nb_host_app_metal_available(int64_t app_handle);
int32_t nb_host_app_gpu_is_uma(int64_t app_handle);

// Apple SF Symbols registration (NB_SHELLCAP_SF_SYMBOLS)
uint32_t nb_host_register_sf_symbol(
    int64_t domain_or_app_handle,
    const uint8_t *name_utf8,
    int32_t name_len,
    float point_size,
    int32_t weight,
    float *out_size_pt2,
    uint32_t *out_epoch);

// Non-activating Inspector NSPanel & macOS fused titlebar drag regions
int64_t nb_host_panel_create_isolated(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);
void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count);
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets);
void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled);

// Optional main-thread frame tick invoked strictly while AppKit's modal live-resize
// tracking loop is active inside nb_host_poll_events (guaranteed non-reentrant).
typedef void (*NbLiveResizeCallback)(int64_t app_handle);
void nb_host_set_live_resize_callback(int64_t app_handle, NbLiveResizeCallback cb);
void nb_host_clear_live_resize_callback(int64_t app_handle);

// Non-modal one-shot quit-token handshake & ProMotion CADisplayLink introspection
int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_window_max_fps(int64_t window_handle);
uint64_t nb_host_window_display_tick_serial(int64_t window_handle);
int32_t nb_host_app_active_display_links(int64_t app_handle);

// Native NSMenu (app menu bar + context popup) & non-blocking NSOpenPanel/NSSavePanel
int32_t nb_host_menu_set(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len);
int32_t nb_host_menu_popup(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len,
    float x_pt,
    float y_pt,
    uint32_t trigger_seq_id);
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

// Controlled host offscreen surface 3-slot Metal ring (`NBEX` kind=3)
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

// Gate-driven instrumentation (Opt-2 shaping & Opt-3 Metal GPU/present timing)
uint64_t nb_host_thread_cpu_ns(void);
int32_t nb_host_domain_shape_stats(int64_t domain_or_app_handle, uint64_t *out4);
uint64_t nb_host_domain_shape_wall_ns(int64_t domain_or_app_handle);
void nb_host_domain_shape_stats_reset(int64_t domain_or_app_handle);
int32_t nb_host_domain_gpu_stats(int64_t domain_or_app_handle, uint64_t *out7);
void nb_host_domain_gpu_stats_reset(int64_t domain_or_app_handle);
int32_t nb_host_offscreen_wait_timing(int64_t target_handle, uint64_t *out2);
int32_t nb_host_window_present_timestamps(
    int64_t window_handle,
    uint64_t *out_ns,
    int32_t cap,
    uint64_t *out_meta3);
void nb_host_window_present_reset(int64_t window_handle);
int32_t nb_host_window_display_hz(int64_t window_handle);

// Headless-safe test-only helpers (private named NSPasteboard + synthetic IME/event drivers)
int32_t nb_host_test_enqueue_sample_events(int64_t app_handle, uint32_t window_id);
int32_t nb_host_test_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_test_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);
int32_t nb_host_test_simulate_ime_session(int64_t window_handle);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_MACOS_H
