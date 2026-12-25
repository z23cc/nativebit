#ifndef NATIVEBIT_HOST_CORE_H
#define NATIVEBIT_HOST_CORE_H

// C functions that more than one native host has with one signature (`docs/phase4-spec.md` §2.2).
// The last section is for desktop shells only; iOS has none of it.
// Borrowed packet/string buffers passed from MoonBit are valid strictly for the duration of the call.

#include "nb_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

// Startup protocol version handshake (`docs/phase4-spec.md` §2.2).
// Writes out6 = [NB_FRAME_VERSION, NB_SIDECAR_VERSION, NB_EVENT_RING_VERSION,
//                NB_DISPATCH_LEDGER_VERSION, NB_AX_VERSION, NB_WIRE_ABI_VERSION].
// Returns 1 on success, 0 on NULL argument.
int32_t nb_host_protocol_versions(uint32_t *out6);

// Opaque AppContext lifecycle, render caps (Group 1), shell caps (Group 2), & primary modifier.
int64_t nb_host_app_create(void);
void nb_host_app_destroy(int64_t app_handle);
uint32_t nb_host_app_caps(int64_t app_handle);
int32_t nb_promise(int64_t key, int32_t op, int32_t index, int64_t limit, uint8_t *buf, int64_t *size);
int64_t nb_offer(int64_t key,int32_t op,uint32_t wid,const uint16_t *name,int32_t n,
                 const uint16_t *type,int32_t t,int64_t size);
uint32_t nb_host_shell_caps(int64_t app_handle);
uint32_t nb_host_primary_mod(int64_t app_handle);

uint32_t nb_host_app_font_epoch(int64_t app_handle);
uint32_t nb_host_app_bump_font_epoch(int64_t app_handle);
uint32_t nb_host_app_icon_epoch(int64_t domain_or_app_handle);
uint32_t nb_host_app_bump_icon_epoch(int64_t domain_or_app_handle);
int32_t nb_host_app_configure_atlas(int64_t app_handle, int32_t atlas_dim, int32_t max_pages);
uint32_t nb_host_app_atlas_evictions(int64_t app_handle);
int32_t nb_host_app_shape_count(int64_t domain_or_app_handle);
int32_t nb_host_app_icon_count(int64_t domain_or_app_handle);

// Scale-independent logical `pt` whole-paragraph shaper (zero UVs exported)
uint32_t nb_host_shape_paragraph(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    uint32_t *out_meta,
    float *out_size);

// With bit 6 set, one extra float word follows the header and each run: paragraph spacing
// and resolved run spacing respectively, in points after the run size scale.
// Styled paragraph: same outputs as nb_host_shape_paragraph. `words` is `StyledText::packed`:
// [face | nowrap << 4 | ellipsis << 5, max_lines], then (start, end-exclusive,
// face | colored << 4 | inline box << 5, size scale as float bits, RGBA8 color) per run. A face is
// weight (0-3) | italic << 2 | mono << 3. An inline box is one letter that is not drawn and is as
// wide as its spacing word. A `…` right after it has the font, spacing and color of the paragraph.
// Uncolored text draws with the DrawShape tint. `reuse_shape` is 0 or a live shape that differs in
// its colors only; its lines are shared under a new id and the caller still releases it.
uint32_t nb_host_shape_styled(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    const uint32_t *words,
    int32_t word_count,
    uint32_t reuse_shape,
    uint32_t *out_meta,
    float *out_size);

// Visual stretches of [start, end) on one line as (left, right) pt pairs in `out_spans`, left to
// right. Returns their number, which can exceed `capacity` (pairs), or -1 for a stale shape.
int32_t nb_host_shape_line_spans(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    int32_t start,
    int32_t end,
    float *out_spans,
    int32_t capacity);

// What a line leaves out: nothing, text that is on no line, or such text with a `…` in its place.
enum {
  NB_LINE_WHOLE = 0,
  NB_LINE_HIDDEN = 1,
  NB_LINE_DOTTED = 2,
};
// Can `c` hang at the end of a line that wraps? A blank that does is not in the width of the line,
// and lies before 0 in right-to-left text. Text that does not wrap has all its blanks in its width.
static inline int nb_blank_hangs(uint16_t c) {
  return c == 0x20U || (c >= 0x09U && c <= 0x0DU) || c == 0x1680U ||
         (c >= 0x2000U && c <= 0x200BU && c != 0x2007U) || c == 0x2028U || c == 0x2029U ||
         c == 0x205FU || c == 0x3000U;
}
// Three ints a line in `out_ints`: UTF-16 start, length and one of the values above. Nine floats
// in `out_floats`: width, ascent, descent, leading, baseline y, and the ink box as left, top,
// right and bottom. `capacity` counts lines. Returns the lines written, or -1 for a stale shape.
int32_t nb_host_shape_read_lines(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t *out_ints,
    float *out_floats,
    int32_t capacity);
void nb_host_release_shape(int64_t app_handle, uint32_t shape_id);
void nb_host_release_shape_epoch(
    int64_t domain_or_app_handle,
    uint32_t shape_id,
    uint32_t expected_font_epoch);
int32_t nb_host_shape_caret_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    int32_t abs_utf16,
    float *out_x_pt);
int32_t nb_host_shape_utf16_for_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    float x_pt,
    int32_t *out_utf16);
int32_t nb_host_shape_glyph_utf16_for_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    float x_pt,
    int32_t *out_utf16);

// Platform-independent R8 icon atlas registration & atomic epoch-checked release
uint32_t nb_host_register_r8_icon(
    int64_t domain_or_app_handle,
    int32_t width_px,
    int32_t height_px,
    const uint8_t *alpha_bytes,
    int32_t alpha_len,
    uint32_t *out_epoch);
void nb_host_release_icon(
    int64_t domain_or_app_handle,
    uint32_t icon_id,
    uint32_t expected_epoch);

// Offscreen sRGB render target for headless CI pixel verification & `--snap`
int64_t nb_host_offscreen_create(int64_t app_handle, int32_t width_px, int32_t height_px);
void nb_host_offscreen_destroy(int64_t target_handle);
int32_t nb_host_offscreen_submit(
    int64_t target_handle,
    const uint8_t *packet_bytes,
    int32_t packet_len);
int32_t nb_host_offscreen_submit_ext(
    int64_t target_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);
uint32_t nb_host_offscreen_read_pixel(int64_t target_handle, int32_t x_px, int32_t y_px);
int32_t nb_host_offscreen_read_rgba(int64_t target_handle, uint8_t *out_rgba, int32_t out_cap);
int32_t nb_host_offscreen_save_png(
    int64_t target_handle,
    const uint8_t *path_utf8,
    int32_t path_len);

// Host clocks, desktop preferences and stdout flush
uint64_t nb_host_now_ns(void);
int32_t nb_host_prefers_reduced_motion(void);
int32_t nb_host_prefers_reduced_transparency(void);
uint64_t nb_host_double_click_interval_ns(void);
void nb_host_flush_stdout(void);

// Core window lifecycle, metrics, & frame submission
int64_t nb_host_window_create(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);
int64_t nb_host_window_create_ex(
    int64_t app_handle,
    uint32_t role,
    uint32_t domain_policy,
    uint32_t owner_window_id,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);
void nb_host_window_destroy(int64_t window_handle);
void nb_host_window_show(int64_t window_handle);
// signal_desktop/settings.mbt: 0 display by index, 1 state by window id, 2+ apply setting.
int32_t nb_host_window_op(int64_t app, uint32_t id, int32_t op, double *values14,
                          const uint16_t *text, int32_t length);
uint32_t nb_host_window_id(int64_t window_handle);
/* Resolve (0), start compositor tracking (1), poll (2), cancel (3).
 * Returns 0 for motion, 1 for drop, 2 for handoff, -1 for cancel/unavailable. */
int32_t nb_host_peer_point(int64_t window, int32_t mode, float x, float y, uint32_t *id, float *xy);
int64_t nb_host_window_resource_domain(int64_t window_handle);
int32_t nb_host_window_is_key(int64_t window_handle);
uint32_t nb_host_window_metrics_gen(int64_t window_handle);
int32_t nb_host_window_get_metrics(
    int64_t window_handle,
    int32_t *out_px_wh,
    float *out_scale);
int32_t nb_host_window_submit(
    int64_t window_handle,
    const uint8_t *packet_bytes,
    int32_t packet_len);
int32_t nb_host_window_submit_ext(
    int64_t window_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);
// cursor_kind is CursorKind::code (packages/nativebit/host): 0 arrow, 1 I-beam, 2 pointing hand,
// 3 crosshair, 4 open hand, 5 closed hand, 6 resize left-right, 7 resize up-down, 8 resize top
// left to bottom right, 9 resize top right to bottom left, 10 column divider, 11 row divider,
// 12 not allowed, 13 drag copies, 14 drag links, 15 context menu. Any other number is the arrow.
void nb_host_window_set_cursor(int64_t window_handle, int32_t cursor_kind);
void nb_host_window_set_frame_demand(int64_t window_handle, int32_t active);

// Sequenced 64-bit dispatch ledger & explicit focus-barrier acknowledgment
int32_t nb_host_poll_events(
    int64_t app_handle,
    int32_t wait_ms,
    uint8_t *out_buf,
    int32_t out_cap);
int32_t nb_host_peek_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries);
void nb_host_consume_dispatch_entry(
    int64_t app_handle,
    uint32_t channel,
    uint64_t payload_handle);
int32_t nb_host_poll_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries);
int32_t nb_host_take_event_group(
    int64_t app_handle,
    uint64_t group_handle,
    uint8_t *out_buf,
    int32_t out_cap,
    int32_t *out_required_bytes);
int32_t nb_host_take_host_command(
    int64_t app_handle,
    uint64_t cmd_handle,
    uint32_t *out_meta4,
    uint64_t *out_u64,
    float *out_xy2,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes);
void nb_host_ack_barrier(int64_t app_handle, uint64_t acked_serial);
void nb_host_retire_barrier(int64_t app_handle, uint64_t exact_serial);

// Dual-channel IME synchronization & spill retrieval
uint64_t nb_host_window_ime_edit_seq(int64_t window_handle);
void nb_host_window_sync_ime_model(
    int64_t window_handle,
    int32_t ime_active,
    uint32_t ime_session_id,
    uint64_t confirmed_edit_seq,
    const uint16_t *text_utf16,
    int32_t text_u16_len,
    int32_t sel_start_u16,
    int32_t sel_len_u16,
    int32_t marked_start_u16,
    int32_t marked_len_u16);
void nb_host_window_sync_ime_geometry(
    int64_t window_handle,
    uint32_t ime_session_id,
    int32_t caret_utf16,
    float caret_x_pt,
    float caret_y_pt,
    float caret_w_pt,
    float caret_h_pt,
    int32_t invalidate_coords);
void nb_host_window_discard_ime(int64_t window_handle, uint32_t ime_session_id);
int32_t nb_host_ime_spill_info(
    int64_t app_handle,
    uint64_t spill_id,
    int32_t *out_meta7);
int32_t nb_host_ime_spill_take(
    int64_t app_handle,
    uint64_t spill_id,
    uint16_t *out_utf16,
    int32_t utf16_cap,
    uint32_t *out_clauses3,
    int32_t clause_cap);

// One optional clipboard per app. Watch 0 stops, 1 starts, 2 consumes a change.
// Read returns the byte count, -1 absent, -2 failed, -3 pending or -4 too large.
int64_t nb_clip_open(int64_t app);
void nb_clip_close(int64_t h);
int nb_clip_watch(int64_t h, int mode);
int nb_clip_read(int64_t h, const uint8_t *name, int len, uint8_t *out, int cap);
int nb_clip_offer(int64_t h, const uint8_t *name, int len, const uint8_t *bytes, int n,
                  const uint16_t *text, int units, const uint8_t *html, int size, int ttl);
int nb_clip_cf_html(void);

// Synchronous UTF-16 clipboard (active when NB_SHELLCAP_SYNC_CLIPBOARD is set)
int32_t nb_host_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);
// Text and its HTML as one write and as one read. The HTML is the bytes of `public.html` on macOS
// and of `HTML Format` on Windows. A read gives both of one version of the clipboard: the count of
// UTF-16 units as u32 LE, the units, and the HTML, which is left out when it has more than
// `max_html` bytes or is only a part of what is there. Returns the count of all bytes and writes
// them only when `cap` has room for all. -1 when the clipboard cannot be read.
int32_t nb_host_clipboard_set_rich(
    const uint16_t *utf16, int32_t len, const uint8_t *html, int32_t html_len);
int32_t nb_host_clipboard_get_rich(uint8_t *out_bytes, int32_t cap, int32_t max_html);
// Positive PNG size, negative NUL-separated UTF-8 path size, or zero. Fill only when cap suffices.
int32_t nb_host_clipboard_get_data(uint8_t *out, int32_t cap, int32_t limit);
// 0 copies (1 written, 0 denied, -1 unsupported, -2 invalid). Paths are NUL-separated UTF-16.
// 1 starts a copy-only drag, 2 includes the URL format. Poll with -1: pending 0, copied 1, cancel -1.
int32_t nb_host_transfer(int64_t window, int32_t kind, const uint8_t *png, int32_t n,
                         const uint16_t *paths, int32_t units, const uint16_t *text, int32_t length);

// On-demand NBAX v1 accessibility bridge
int32_t nb_host_window_ax_is_active(int64_t window_handle);
int32_t nb_host_window_ax_check_inactivity(int64_t window_handle, uint64_t now_ns);
int32_t nb_host_window_ax_stage_value_chunk(
    int64_t window_handle,
    uint32_t rev,
    uint64_t packed_id,
    uint32_t offset_cu,
    const uint16_t *utf16_ptr,
    uint32_t len_cu,
    uint32_t total_cu);
int32_t nb_host_window_publish_ax_snapshot(
    int64_t window_handle,
    const uint8_t *bytes,
    int32_t byte_len);
int32_t nb_host_take_ax_action(
    int64_t app_handle,
    uint64_t action_handle,
    uint32_t *out_meta3,
    uint64_t *out_packed_id,
    uint8_t *out_utf8_buf,
    int32_t utf8_cap,
    int32_t *out_utf8_bytes);

// Programs of `@effect.Effect`, on the UI thread. `open` starts compiling a source and answers its
// id, 0 without a device; the pump is woken when it is done. `state` answers 0 while it compiles
// and 1 once it can draw. When it never will, it puts up to `cap` bytes of UTF-8 into `reason` and
// answers -1 less their count. `draw` fills an NB_SURFACE_STORAGE_PRIVATE surface with straight
// alpha and answers 0 when it did not: no buffer of the surface is free. A program may be closed
// at any time.
uint32_t nb_host_effect_open(int64_t app_handle, const uint8_t *source, int32_t len);
int32_t nb_host_effect_state(int64_t app_handle, uint32_t id, uint8_t *reason, int32_t cap);
int32_t nb_host_effect_draw(int64_t app_handle, uint32_t id, uint32_t surface_id,
                            uint32_t surface_gen, const float *block, int32_t floats);
void nb_host_effect_close(int64_t app_handle, uint32_t id);

// Controlled host offscreen surface 3-slot ring (`NBEX` kind=3)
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
// Replaces one rectangle with sRGB BGRA8 rows premultiplied as encoded (CoreGraphics, WIC),
// from byte `offset` on, and keeps the rest of the picture. The surface then holds straight
// alpha: draw it with p3 bit 8 set.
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

uint64_t nb_host_thread_cpu_ns(void);

// Desktop shells only. Menu support depends on the host capabilities.
void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count);
// out_insets: height, safe left, safe right (three floats).
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets);
void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled);
int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token);

// Menu bar and context popup of macOS. Windows has no NB_SHELLCAP_NATIVE_MENUBAR and returns 0,
// Linux leaves them out. There the app draws its own menu.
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
// File dialogs that do not block, completed by NB_HOST_CMD_DIALOG_COMPLETED.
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

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_CORE_H
