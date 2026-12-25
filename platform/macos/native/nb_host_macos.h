#ifndef NATIVEBIT_HOST_MACOS_H
#define NATIVEBIT_HOST_MACOS_H

// macOS-specific host extensions (`docs/phase4-spec.md` §2.2).
// Keeps AppKit window/menu/dialog shell APIs out of `platform/common/nb_host_core.h`; Metal/surface/
// telemetry APIs shared with iOS live in `platform/apple/native/nb_host_apple.h`.

#include "../../apple/native/nb_host_apple.h"

#ifdef __cplusplus
extern "C" {
#endif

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
void nb_host_window_set_resize_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *xywh_edge,
    int32_t count);
// out_insets: height, safe left, safe right (three floats).
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets);
int32_t nb_macos_window_action(int64_t window_handle, int32_t action);
void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled);

// Before show, install 1..32 [label, SF Symbol, optional placement] entries as UTF-8 JSON.
// Placement: 0 ordinary, 1 navigation, 2 start a new command group.
// Actions use the zero-based item index in u32_arg0 and one enabled bit per item.
int32_t nb_host_window_install_toolbar(int64_t window_handle, const uint8_t *json,
                                       int32_t len, uint32_t enabled_mask, int32_t dark);
void nb_host_window_toolbar_enable(int64_t window_handle, uint32_t enabled_mask);

// Optional main-thread frame tick invoked strictly while AppKit's modal live-resize
// tracking loop is active inside nb_host_poll_events (guaranteed non-reentrant).
typedef void (*NbLiveResizeCallback)(int64_t app_handle);
void nb_host_set_live_resize_callback(int64_t app_handle, NbLiveResizeCallback cb);
void nb_host_clear_live_resize_callback(int64_t app_handle);

// Non-modal one-shot quit-token handshake & ProMotion CADisplayLink introspection
int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_app_accept_quit(int64_t app_handle, uint64_t quit_token);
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
// Opt-in file URL drops, delivered as NB_HOST_CMD_FILES_DROPPED for this window only.
int32_t nb_host_window_set_file_drop(int64_t window_handle, int32_t enabled);
typedef int32_t (*NbFileHover)(int64_t, float, float, int64_t, int32_t);
void nb_host_file_hover(int64_t window, NbFileHover cb);
void nb_host_hover_bytes(int64_t ptr, uint8_t *out, int32_t count);

// Window present-timing instrumentation (Opt-3)
int32_t nb_host_window_present_timestamps(
    int64_t window_handle,
    uint64_t *out_ns,
    int32_t cap,
    uint64_t *out_meta3);
void nb_host_window_present_reset(int64_t window_handle);
int32_t nb_host_window_display_hz(int64_t window_handle);

// Phase 5.3 read-only soak counters and opt-in bench drivers (see nb_window_macos.m)
int32_t nb_host_bench_domain_counts(int64_t domain_or_app_handle, int32_t *out6);
void nb_host_bench_process_counts(int64_t app_handle, int32_t *out7);
int32_t nb_host_bench_enqueue_scroll(int64_t window_handle, float dy_pt);
int32_t nb_host_bench_request_close(int64_t window_handle);

// Headless-safe test-only helpers (private named NSPasteboard + synthetic IME/event drivers)
int32_t nb_host_test_enqueue_sample_events(int64_t app_handle, uint32_t window_id);
int32_t nb_host_test_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_test_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);
int32_t nb_host_test_clipboard_set_rich(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len);
int32_t nb_host_test_clipboard_get_rich(uint8_t *out_bytes, int32_t cap, int32_t max_html);
int32_t nb_host_test_ime_matches(int64_t window_handle, uint32_t session_id,
                                 const uint16_t *text, int32_t len, int32_t caret);
int32_t nb_host_test_simulate_ime_session(int64_t window_handle);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_MACOS_H
