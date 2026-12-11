#ifndef NATIVEBIT_WARP_PROBE_H
#define NATIVEBIT_WARP_PROBE_H

#include "../../common/nb_wire.h"

#ifdef __cplusplus
extern "C" {
#endif

int32_t nb_win_probe_protocol_versions(uint32_t *out6);
uint64_t nb_win_probe_u64_roundtrip(uint64_t x);

/* On Accepted, writes tightly packed top-down sRGB RGBA8 and its dimensions. */
int32_t nb_win_probe_warp_render_nbfp(const uint8_t *packet_bytes,
                                      int32_t packet_len, uint8_t *out_rgba,
                                      int32_t out_cap, int32_t *out_w,
                                      int32_t *out_h);

#ifdef __cplusplus
}
#endif

#endif
