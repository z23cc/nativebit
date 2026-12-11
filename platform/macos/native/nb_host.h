#ifndef NATIVEBIT_HOST_H
#define NATIVEBIT_HOST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Magic: "NBFP" in little-endian wire bytes (0x5046424E)
#define NB_FRAME_MAGIC 0x5046424EU
#define NB_FRAME_VERSION 1U

// NBEX v1 sidecar magic ("NBEX" in little-endian wire bytes) & capability bits
#define NB_SIDECAR_MAGIC 0x5845424EU
#define NB_SIDECAR_VERSION 1U
#define NB_CAP_NONE 0U
#define NB_CAP_ROUNDED_CLIP (1U << 0)
#define NB_CAP_R8_ICON_ATLAS (1U << 1)
#define NB_CAP_OFFSCREEN_SURFACE (1U << 2)
#define NB_CAP_ALL (NB_CAP_ROUNDED_CLIP | NB_CAP_R8_ICON_ATLAS | NB_CAP_OFFSCREEN_SURFACE)
#define NB_EXT_ROUNDED_CLIP 1U
#define NB_EXT_ICON_QUAD 2U
#define NB_EXT_SURFACE_QUAD 3U
#define NB_MAX_ROUNDED_CLIP_DEPTH 8
#define NB_SURFACE_STORAGE_SHARED 0U
#define NB_SURFACE_STORAGE_PRIVATE 1U

// SubmitResult codes matching engine::SubmitResult
enum {
  NB_SUBMIT_ACCEPTED = 0,
  NB_SUBMIT_RETRY = 1,
  NB_SUBMIT_NEED_FULL = 2,
  NB_SUBMIT_NEED_RESHAPE = 3,
  NB_SUBMIT_UNSUPPORTED_FEATURE = 4,
  NB_SUBMIT_NEED_ICON_REFRESH = 5,
};

// NBFP v1 opcode tags
enum {
  NB_CMD_PUSH_CLIP = 0,
  NB_CMD_POP_CLIP = 1,
  NB_CMD_DRAW_QUAD_RANGE = 2,
  NB_CMD_DRAW_SHAPE = 3,
};

// Fixed 64-byte FrameHeader (Little-Endian, Version 1; 4-byte naturally aligned).
// Native consumers that require 64-byte address alignment must copy into aligned storage.
typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  uint32_t frame_id;
  uint32_t clear_rgba;
  uint32_t viewport_w_px;
  uint32_t viewport_h_px;
  float scale_factor;
  uint32_t cmd_count;
  uint32_t quad_count;
  uint32_t cmd_offset;
  uint32_t quad_offset;
  uint32_t total_bytes;
  uint32_t aux_offset;
  uint32_t aux_bytes;
  uint8_t reserved[8];
} NbFrameHeader;

// Fixed 32-byte ordered opcode wire record (Little-Endian, Version 1)
typedef struct {
  uint32_t tag;
  uint32_t w1;
  uint32_t w2;
  uint32_t w3;
  uint32_t w4;
  uint32_t w5;
  uint32_t w6;
  uint32_t w7;
} NbCmdWire;

// Fixed 64-byte NbQuad (body rect never mutated; dy@52, dx@56, reserved@60=0)
typedef struct {
  float x;
  float y;
  float w;
  float h;
  float r_tl;
  float r_tr;
  float r_br;
  float r_bl;
  uint32_t fill_rgba;
  uint32_t border_rgba;
  float border_width;
  float shadow_blur;
  uint32_t shadow_rgba;
  float shadow_offset_y;
  float shadow_offset_x;
  uint32_t reserved;
} NbQuad;

// Fixed 16-byte ring-buffer event record header (Little-Endian)
typedef struct {
  uint16_t kind;
  uint16_t byte_len;
  uint32_t window_id;
  uint64_t now_ns;
} NbEventHeader;

// Fixed 32-byte NBEX v1 SidecarHeader (Little-Endian)
typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t flags;
  uint32_t frame_id;
  uint32_t required_caps;
  uint32_t icon_epoch;
  uint32_t entry_count;
  uint32_t total_bytes;
  uint32_t reserved;
} NbSidecarHeader;

// Fixed 48-byte NBEX v1 SidecarEntry (Little-Endian)
typedef struct {
  uint32_t cmd_ordinal;
  uint32_t kind;
  uint32_t p[10];
} NbSidecarEntry;

// Compile-time ABI size assertions
_Static_assert(sizeof(NbFrameHeader) == 64, "NbFrameHeader must be 64 bytes");
_Static_assert(sizeof(NbCmdWire) == 32, "NbCmdWire must be 32 bytes");
_Static_assert(sizeof(NbQuad) == 64, "NbQuad must be 64 bytes");
_Static_assert(sizeof(NbEventHeader) == 16, "NbEventHeader must be 16 bytes");
_Static_assert(sizeof(NbSidecarHeader) == 32, "NbSidecarHeader must be 32 bytes");
_Static_assert(sizeof(NbSidecarEntry) == 48, "NbSidecarEntry must be 48 bytes");

// ARC gate: MUST return 1 (enforced at compile time in every .m file)
int32_t nb_host_arc(void);

// Opaque AppContext handle (replaces Phase 0 global singleton g_engine)
int64_t nb_host_app_create(void);
void nb_host_app_destroy(int64_t app_handle);
int32_t nb_host_app_metal_available(int64_t app_handle);
int32_t nb_host_app_gpu_is_uma(int64_t app_handle);
uint32_t nb_host_app_font_epoch(int64_t app_handle);
uint32_t nb_host_app_bump_font_epoch(int64_t app_handle);
// Configure per-AppContext atlas dimensions & page cap before first glyph upload (defaults: 1024, 8).
// Returns 1 on success, 0 if invalid or atlas pages already exist.
int32_t nb_host_app_configure_atlas(int64_t app_handle, int32_t atlas_dim, int32_t max_pages);
uint32_t nb_host_app_atlas_evictions(int64_t app_handle);

// CoreText scale-independent logical `pt` whole-paragraph shaper (zero UVs exported)
// out_meta: [shape_id, font_epoch, line_count, reserved] (4 x uint32)
// out_size: [width_pt, height_pt] (2 x float)
// Returns shape_id (0 on failure).
uint32_t nb_host_shape_paragraph(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    uint32_t *out_meta,
    float *out_size);

// Read visual line metrics for a live shape_id.
// out_ints: 2 * line_count [utf16_start, utf16_len]
// out_floats: 9 * line_count [width_pt, ascent_pt, descent_pt, leading_pt, baseline_y_pt,
//                             ink_left_pt, ink_top_pt, ink_right_pt, ink_bottom_pt]
// Returns number of lines written (-1 on invalid/stale shape_id).
int32_t nb_host_shape_read_lines(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t *out_ints,
    float *out_floats,
    int32_t capacity);

void nb_host_release_shape(int64_t app_handle, uint32_t shape_id);
// Atomic (shape_id, expected_font_epoch) release under domain->_lock (P3.1 shared-domain teardown).
// Passing expected_font_epoch == 0 releases unconditionally if present.
void nb_host_release_shape_epoch(
    int64_t domain_or_app_handle,
    uint32_t shape_id,
    uint32_t expected_font_epoch);

// CoreText caret & horizontal hit-test queries using paragraph-absolute UTF-16 offsets and
// logical pt coordinates. Returns 1 on success, 0 on stale shape_id / epoch mismatch / OOB.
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

// Offscreen Metal BGRA8Unorm_sRGB render target for M1.1 pixel verification & --snap
int64_t nb_host_offscreen_create(int64_t app_handle, int32_t width_px, int32_t height_px);
void nb_host_offscreen_destroy(int64_t target_handle);
int32_t nb_host_offscreen_submit(
    int64_t target_handle,
    const uint8_t *packet_bytes,
    int32_t packet_len);
// Read back encoded sRGB RGBA8 pixel (R | G<<8 | B<<16 | A<<24) after waiting for target's last CB.
uint32_t nb_host_offscreen_read_pixel(int64_t target_handle, int32_t x_px, int32_t y_px);
// Read back the entire offscreen target into RGBA8 bytes (width * height * 4) with a single GPU blit.
// Returns exact bytes written on success, or 0 on error / insufficient capacity.
int32_t nb_host_offscreen_read_rgba(int64_t target_handle, uint8_t *out_rgba, int32_t out_cap);
int32_t nb_host_offscreen_save_png(
    int64_t target_handle,
    const uint8_t *path_utf8,
    int32_t path_len);

// Monotonic host timestamp in nanoseconds (CLOCK_UPTIME_RAW).
uint64_t nb_host_now_ns(void);

// Live macOS NSWindow + CAMetalLayer (zero waitUntilCompleted, zero synchronous re-entry).
// out_px_wh: [width_px, height_px] (2 x int32); out_scale: [scale_factor] (1 x float).
int64_t nb_host_window_create(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);
void nb_host_window_destroy(int64_t window_handle);
void nb_host_window_show(int64_t window_handle);
uint32_t nb_host_window_id(int64_t window_handle);
int32_t nb_host_window_get_metrics(
    int64_t window_handle,
    int32_t *out_px_wh,
    float *out_scale);
int32_t nb_host_window_submit(
    int64_t window_handle,
    const uint8_t *packet_bytes,
    int32_t packet_len);

// Return codes for nb_host_poll_events (negative values signal error / insufficient buffer).
enum {
  NB_POLL_ERROR = -1,
  NB_POLL_BUFFER_TOO_SMALL = -2,
  NB_POLL_COMMAND_PENDING = -3,
};

// Optional main-thread frame tick invoked strictly while AppKit's modal live-resize
// tracking loop is active inside nb_host_poll_events (guaranteed non-reentrant).
typedef void (*NbLiveResizeCallback)(int64_t app_handle);
void nb_host_set_live_resize_callback(int64_t app_handle, NbLiveResizeCallback cb);
void nb_host_clear_live_resize_callback(int64_t app_handle);

// Pull-based binary event ring drain matching engine/events.mbt wire layout.
// wait_ms < 0: block until an event arrives once NSApp is bootstrapped by window creation
//   (returns 0 immediately before any window exists so headless tests never hang);
// wait_ms == 0: non-blocking drain;
// wait_ms > 0: wait up to wait_ms milliseconds if queue is empty.
// Returns exact bytes written into out_buf (complete 4B-aligned records only),
// NB_POLL_BUFFER_TOO_SMALL (-2) if out_cap cannot hold the next record (record kept intact),
// or NB_POLL_ERROR (-1) on invalid arguments / corrupted queue.
int32_t nb_host_poll_events(
    int64_t app_handle,
    int32_t wait_ms,
    uint8_t *out_buf,
    int32_t out_cap);

// Headless-safe synthetic enqueue helpers for automated C->MoonBit event ring verification.
int32_t nb_host_test_enqueue_sample_events(int64_t app_handle, uint32_t window_id);

// Phase 2 P2.1: Dual-channel IME synchronization, cursor stability, versioned drag rects, & clipboard.
// Returns the edit_seq watermark of the latest IME event drained via nb_host_poll_events
// (strictly <= live hostEditSeq while undrained IME events remain in the ring; also reset/raised
// on session change or when the ring has no pending IME edits for this window).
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
    int32_t marked_start_u16, // -1 = no marked text
    int32_t marked_len_u16);
// Geometry channel: called strictly after SubmitResult::Accepted.
// caret_utf16 is the document UTF-16 offset where caret_rect was measured (-1 = unavailable).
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

// Lossless one-shot spill retrieval for oversized InsertText / SetMarkedText payloads referenced
// by KeyInterp tag=4 (SpillRef). out_meta7: [kind(0|2), repl_start, repl_len, sel_start, sel_len,
// utf16_len, clause_count]. Returns 1 on success, 0 if spill_id is unknown.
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

// Cursor control (0=Arrow, 1=IBeam, 2=PointingHand) and versioned unified titlebar drag regions.
void nb_host_window_set_cursor(int64_t window_handle, int32_t cursor_kind);
uint32_t nb_host_window_metrics_gen(int64_t window_handle);
void nb_host_window_set_drag_rects(
    int64_t window_handle,
    uint32_t metrics_gen,
    const float *rects_xywh,
    int32_t rect_count);
// out_insets: [titlebar_h_pt, traffic_safe_left_pt] (2 x float). Returns 1 on success.
int32_t nb_host_window_get_titlebar_insets(int64_t window_handle, float *out_insets);
void nb_host_window_set_unified_titlebar(int64_t window_handle, int32_t enabled);

// Clipboard UTF-16 read/write on generalPasteboard (bypasses 64KB event ring for large pastes).
// nb_host_clipboard_get_utf16 returns required UTF-16 code unit count (>= 0), or -1 on error.
int32_t nb_host_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);

// Headless-safe test-only helpers (private named NSPasteboard + synthetic IME driver).
int32_t nb_host_test_clipboard_set_utf16(const uint16_t *utf16, int32_t len);
int32_t nb_host_test_clipboard_get_utf16(uint16_t *out_utf16, int32_t cap_u16);
int32_t nb_host_test_simulate_ime_session(int64_t window_handle);

// Phase 2 P2.11: Capability-negotiated submit_ext, R8 Icon Atlas & SF Symbols, isolated resource domains,
// and non-activating Inspector NSPanel.
// Resource functions accept either app_handle (main domain) or nb_host_window_resource_domain(window_handle).
uint32_t nb_host_app_caps(int64_t app_handle);
uint32_t nb_host_app_icon_epoch(int64_t domain_or_app_handle);
uint32_t nb_host_app_bump_icon_epoch(int64_t domain_or_app_handle);
int32_t nb_host_app_shape_count(int64_t domain_or_app_handle);
int32_t nb_host_app_icon_count(int64_t domain_or_app_handle);
uint32_t nb_host_register_sf_symbol(
    int64_t domain_or_app_handle,
    const uint8_t *name_utf8,
    int32_t name_len,
    float point_size,
    int32_t weight,
    float *out_size_pt2,
    uint32_t *out_epoch);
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
int32_t nb_host_offscreen_submit_ext(
    int64_t target_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);
int32_t nb_host_window_submit_ext(
    int64_t window_handle,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);
int64_t nb_host_panel_create_isolated(
    int64_t app_handle,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);
int64_t nb_host_window_resource_domain(int64_t window_handle);
int32_t nb_host_window_is_key(int64_t window_handle);

// Phase 3 P3.1: Multi-window coordinator, 64-bit sequenced dispatch ledger, non-modal quit
// handshake, and multi-screen ProMotion frame pacing (`docs/phase3-spec.md` §2.1).
enum {
  NB_WINDOW_ROLE_PEER = 0U,
  NB_WINDOW_ROLE_AUXILIARY_NONACTIVATING = 1U,
};

enum {
  NB_DOMAIN_MAIN_SHARED = 0U,
  NB_DOMAIN_NEW_ISOLATED = 1U,
};

enum {
  NB_DISPATCH_CHAN_EVENT_RING = 1U,
  NB_DISPATCH_CHAN_HOST_CMD = 2U,
  NB_DISPATCH_CHAN_AX_ACTION = 3U,
};

enum {
  NB_HOST_CMD_APP_QUIT_REQUESTED = 1U,
  NB_HOST_CMD_MENU_COMMAND = 2U,
  NB_HOST_CMD_DIALOG_COMPLETED = 3U,
  NB_HOST_CMD_FILES_DROPPED = 4U,
};

// Fixed 24-byte sequenced dispatch ledger entry (full 64-bit barrier serial & stable handle).
typedef struct {
  uint64_t barrier_serial; // 0 = non-barrier; non-zero = full 64-bit barrier serial
  uint32_t channel;        // NB_DISPATCH_CHAN_*
  uint32_t window_id;      // target window (0 for app-global commands)
  uint64_t payload_handle; // stable monotonic uint64_t handle into channel payload store
} NbDispatchEntry;

_Static_assert(sizeof(NbDispatchEntry) == 24, "NbDispatchEntry must be 24 bytes");

int64_t nb_host_window_create_ex(
    int64_t app_handle,
    uint32_t role,
    uint32_t domain_policy,
    uint32_t owner_window_id,
    const uint8_t *title_utf8,
    int32_t title_len,
    int32_t width_pt,
    int32_t height_pt);

// Non-destructive peek of up to max_entries live 24B dispatch entries in strict arrival order
// (tombstoned prefix entries are skipped; live entries remain in ledger until nb_host_consume_dispatch).
int32_t nb_host_peek_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries);

// Tombstone and trim ONLY the specific peeked entry identified by immutable (channel, payload_handle)
// (if already tombstoned by stale-session purge or window destroy, trims leading tombstones without
// ever consuming a following live entry).
void nb_host_consume_dispatch_entry(
    int64_t app_handle,
    uint32_t channel,
    uint64_t payload_handle);

// Convenience peek+consume drain of up to max_entries live 24B dispatch entries.
int32_t nb_host_poll_dispatch(
    int64_t app_handle,
    int32_t wait_ms,
    NbDispatchEntry *out_entries,
    int32_t max_entries);

// Take the complete 4B-aligned HostEvent wire bytes for one EventRing group handle.
// Always writes required byte length into out_required_bytes (if non-NULL), even on
// NB_POLL_BUFFER_TOO_SMALL (-2), keeping the group intact for an exact-size retry.
int32_t nb_host_take_event_group(
    int64_t app_handle,
    uint64_t group_handle,
    uint8_t *out_buf,
    int32_t out_cap,
    int32_t *out_required_bytes);

// Take one HostCommand payload by stable handle.
// Always writes required packed string bytes into out_str_bytes (if non-NULL), even on
// NB_POLL_BUFFER_TOO_SMALL (-2), keeping the command intact for an exact-size retry.
int32_t nb_host_take_host_command(
    int64_t app_handle,
    uint64_t cmd_handle,
    uint32_t *out_meta4,
    uint64_t *out_u64,
    float *out_xy2,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes);

// Explicitly acknowledge a 64-bit focus barrier after all preceding events/commands & IME models
// have been processed and synced, allowing OS pumping of subsequent keyboard events.
void nb_host_ack_barrier(int64_t app_handle, uint64_t acked_serial);
// Retire ONLY the exact barrier serial `exact_serial` (for irrecoverable single-entry errors
// without affecting any earlier unacknowledged barrier).
void nb_host_retire_barrier(int64_t app_handle, uint64_t exact_serial);

// Non-modal one-shot quit-token handshake (returns 1 if token matched, 0 if stale/invalid).
int32_t nb_host_app_confirm_quit(int64_t app_handle, uint64_t quit_token);
int32_t nb_host_app_cancel_quit(int64_t app_handle, uint64_t quit_token);

// Multi-screen ProMotion frame demand (macOS 14+ CADisplayLink; 0 demand pauses immediately).
void nb_host_window_set_frame_demand(int64_t window_handle, int32_t active);
int32_t nb_host_window_max_fps(int64_t window_handle);
// Per-screen monotonic CADisplayLink tick counter for the window's current NSScreen (0 if paused/unsupported).
uint64_t nb_host_window_display_tick_serial(int64_t window_handle);
// Number of currently active per-screen CADisplayLinks on this AppContext (0 when idle).
int32_t nb_host_app_active_display_links(int64_t app_handle);

// Phase 3 P3.2: Native NSMenu (app menu bar + context popup) and non-blocking file dialogs
// (`docs/phase3-spec.md` §2.2).

// Install or update the per-Peer main menu bar from strict NBMN v1 binary bytes.
// Validates length, parent-before-child DAG, unique non-zero IDs, valid UTF-8, empty native
// keyEquivalent for Runtime shortcuts, and single-owner System shortcuts.
// Returns 1 on success, 0 on failure (previous valid menu retained untouched).
// Frozen during active menu tracking (staged to pendingMainMenu and applied on end tracking).
int32_t nb_host_menu_set(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len);

// Clear activePointerSeqs (after MoonBit outer Runtime::cancel_pointer_capture()), arm
// strict late-Up suppression scoped ONLY to (window_id, Secondary, trigger_seq_id), and
// present a synchronous NSMenu popup at (x_pt, y_pt) in logical view points.
// Selections enqueue HostCommand::MenuCommand into the sequenced dispatch ledger (no callbacks).
// Returns 1 if popup was presented, 0 if rejected (invalid bytes, liveResize tick, or dead window).
int32_t nb_host_menu_popup(
    int64_t window_handle,
    const uint8_t *menu_bytes,
    int32_t menu_len,
    float x_pt,
    float y_pt,
    uint32_t trigger_seq_id);

// Non-blocking NSOpenPanel / NSSavePanel sheet attached to window_handle (NEVER runModal).
// kind: 1=OpenOne, 2=OpenMany, 3=Save. spec_bytes: NBDG v1 binary spec.
// At most 1 active sheet per host window; reserves an undroppable terminal ledger slot.
// Returns non-zero monotonic uint64_t request_id on success, 0 on failure/busy.
uint64_t nb_host_dialog_begin(
    int64_t app_handle,
    int64_t window_handle,
    uint32_t kind,
    const uint8_t *spec_bytes,
    int32_t spec_len);

// Cancel a Pending dialog sheet by request_id. Never overwrites already-finalized Selected/Failed.
// Returns 1 if Pending was cancelled, 0 if unknown or already finalized.
int32_t nb_host_dialog_cancel(int64_t app_handle, uint64_t req_id);

// Read a finalized dialog result owned by AppContext until nb_host_dialog_release().
// out_status: 0=Cancelled, 1=Selected, 2=Failed.
// out_str_buf receives packed [u32 len + utf8 bytes]*; out_str_bytes receives required length.
// Returns 1 on success, 0 if not found/not finalized, NB_POLL_BUFFER_TOO_SMALL (-2) if buf too small.
int32_t nb_host_dialog_read(
    int64_t app_handle,
    uint64_t req_id,
    uint32_t *out_status,
    uint32_t *out_count,
    uint8_t *out_str_buf,
    int32_t str_cap,
    int32_t *out_str_bytes);

// Explicitly release the AppContext-owned dialog record after MoonBit has consumed its result.
void nb_host_dialog_release(int64_t app_handle, uint64_t req_id);

// Phase 3 P3.3a: Query OS double-click interval in nanoseconds (`NSEvent.doubleClickInterval`),
// clamped to [150ms, 2000ms] (fallback 500ms) for `element::Runtime` ClickTracker.
uint64_t nb_host_double_click_interval_ns(void);

// Phase 3 P3.4: Controlled host offscreen surface 3-slot Metal ring (`NBEX` kind=3).
// Creates a 3-slot BGRA8Unorm_sRGB surface owned by app_handle.
// storage_mode: NB_SURFACE_STORAGE_SHARED (0, CPU upload) or NB_SURFACE_STORAGE_PRIVATE (1, GPU).
// Writes [surface_id, surface_gen] to out_ref2. Returns 1 on success, 0 on failure.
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
// CPU upload into a free ring slot of a Shared surface; publishes atomically after upload completes.
// Returns 1 if published, 0 if busy/invalid/stale.
int32_t nb_host_surface_upload_bgra8(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    const uint8_t *bgra_bytes,
    int32_t byte_len,
    int32_t src_w_px,
    int32_t src_h_px,
    int32_t src_bytes_per_row);
// Same-queue GPU solid clear pass into a free ring slot of a Private surface (sRGB RGBA8).
// Commits on app.commandQueue BEFORE publishing so consumer draws see exact GPU ordering.
int32_t nb_host_surface_gpu_fill_rgba(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    uint32_t rgba8);
// Diagnostic/test inspection: out_stats6 = [published_slot, producer_leased_slot,
// in_flight_0, in_flight_1, in_flight_2, backing_gen_lo]. Returns 1 if alive, 0 otherwise.
int32_t nb_host_surface_debug_state(
    int64_t app_handle,
    uint32_t surface_id,
    uint32_t surface_gen,
    int32_t *out_stats6);

// Phase 3 P3.5: Frozen 72B NBAX v1 on-demand NSAccessibility bridge (`docs/phase3-spec.md` §4.1).
#define NB_AX_MAGIC 0x5841424EU
#define NB_AX_VERSION 1U
#define NB_AX_HEADER_BYTES 32U
#define NB_AX_RECORD_BYTES 72U
#define NB_AX_MAX_NODES 174761U
#define NB_AX_STR_POOL_MAX_BYTES 4194304U
#define NB_AX_MAX_LABEL_CU 256U
#define NB_AX_MAX_INLINE_VALUE_BYTES 65536U
#define NB_AX_MAX_TOTAL_BYTES 16777216U
#define NB_AX_REV_FLAG_TREE_TRUNCATED 0x80000000U
#define NB_AX_REV_FLAG_STR_TRUNCATED 0x40000000U
#define NB_AX_REV_MASK 0x3FFFFFFFU

#define NB_AX_NODE_FLAG_ENABLED (1U << 0)
#define NB_AX_NODE_FLAG_FOCUSED (1U << 1)
#define NB_AX_NODE_FLAG_PRESS (1U << 2)
#define NB_AX_NODE_FLAG_SETTABLE (1U << 3)
#define NB_AX_VALUE_MODE_EMPTY 0U
#define NB_AX_VALUE_MODE_INLINE 1U
#define NB_AX_VALUE_MODE_UNCHANGED 2U
#define NB_AX_VALUE_MODE_EXTERNAL 3U

#define NB_AX_ACTION_PRESS 1U
#define NB_AX_ACTION_FOCUS 2U
#define NB_AX_ACTION_SET_VALUE 3U

typedef struct {
  uint32_t magic;
  uint16_t version;
  uint16_t hdr_bytes;
  uint32_t frame_id;
  int32_t focused_idx;
  uint32_t node_count;
  uint32_t str_pool_off;
  uint32_t total_bytes;
  uint32_t rev_flags;
} NbAxHeader;

typedef struct {
  uint64_t packed_id;
  int32_t parent_idx;
  uint32_t role;
  float x;
  float y;
  float w;
  float h;
  uint32_t label_off;
  uint32_t label_cu;
  uint32_t value_off;
  uint32_t value_cu;
  int32_t sel_start;
  int32_t sel_len;
  uint32_t flags;
  int32_t row_index;
  int32_t row_count;
  uint32_t value_total_cu;
} NbAxNodeRecord;

_Static_assert(sizeof(NbAxHeader) == 32, "NbAxHeader must be 32 bytes");
_Static_assert(sizeof(NbAxNodeRecord) == 72, "NbAxNodeRecord must be 72 bytes");

// Query whether AppKit accessibility clients have activated AX serving on this window.
int32_t nb_host_window_ax_is_active(int64_t window_handle);
// Check 30s inactivity hysteresis (returns 1 if deactivated & host AX cache cleared, 0 otherwise).
int32_t nb_host_window_ax_check_inactivity(int64_t window_handle, uint64_t now_ns);
// Stage contiguous UTF-16LE chunks for an ExternalStore value before publish_ax_snapshot.
// Returns 1 on success, 0 on rejection.
int32_t nb_host_window_ax_stage_value_chunk(
    int64_t window_handle,
    uint32_t rev,
    uint64_t packed_id,
    uint32_t offset_cu,
    const uint16_t *utf16_ptr,
    uint32_t len_cu,
    uint32_t total_cu);
// Strictly validate and atomically commit {tree, committed_values} from NBAX v1 bytes.
// Returns 1 on success, 0 on failure (previous committed tree & values retained untouched).
int32_t nb_host_window_publish_ax_snapshot(
    int64_t window_handle,
    const uint8_t *bytes,
    int32_t byte_len);
// Pop one out-of-band AX action payload referenced by NB_DISPATCH_CHAN_AX_ACTION.
// out_meta3 = [action_kind, window_id, reserved]; out_packed_id = target packed StableId.
// Returns 1 on success, 0 if missing/purged, NB_POLL_BUFFER_TOO_SMALL (-2) if utf8_cap too small.
int32_t nb_host_take_ax_action(
    int64_t app_handle,
    uint64_t action_handle,
    uint32_t *out_meta3,
    uint64_t *out_packed_id,
    uint8_t *out_utf8_buf,
    int32_t utf8_cap,
    int32_t *out_utf8_bytes);

// Phase 3 P3.6: Gate-driven instrumentation (Opt-2 shaping & Opt-3 Metal GPU/present timing).
// Exact thread CPU clock (CLOCK_THREAD_CPUTIME_ID) in nanoseconds (excludes lock waits/descheduling).
uint64_t nb_host_thread_cpu_ns(void);
// out4 = [shape_calls, shape_thread_cpu_ns, glyph_cache_hits, glyph_cache_misses]. Returns 1 on success.
int32_t nb_host_domain_shape_stats(int64_t domain_or_app_handle, uint64_t *out4);
// Wall-clock elapsed nanoseconds spent in CoreText paragraph shaping (separate from thread CPU).
uint64_t nb_host_domain_shape_wall_ns(int64_t domain_or_app_handle);
void nb_host_domain_shape_stats_reset(int64_t domain_or_app_handle);
// out7 = [sample_count, last_gpu_ns, total_gpu_ns, last_commit_complete_ns,
//         total_commit_complete_ns, first_present_ns, present_count]. Returns 1 on success.
int32_t nb_host_domain_gpu_stats(int64_t domain_or_app_handle, uint64_t *out7);
void nb_host_domain_gpu_stats_reset(int64_t domain_or_app_handle);
// Wait for the offscreen target's last committed GPU command buffer to finish (without CPU readback)
// and write out2 = [gpu_ns, commit_to_complete_ns] captured directly in the completion handler.
int32_t nb_host_offscreen_wait_timing(int64_t target_handle, uint64_t *out2);
// Per-window hardware presentation timestamps (from MTLDrawable.presentedTime > 0.0, CLOCK_UPTIME_RAW ns).
// Writes up to `cap` most-recent chronological timestamps into `out_ns` and writes
// out_meta3 = [total_presented, skipped_present_count, first_present_ns]. Returns written count.
int32_t nb_host_window_present_timestamps(
    int64_t window_handle,
    uint64_t *out_ns,
    int32_t cap,
    uint64_t *out_meta3);
void nb_host_window_present_reset(int64_t window_handle);
// Query maximum refresh rate (Hz) of the NSScreen hosting `window_handle` (0 if unavailable).
int32_t nb_host_window_display_hz(int64_t window_handle);
void nb_host_flush_stdout(void);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_H
