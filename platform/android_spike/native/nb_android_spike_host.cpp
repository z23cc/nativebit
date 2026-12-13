// P4.5 Android spike host functions called by MoonBit, plus the self-test shared by the JNI
// (`SpikeActivity`) and CLI (`nb_android_spike_cli`) front ends (`docs/phase4-spec.md` §4.3).

#define VK_NO_PROTOTYPES
#include "nb_android_spike.h"
#include "nb_android_vk.h"

#include <sys/system_properties.h>
#include <vulkan/vulkan.h>

#include <chrono>
#include <cinttypes>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

namespace {

#if defined(__aarch64__)
constexpr const char *kAbi = "arm64-v8a";
#elif defined(__x86_64__)
constexpr const char *kAbi = "x86_64";
#else
#error "The Android spike targets arm64-v8a and x86_64 only"
#endif

// Real workbench viewport: 1080x720 pt @2x = 2160x1440 px.
constexpr float kWorkbenchWPt = 1080.0f;
constexpr float kWorkbenchHPt = 720.0f;
constexpr float kWorkbenchScale = 2.0f;
constexpr int32_t kWorkbenchRows = 100000;

constexpr const char *kProbeNames[NB_ANDROID_FIXTURE_PROBES] = {
    "clear", "body", "corner", "blend", "soft", "sharp", "clip_in", "clip_out", "pop"};

struct HostFrame {
  int32_t status = -1;
  nb_android::RenderStats render;
  uint64_t rgba_fnv = 0;
};

HostFrame g_frames[NB_ANDROID_WB_TRACKED_FRAMES];

uint64_t now_ns() {
  return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(
                                   std::chrono::steady_clock::now().time_since_epoch())
                                   .count());
}

uint64_t fnv1a64(const uint8_t *bytes, size_t len) {
  uint64_t hash = 0xcbf29ce484222325ULL;
  for (size_t i = 0; i < len; ++i) {
    hash = (hash ^ bytes[i]) * 0x100000001b3ULL;
  }
  return hash;
}

void appendf(std::string &out, const char *format, ...) {
  char buffer[512];
  va_list args;
  va_start(args, format);
  std::vsnprintf(buffer, sizeof(buffer), format, args);
  va_end(args);
  out += buffer;
}

std::string system_property(const char *name) {
  char value[PROP_VALUE_MAX] = {};
  __system_property_get(name, value);
  return value[0] ? value : "?";
}

double ms(uint64_t ns) { return static_cast<double>(ns) / 1e6; }

// GPU timestamp of one render in microseconds, or NA when the queue has no timestamp support.
std::string gpu_us(const nb_android::RenderStats &stats) {
  if (!stats.gpu_timestamp) return "NA";
  char buffer[32];
  std::snprintf(buffer, sizeof(buffer), "%.1f", static_cast<double>(stats.gpu_timestamp_ns) / 1e3);
  return buffer;
}

void append_pixel(std::string &out, const char *name, int32_t packed) {
  const auto p = static_cast<uint32_t>(packed);
  appendf(out, " %s=(%u,%u,%u,%u)", name, p & 255U, (p >> 8) & 255U, (p >> 16) & 255U, p >> 24);
}

int32_t run_selftest(std::string &out) {
  bool ok = true;
  const auto check = [&](bool condition, const char *stage) {
    if (!condition && ok) {
      ok = false;
      appendf(out, "failed_stage=%s ", stage);
    }
  };

  const uint64_t t_init = now_ns();
  moonbit_init();
  const uint64_t init_ns = now_ns() - t_init;
  check(nb_android_spike_abi_version() == NB_ANDROID_SPIKE_ABI_VERSION, "abi_version");

  appendf(out, "abi=%s min_api=%d sdk=%s device=\"%s\"", kAbi, __ANDROID_API__,
          system_property("ro.build.version.sdk").c_str(),
          system_property("ro.product.model").c_str());
  const bool vulkan = nb_android::vk_ready();
  if (vulkan) {
    const auto &info = nb_android::vk_device_info();
    appendf(out,
            " gpu=\"%s\" type=%s vk_api=%u.%u.%u vk_instance=%u.%u driver=0x%08x "
            "vendor=0x%04x device_id=0x%08x format=%s ts=%s",
            info.gpu_name.c_str(), info.device_type, VK_API_VERSION_MAJOR(info.api_version),
            VK_API_VERSION_MINOR(info.api_version), VK_API_VERSION_PATCH(info.api_version),
            VK_API_VERSION_MAJOR(info.instance_version),
            VK_API_VERSION_MINOR(info.instance_version), info.driver_version, info.vendor_id,
            info.device_id, info.color_format, nb_android::vk_timestamp_caps().c_str());
  } else {
    appendf(out, " vulkan=unavailable reason=\"%s\"", nb_android::vk_error().c_str());
  }
  check(vulkan, "vulkan_init");

  // Fixture: handshake, u64 round-trip, 160x120 WARP sample with 9 reference pixels.
  const uint64_t t_fx = now_ns();
  const int32_t fx = nb_android_spike_run_fixture();
  const uint64_t fx_ns = now_ns() - t_fx;
  const bool handshake = nb_android_spike_stat(NB_ANDROID_STAT_HANDSHAKE_OK) == 1;
  appendf(out, " versions=%s u64=%s fixture=%d", handshake ? "1,1,1,1,1,1" : "mismatch",
          handshake ? "fedcba9876543210" : "mismatch", fx);
  check(handshake, "handshake");
  check(fx == 0, "fixture");
  appendf(out, " size=%dx%d packet_bytes=%d", nb_android_spike_stat(NB_ANDROID_STAT_FX_W),
          nb_android_spike_stat(NB_ANDROID_STAT_FX_H),
          nb_android_spike_stat(NB_ANDROID_STAT_FX_PACKET_BYTES));
  if (fx == 0 || fx == 4) {
    for (int i = 0; i < NB_ANDROID_FIXTURE_PROBES; ++i) {
      append_pixel(out, kProbeNames[i], nb_android_spike_stat(NB_ANDROID_STAT_FX_PIXEL0 + i));
    }
    const uint64_t hash =
        (static_cast<uint64_t>(static_cast<uint32_t>(
             nb_android_spike_stat(NB_ANDROID_STAT_FX_FNV_HI)))
         << 32) |
        static_cast<uint32_t>(nb_android_spike_stat(NB_ANDROID_STAT_FX_FNV_LO));
    appendf(out, " fnv1a64=%016" PRIx64, hash);
    const int32_t failed = nb_android_spike_stat(NB_ANDROID_STAT_FX_FAILED_PROBE);
    if (failed >= 0 && failed < NB_ANDROID_FIXTURE_PROBES) {
      appendf(out, " failed_probe=%s", kProbeNames[failed]);
    }
  } else {
    appendf(out, " fx_status=%d", nb_android_spike_stat(NB_ANDROID_STAT_FX_STATUS));
  }
  const auto fx_render = nb_android::vk_last_stats();
  appendf(out, " fx_vk_ms=%.3f fx_gpu_us=%s fx_total_ms=%.3f", ms(fx_render.gpu_ns),
          gpu_us(fx_render).c_str(), ms(fx_ns));

  // Real WorkbenchApp: first frame, ToggleTheme, second frame.
  const uint64_t t_wb = now_ns();
  const int32_t wb = nb_android_spike_run_workbench(kWorkbenchWPt, kWorkbenchHPt,
                                                    kWorkbenchScale, t_wb);
  const uint64_t wb_ns = now_ns() - t_wb;
  const int32_t submitted = nb_android_spike_stat(NB_ANDROID_STAT_WB_FRAMES_SUBMITTED);
  const int32_t accepted = nb_android_spike_stat(NB_ANDROID_STAT_WB_FRAMES_ACCEPTED);
  const int32_t rows = nb_android_spike_stat(NB_ANDROID_STAT_WB_TOTAL_ROWS);
  const int32_t dark_after = nb_android_spike_stat(NB_ANDROID_STAT_WB_DARK_AFTER);
  const auto shell_caps =
      static_cast<uint32_t>(nb_android_spike_stat(NB_ANDROID_STAT_WB_SHELL_CAPS));
  const auto primary_mod =
      static_cast<uint32_t>(nb_android_spike_stat(NB_ANDROID_STAT_WB_PRIMARY_MOD));
  const auto effective_caps =
      static_cast<uint32_t>(nb_android_spike_stat(NB_ANDROID_STAT_WB_EFFECTIVE_CAPS));
  appendf(out,
          " wb=%d wb_frames=%d/%d wb_rows=%d wb_dark_after=%d wb_caps=0x%x wb_shell=0x%x "
          "wb_mod=0x%x",
          wb, accepted, submitted, rows, dark_after, effective_caps, shell_caps, primary_mod);
  check(wb == 0 && submitted == NB_ANDROID_WB_TRACKED_FRAMES && accepted == submitted,
        "workbench");
  check(rows == kWorkbenchRows && dark_after == 0, "workbench_state");
  check(shell_caps == nb_host_shell_caps(0) && primary_mod == NB_MOD_CTRL && effective_caps == 0,
        "caps_negotiation");
  for (int i = 0; i < NB_ANDROID_WB_TRACKED_FRAMES && i < submitted; ++i) {
    const HostFrame &f = g_frames[i];
    const int32_t cmds = nb_android_spike_stat(NB_ANDROID_STAT_WB_CMDS0 + i);
    const int32_t quads = nb_android_spike_stat(NB_ANDROID_STAT_WB_QUADS0 + i);
    appendf(out,
            " wb_f%d=%ux%u/%dB/cmds%d/quads%d/drawn%u/shapes_skipped%u/clip_depth%u/"
            "sidecar%dB/vk_ms%.3f/gpu_us%s/rgba_fnv%016" PRIx64,
            i, f.render.width, f.render.height,
            nb_android_spike_stat(NB_ANDROID_STAT_WB_BASE_BYTES0 + i), cmds, quads,
            f.render.quads_drawn, f.render.shapes_skipped, f.render.max_clip_depth,
            nb_android_spike_stat(NB_ANDROID_STAT_WB_SIDECAR_BYTES0 + i), ms(f.render.gpu_ns),
            gpu_us(f.render).c_str(), f.rgba_fnv);
    // MoonBit's decode_packet and the C++ validator must agree on the same bytes.
    check(f.status == NB_SUBMIT_ACCEPTED && f.render.cmds == static_cast<uint32_t>(cmds) &&
              f.render.quads == static_cast<uint32_t>(quads) &&
              f.render.width == static_cast<uint32_t>(kWorkbenchWPt * kWorkbenchScale) &&
              f.render.height == static_cast<uint32_t>(kWorkbenchHPt * kWorkbenchScale),
          "workbench_frame");
  }
  appendf(out, " moonbit_init_ms=%.3f wb_total_ms=%.3f", ms(init_ns), ms(wb_ns));
  return ok ? 0 : 1;
}

} // namespace

extern "C" int32_t nb_android_spike_protocol_versions(uint32_t *out6) {
  if (!out6) {
    return 0;
  }
  constexpr uint32_t versions[] = {
      NB_FRAME_VERSION,           NB_SIDECAR_VERSION, NB_EVENT_RING_VERSION,
      NB_DISPATCH_LEDGER_VERSION, NB_AX_VERSION,      NB_WIRE_ABI_VERSION,
  };
  static_assert(sizeof(versions) == NB_PROTO_VERSION_COUNT * sizeof(*out6));
  std::memcpy(out6, versions, sizeof(versions));
  return 1;
}

extern "C" uint64_t nb_android_spike_u64_roundtrip(uint64_t x) { return x; }

// Android Group 2 shell capabilities (`docs/phase4-spec.md` §1.3): touch-first with a soft
// keyboard and insets; external keyboards use Ctrl as the primary modifier.
extern "C" uint32_t nb_host_shell_caps(int64_t app_handle) {
  (void)app_handle;
  return NB_SHELLCAP_TOUCH_DIRECT | NB_SHELLCAP_SOFT_KEYBOARD | NB_SHELLCAP_SAFE_AREA_INSETS |
         NB_SHELLCAP_SYNC_CLIPBOARD | NB_SHELLCAP_RELIABLE_AX_DETECTION;
}

extern "C" uint32_t nb_host_primary_mod(int64_t app_handle) {
  (void)app_handle;
  return NB_MOD_CTRL;
}

extern "C" int32_t nb_android_spike_host_submit(int32_t frame_index, const uint8_t *base_bytes,
                                                int32_t base_len, const uint8_t *sidecar_bytes,
                                                int32_t sidecar_len) {
  (void)sidecar_bytes;
  (void)sidecar_len;
  std::vector<uint8_t> rgba;
  nb_android::RenderStats stats;
  const int32_t status = nb_android::vk_render_packet(base_bytes, base_len, true, rgba, stats);
  if (frame_index >= 0 && frame_index < NB_ANDROID_WB_TRACKED_FRAMES) {
    HostFrame &frame = g_frames[frame_index];
    frame.status = status;
    frame.render = stats;
    frame.rgba_fnv = rgba.empty() ? 0 : fnv1a64(rgba.data(), rgba.size());
  }
  return status;
}

extern "C" int32_t nb_android_spike_selftest(char *out, size_t out_cap) {
  static std::once_flag once;
  static std::string summary;
  static int32_t code = 1;
  std::call_once(once, [] { code = run_selftest(summary); });
  if (out && out_cap > 0) {
    std::snprintf(out, out_cap, "%s", summary.c_str());
  }
  return code;
}
