#ifndef NATIVEBIT_IOS_PROBE_H
#define NATIVEBIT_IOS_PROBE_H

// iOS-P1 probe C ABI (`docs/phase4-spec.md` §2.3 & §6.2 P-IOS-1).
// Exported by the MoonBit `experiments/ios_probe` foreign library (scalar-only), plus the host
// callback MoonBit calls for every frame and the zero-UIKit self-test core in
// `nb_ios_probe_selftest.m`.

#include <stdint.h>

#ifdef __OBJC__
@class CAMetalLayer;
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define NB_IOS_PROBE_ABI_VERSION 1

// Indices for nb_ios_probe_stat() (mirror `experiments/ios_probe/main.mbt`).
#define NB_IOS_PROBE_STAT_FRAMES_SUBMITTED 0
#define NB_IOS_PROBE_STAT_FRAMES_ACCEPTED 1
#define NB_IOS_PROBE_STAT_SHAPES 2
#define NB_IOS_PROBE_STAT_ICONS 3
#define NB_IOS_PROBE_STAT_DARK_AFTER 4
#define NB_IOS_PROBE_STAT_TOTAL_ROWS 5
#define NB_IOS_PROBE_STAT_LAST_RESULT 6
#define NB_IOS_PROBE_STAT_EFFECTIVE_CAPS 7
#define NB_IOS_PROBE_STAT_SHELL_CAPS 8
#define NB_IOS_PROBE_STAT_PRIMARY_MOD 9

// --- Exported by MoonBit (`experiments/ios_probe`). Call moonbit_init() exactly once first. ---
void moonbit_init(void);
int32_t nb_ios_probe_abi_version(void);
int32_t nb_ios_probe_stat(int32_t idx);
// Runs the real workbench_app: first frame, ToggleTheme through update, second frame.
// Returns 0 when both frames were Accepted, 1 when frames were produced but not Accepted, -1 on
// an encoder error. Text and SF Symbols resolve through `app_handle`'s CoreText/Metal atlases.
int32_t nb_ios_probe_run_workbench(
    int64_t app_handle, float w_pt, float h_pt, float scale, uint64_t now_ns);

// --- Implemented by the host (`nb_ios_probe_selftest.m`), called by MoonBit per frame. ---
// Packets are borrowed until return. Only the offscreen self-test keeps copies.
int32_t nb_ios_probe_host_submit(
    int32_t frame_index,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len);

// --- Zero-UIKit host core (`nb_ios_probe_selftest.m`). ---
// 1 when argv carries --selftest or NB_IOS_PROBE_SELFTEST=1 (also via SIMCTL_CHILD_ prefix).
int nb_ios_probe_selftest_requested(int argc, char **argv);
// End-to-end chain; prints one `IOS_PROBE_SELFTEST_OK ...` or `IOS_PROBE_SELFTEST_FAIL ...` line.
// Returns the process exit code (0 on success).
int nb_ios_probe_selftest_main(void);
#ifdef __OBJC__
// Main thread only. Returns 0 when the shared renderer accepts both drawable submissions.
int32_t nb_ios_probe_present(
    int64_t app_handle, CAMetalLayer *layer, float w_pt, float h_pt, float scale);
#endif

#ifdef __cplusplus
}
#endif

#endif // NATIVEBIT_IOS_PROBE_H
