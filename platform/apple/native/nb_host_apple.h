#ifndef NATIVEBIT_HOST_APPLE_H
#define NATIVEBIT_HOST_APPLE_H

// Apple-shared host extensions implemented by `platform/apple/native/` for both macOS and iOS
// (`docs/phase4-spec.md` §3.2). OS-specific shells add their own header on top of this one.

#include "../../common/nb_host_core.h"
#include "../../common/nb_image.h"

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

// Styled paragraph: same outputs as nb_host_shape_paragraph. `words` is `StyledText::packed`:
// [face | nowrap << 4 | ellipsis << 5, max_lines], then (start, end-exclusive, face | colored << 4,
// size scale as float bits, RGBA8 color) per run. A face is weight (0-3) | italic << 2 | mono << 3.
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

// Background GPU submission gate (`docs/phase4-spec.md` §3.2).
// allowed == 0 atomically blocks every new command buffer (submits return NB_SUBMIT_RETRY / 0);
// in-flight command buffers keep draining and are counted lock-free until their completion handler runs.
// Callers poll nb_apple_app_in_flight_cb_count() instead of blocking while holding any host lock.
void nb_apple_app_set_gpu_submission_allowed(int64_t app_handle, int32_t allowed);
int32_t nb_apple_app_gpu_submission_allowed(int64_t app_handle);
int32_t nb_apple_app_in_flight_cb_count(int64_t app_handle);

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

// Gate-driven instrumentation (Opt-2 shaping & Opt-3 Metal GPU timing)
uint64_t nb_host_thread_cpu_ns(void);
int32_t nb_host_domain_shape_stats(int64_t domain_or_app_handle, uint64_t *out4);
uint64_t nb_host_domain_shape_wall_ns(int64_t domain_or_app_handle);
void nb_host_domain_shape_stats_reset(int64_t domain_or_app_handle);
int32_t nb_host_domain_gpu_stats(int64_t domain_or_app_handle, uint64_t *out7);
void nb_host_domain_gpu_stats_reset(int64_t domain_or_app_handle);
int32_t nb_host_offscreen_wait_timing(int64_t target_handle, uint64_t *out2);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_APPLE_H
