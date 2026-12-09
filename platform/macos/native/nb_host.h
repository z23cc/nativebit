#ifndef NATIVEBIT_HOST_H
#define NATIVEBIT_HOST_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Magic: "NBFP" in little-endian wire bytes (0x5046424E)
#define NB_FRAME_MAGIC 0x5046424EU
#define NB_FRAME_VERSION 1U

// SubmitResult codes matching engine::SubmitResult
enum {
  NB_SUBMIT_ACCEPTED = 0,
  NB_SUBMIT_RETRY = 1,
  NB_SUBMIT_NEED_FULL = 2,
  NB_SUBMIT_NEED_RESHAPE = 3,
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

// Compile-time ABI size assertions
_Static_assert(sizeof(NbFrameHeader) == 64, "NbFrameHeader must be 64 bytes");
_Static_assert(sizeof(NbQuad) == 64, "NbQuad must be 64 bytes");
_Static_assert(sizeof(NbEventHeader) == 16, "NbEventHeader must be 16 bytes");

// ARC gate: MUST return 1 (enforced at compile time in nb_host_macos.m)
int32_t nb_host_arc(void);

// Opaque AppContext handle (replaces Phase 0 global singleton g_engine)
int64_t nb_host_app_create(void);
void nb_host_app_destroy(int64_t app_handle);
int32_t nb_host_app_metal_available(int64_t app_handle);
int32_t nb_host_app_gpu_is_uma(int64_t app_handle);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_HOST_H
