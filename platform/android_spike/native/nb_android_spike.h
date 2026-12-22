#ifndef NATIVEBIT_ANDROID_SPIKE_H
#define NATIVEBIT_ANDROID_SPIKE_H

// P4.5 Android spike C ABI (`docs/phase4-spec.md` §4.3, P-AND-1).
// Exported by the MoonBit `experiments/android_spike` foreign library (scalar-only), plus the
// host functions MoonBit calls and the self-test entry shared by the JNI and CLI front ends.

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define NB_ANDROID_SPIKE_ABI_VERSION 1

// Indices for nb_android_spike_stat() (mirror `experiments/android_spike/main.mbt`).
#define NB_ANDROID_STAT_HANDSHAKE_OK 0
#define NB_ANDROID_STAT_FX_STATUS 1
#define NB_ANDROID_STAT_FX_PACKET_BYTES 2
#define NB_ANDROID_STAT_FX_W 3
#define NB_ANDROID_STAT_FX_H 4
#define NB_ANDROID_STAT_FX_FNV_HI 5
#define NB_ANDROID_STAT_FX_FNV_LO 6
#define NB_ANDROID_STAT_FX_FAILED_PROBE 7
#define NB_ANDROID_STAT_FX_PIXEL0 8 // 9 packed RGBA8 probes, WARP order
#define NB_ANDROID_FIXTURE_PROBES 9
#define NB_ANDROID_STAT_WB_FRAMES_SUBMITTED 17
#define NB_ANDROID_STAT_WB_FRAMES_ACCEPTED 18
#define NB_ANDROID_STAT_WB_BASE_BYTES0 19 // +1 for frame 1
#define NB_ANDROID_STAT_WB_CMDS0 21
#define NB_ANDROID_STAT_WB_QUADS0 23
#define NB_ANDROID_STAT_WB_SIDECAR_BYTES0 25
#define NB_ANDROID_STAT_WB_DARK_AFTER 27
#define NB_ANDROID_STAT_WB_TOTAL_ROWS 28
#define NB_ANDROID_STAT_WB_LAST_RESULT 29
#define NB_ANDROID_STAT_WB_EFFECTIVE_CAPS 30
#define NB_ANDROID_STAT_WB_SHELL_CAPS 31
#define NB_ANDROID_STAT_WB_PRIMARY_MOD 32
#define NB_ANDROID_WB_TRACKED_FRAMES 2

// --- Exported by MoonBit (`experiments/android_spike`). Call moonbit_init() exactly once first. ---
void moonbit_init(void);
int32_t nb_android_spike_abi_version(void);
int32_t nb_android_spike_stat(int32_t idx);
// Handshake + u64 round-trip, then the 160x120 WARP fixture through nb_android_vk_render_nbfp
// with the 9 reference pixels checked in MoonBit. 0 on success; 1 handshake, 2 not Accepted,
// 3 size mismatch, 4 pixel mismatch (see FX_FAILED_PROBE), -1 encoder error.
int32_t nb_android_spike_run_fixture(void);
// Real workbench_app: first frame, ToggleTheme, second frame, each via
// nb_android_spike_host_submit. 0 when both were Accepted, 1 when not, -1 on encode/decode error.
int32_t nb_android_spike_run_workbench(float w_pt, float h_pt, float scale, uint64_t now_ns);

// --- Implemented by the host, called by MoonBit. ---
int32_t nb_android_spike_protocol_versions(uint32_t *out6);
uint64_t nb_android_spike_u64_roundtrip(uint64_t x);
uint32_t nb_host_shell_caps(int64_t app_handle);
uint32_t nb_host_primary_mod(int64_t app_handle);
// Strict NBFP v1 offscreen render (DrawShape is UnsupportedFeature). On Accepted, writes tightly
// packed top-down sRGB RGBA8 and its dimensions.
int32_t nb_android_vk_render_nbfp(const uint8_t *packet_bytes, int32_t packet_len,
                                  uint8_t *out_rgba, int32_t out_cap, int32_t *out_w,
                                  int32_t *out_h);
// Workbench frame sink: validates NBFP v1 (DrawShape commands are counted and skipped, the NBEX
// sidecar is ignored because no render caps are advertised) and renders the quads offscreen.
int32_t nb_android_spike_host_submit(int32_t frame_index, const uint8_t *base_bytes,
                                     int32_t base_len, const uint8_t *sidecar_bytes,
                                     int32_t sidecar_len);

// --- Self-test shared by the JNI and CLI front ends. ---
// Runs the whole chain once per process (later calls return the cached result) and writes a
// single-line `key=value ...` summary (or failure reason) into out. Returns 0 on success.
int32_t nb_android_spike_selftest(char *out, size_t out_cap);

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_ANDROID_SPIKE_H
