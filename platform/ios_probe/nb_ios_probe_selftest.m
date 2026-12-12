// iOS-P1 probe host core (`docs/phase4-spec.md` §2.3 & §6.2 P-IOS-1). Zero UIKit: only Foundation,
// Metal and the Apple-shared `platform/apple/native/` C ABI; UIKit lives in nb_ios_probe_app.m and
// nb_ios_probe_hooks_ios.m. The same sources also build as the Mac Catalyst host smoke.

#import "platform/ios_probe/nb_ios_probe.h"
#import "platform/apple/native/nb_apple_internal.h"
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define NB_PROBE_MAX_FRAMES 8

// Installed for one synchronous run of the scalar-only MoonBit probe.
static int32_t (^g_present)(const uint8_t *, int32_t, const uint8_t *, int32_t);
static int64_t g_target = 0;
static int64_t g_gate_app = 0;  // non-zero: exercise the GPU gate on frame 1 while shapes are live
static int32_t g_gate_blocked = -1;
static int32_t g_submit_codes[NB_PROBE_MAX_FRAMES];
static NSData *g_base[NB_PROBE_MAX_FRAMES];
static NSData *g_side[NB_PROBE_MAX_FRAMES];

static void nb_probe_moonbit_init_once(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    moonbit_init();
  });
}

static void nb_probe_reset_frames(void) {
  for (int i = 0; i < NB_PROBE_MAX_FRAMES; i++) {
    g_submit_codes[i] = -1;
    g_base[i] = nil;
    g_side[i] = nil;
  }
}

int32_t nb_ios_probe_host_submit(
    int32_t frame_index,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len) {
  if (g_present) {
    return g_present(base_bytes, base_len, sidecar_bytes, sidecar_len);
  }
  int32_t code = NB_SUBMIT_RETRY;
  if (g_target != 0) {
    if (frame_index == 1 && g_gate_app != 0) {
      // Background gate: a blocked submit must RETRY without touching the GPU; the re-enabled
      // submit below is the one MoonBit sees.
      nb_apple_app_set_gpu_submission_allowed(g_gate_app, 0);
      g_gate_blocked =
          nb_host_offscreen_submit_ext(g_target, base_bytes, base_len, sidecar_bytes, sidecar_len);
      nb_apple_app_set_gpu_submission_allowed(g_gate_app, 1);
    }
    code = nb_host_offscreen_submit_ext(g_target, base_bytes, base_len, sidecar_bytes, sidecar_len);
  }
  if (frame_index >= 0 && frame_index < NB_PROBE_MAX_FRAMES) {
    g_submit_codes[frame_index] = code;
    g_base[frame_index] = [NSData dataWithBytes:base_bytes length:(NSUInteger)base_len];
    g_side[frame_index] = [NSData dataWithBytes:sidecar_bytes length:(NSUInteger)sidecar_len];
  }
  return code;
}

int nb_ios_probe_selftest_requested(int argc, char **argv) {
  for (int i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--selftest") == 0) {
      return 1;
    }
  }
  const char *env = getenv("NB_IOS_PROBE_SELFTEST");
  if (env == NULL) {
    env = getenv("SIMCTL_CHILD_NB_IOS_PROBE_SELFTEST");
  }
  return (env != NULL && strcmp(env, "1") == 0) ? 1 : 0;
}

static int32_t nb_probe_px(float pt, float scale) {
  return (int32_t)(pt * scale);
}

int32_t nb_ios_probe_present(
    int64_t app_handle, CAMetalLayer *layer, float w_pt, float h_pt, float scale) {
  if (!NSThread.isMainThread || g_present || g_target || !app_handle || !layer ||
      !nb_apple_app_gpu_submission_allowed(app_handle)) {
    return -1;
  }
  NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
  int32_t w = nb_probe_px(w_pt, scale), h = nb_probe_px(h_pt, scale);
  if (app.device == nil || w <= 0 || h <= 0) return -1;
  nb_probe_moonbit_init_once();
  layer.device = app.device;
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  layer.framebufferOnly = YES;
  layer.contentsScale = scale;
  layer.drawableSize = CGSizeMake(w, h);
  uint32_t caps = nb_host_app_caps(app_handle);
  g_present = ^int32_t(const uint8_t *base, int32_t len, const uint8_t *extra, int32_t extra_len) {
    @autoreleasepool {
      int32_t check = nb_metal_precheck_window_packet_ext(
          base, len, extra, extra_len, caps, w, h, scale);
      if (check != NB_SUBMIT_ACCEPTED) return check;
      id<CAMetalDrawable> drawable = [layer nextDrawable];
      id<MTLTexture> texture = drawable.texture;
      if (!texture) return NB_SUBMIT_RETRY;
      return nb_metal_submit_ext_to_texture(
          app, app.mainDomain, texture, drawable, (int32_t)texture.width, (int32_t)texture.height,
          scale, NO, base, len, extra, extra_len, nil, nil);
    }
  };
  int32_t status = nb_ios_probe_run_workbench(app_handle, w_pt, h_pt, scale, nb_host_now_ns());
  g_present = nil;
  return status;
}

typedef struct {
  NbFrameHeader hdr;
  uint32_t side_magic;
  uint16_t side_version;
  BOOL ok;
} NbProbeFrameInfo;

static NbProbeFrameInfo nb_probe_parse_frame(int idx) {
  NbProbeFrameInfo info;
  memset(&info, 0, sizeof(info));
  NSData *base = g_base[idx];
  if (base == nil || base.length < sizeof(NbFrameHeader)) {
    return info;
  }
  memcpy(&info.hdr, base.bytes, sizeof(NbFrameHeader));
  NSData *side = g_side[idx];
  if (side.length >= 8) {
    memcpy(&info.side_magic, side.bytes, 4);
    memcpy(&info.side_version, (const uint8_t *)side.bytes + 4, 2);
  }
  info.ok = info.hdr.magic == NB_FRAME_MAGIC && info.hdr.version == NB_FRAME_VERSION &&
            info.hdr.total_bytes == (uint32_t)base.length && info.hdr.quad_count > 0 &&
            (side.length == 0 ||
             (info.side_magic == NB_SIDECAR_MAGIC && info.side_version == NB_SIDECAR_VERSION));
  return info;
}

static uint64_t nb_probe_fnv1a(const uint8_t *bytes, size_t n) {
  uint64_t h = 0xcbf29ce484222325ULL;
  for (size_t i = 0; i < n; i++) {
    h = (h ^ bytes[i]) * 0x100000001b3ULL;
  }
  return h;
}

#if TARGET_OS_IPHONE
// Rasterize `arrow.up` through the platform hook exactly like the atlas does (zeroed RGBA8
// premultiplied-last sRGB bitmap, row 0 = top, aspect-fit dst rect) and return the row with the
// widest ink span; the arrowhead must land in the top half or the UIKit CTM flip is wrong.
static int32_t nb_probe_sf_symbol_widest_row(int32_t *out_ink) {
  const int32_t dim = 64;
  double w_pt = 0.0;
  double h_pt = 0.0;
  if (!nb_apple_measure_sf_symbol(@"arrow.up", 48.0f, 2, &w_pt, &h_pt) || w_pt <= 0.0 ||
      h_pt <= 0.0) {
    return -1;
  }
  uint8_t *buf = (uint8_t *)calloc((size_t)dim * (size_t)dim, 4U);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef cg = CGBitmapContextCreate(
      buf, (size_t)dim, (size_t)dim, 8, (size_t)dim * 4U, cs,
      (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big));
  CGColorSpaceRelease(cs);
  if (buf == NULL || cg == NULL) {
    free(buf);
    if (cg != NULL) {
      CGContextRelease(cg);
    }
    return -1;
  }
  double fit = fmin((double)dim / w_pt, (double)dim / h_pt);
  CGRect dst = CGRectMake(((double)dim - w_pt * fit) * 0.5, ((double)dim - h_pt * fit) * 0.5,
                          w_pt * fit, h_pt * fit);
  BOOL drawn = nb_apple_rasterize_sf_symbol_rgba(@"arrow.up", 48.0f, 2, cg, dst);
  CGContextRelease(cg);
  int32_t widest_row = -1;
  int32_t widest = 0;
  int32_t ink = 0;
  for (int32_t y = 0; drawn && y < dim; y++) {
    int32_t lo = dim;
    int32_t hi = -1;
    for (int32_t x = 0; x < dim; x++) {
      if (buf[((size_t)y * (size_t)dim + (size_t)x) * 4U + 3U] > 127U) {
        ink++;
        lo = x < lo ? x : lo;
        hi = x;
      }
    }
    if (hi - lo + 1 > widest) {
      widest = hi - lo + 1;
      widest_row = y;
    }
  }
  free(buf);
  *out_ink = ink;
  return drawn ? widest_row : -1;
}
#endif

static BOOL nb_probe_wait_in_flight_zero(int64_t app) {
  for (int spin = 0; spin < 5000; spin++) {
    if (nb_apple_app_in_flight_cb_count(app) == 0) {
      return YES;
    }
    usleep(1000);
  }
  return NO;
}

#define NB_PROBE_FAIL(...)                                  \
  do {                                                      \
    printf("IOS_PROBE_SELFTEST_FAIL " __VA_ARGS__);         \
    printf("\n");                                           \
    fflush(stdout);                                         \
    if (g_target != 0) {                                    \
      nb_host_offscreen_destroy(g_target);                  \
      g_target = 0;                                         \
    }                                                       \
    if (app != 0) {                                         \
      nb_host_app_destroy(app);                             \
    }                                                       \
    return 1;                                               \
  } while (0)

int nb_ios_probe_selftest_main(void) {
  @autoreleasepool {
    int64_t app = 0;
#if TARGET_OS_SIMULATOR
    const char *platform = "iossimulator";
#elif TARGET_OS_MACCATALYST
    const char *platform = "maccatalyst-host-smoke";
#elif TARGET_OS_IPHONE
    const char *platform = "ios";
#else
    const char *platform = "macos-host-smoke";
#endif

    // (1) MoonBit runtime + ABI + wire-protocol handshake.
    nb_probe_moonbit_init_once();
    int32_t abi = nb_ios_probe_abi_version();
    if (abi != NB_IOS_PROBE_ABI_VERSION) {
      NB_PROBE_FAIL("stage=abi got=%d", abi);
    }
    uint32_t versions[6] = {0};
    if (nb_host_protocol_versions(versions) != 1) {
      NB_PROBE_FAIL("stage=protocol_versions");
    }
    for (int i = 0; i < 6; i++) {
      if (versions[i] != 1U) {
        NB_PROBE_FAIL("stage=protocol_versions idx=%d got=%u", i, versions[i]);
      }
    }

    // (2) Metal device (honest nil report on virtualized runners) + Apple-shared app context.
    // NB_IOS_PROBE_FORCE_NO_METAL=1 (test only) drives the nil-device branch on a Metal machine:
    // no offscreen target, so every submit is RETRY. The shared context itself still has a device.
    const char *force_env = getenv("NB_IOS_PROBE_FORCE_NO_METAL");
    BOOL force_no_metal = force_env != NULL && strcmp(force_env, "1") == 0;
    id<MTLDevice> device = force_no_metal ? nil : MTLCreateSystemDefaultDevice();
    NSString *device_name =
        device != nil ? [device.name stringByReplacingOccurrencesOfString:@" " withString:@"_"]
                      : (force_no_metal ? @"nil(forced)" : @"nil");
    printf("IOS_PROBE_INFO platform=%s METAL_DEVICE=%s\n", platform, device_name.UTF8String);
    fflush(stdout);
    app = nb_host_app_create();
    if (app == 0) {
      NB_PROBE_FAIL("stage=app_create");
    }
    int32_t metal = force_no_metal ? 0 : nb_host_app_metal_available(app);
    uint32_t shell_caps = nb_host_shell_caps(app);
    uint32_t primary_mod = nb_host_primary_mod(app);

    // (3) CoreText paragraph through the shared shaper (no MoonBit involved).
    static const uint16_t kText[] = {
        'N', 'a', 't', 'i', 'v', 'e', 'B', 'i', 't', ' ', 'i', 'O', 'S', ' ',
        0x4E2D, 0x6587, ' ', 0xD83D, 0xDE80};
    const int32_t text_len = (int32_t)(sizeof(kText) / sizeof(kText[0]));
    uint32_t meta[4] = {0};
    float size2[2] = {0.0f, 0.0f};
    uint32_t sid = nb_host_shape_paragraph(app, kText, text_len, 15.0f, 80.0f, meta, size2);
    if (sid == 0U || meta[2] < 2U || size2[0] <= 0.0f || size2[1] <= 0.0f) {
      NB_PROBE_FAIL("stage=coretext sid=%u lines=%u w=%.1f h=%.1f", sid, meta[2], size2[0], size2[1]);
    }
    uint32_t coretext_lines = meta[2];
    nb_host_release_shape(app, sid);

    // (4) Real WorkbenchApp frames from MoonBit -> nb_ios_probe_host_submit -> offscreen submit_ext.
    // iPad Pro 11" landscape: wide enough that the desktop workbench keeps its title-bar SF Symbol
    // (NBEX icon quad) on screen; at phone width that flex spacer collapses to 0.
    const float w_pt = 1194.0f;
    const float h_pt = 834.0f;
    const float scale = 2.0f;
    const int32_t w_px = nb_probe_px(w_pt, scale);
    const int32_t h_px = nb_probe_px(h_pt, scale);
    nb_probe_reset_frames();
    if (metal == 1) {
      g_target = nb_host_offscreen_create(app, w_px, h_px);
      if (g_target == 0) {
        NB_PROBE_FAIL("stage=offscreen_create metal=1");
      }
      g_gate_app = app;
      g_gate_blocked = -1;
    }
    uint64_t t0 = nb_host_now_ns();
    int32_t status = nb_ios_probe_run_workbench(app, w_pt, h_pt, scale, t0);
    double run_ms = (double)(nb_host_now_ns() - t0) / 1e6;
    g_gate_app = 0;
    int32_t submitted = nb_ios_probe_stat(NB_IOS_PROBE_STAT_FRAMES_SUBMITTED);
    int32_t accepted = nb_ios_probe_stat(NB_IOS_PROBE_STAT_FRAMES_ACCEPTED);
    int32_t shapes = nb_ios_probe_stat(NB_IOS_PROBE_STAT_SHAPES);
    int32_t icons = nb_ios_probe_stat(NB_IOS_PROBE_STAT_ICONS);
    int32_t dark_after = nb_ios_probe_stat(NB_IOS_PROBE_STAT_DARK_AFTER);
    int32_t total_rows = nb_ios_probe_stat(NB_IOS_PROBE_STAT_TOTAL_ROWS);
    uint32_t rt_caps = (uint32_t)nb_ios_probe_stat(NB_IOS_PROBE_STAT_EFFECTIVE_CAPS);
    uint32_t rt_shell = (uint32_t)nb_ios_probe_stat(NB_IOS_PROBE_STAT_SHELL_CAPS);
    uint32_t rt_mod = (uint32_t)nb_ios_probe_stat(NB_IOS_PROBE_STAT_PRIMARY_MOD);
    if (rt_shell != shell_caps || rt_mod != primary_mod || primary_mod != NB_MOD_META ||
        (metal == 1 && rt_caps != nb_host_app_caps(app))) {
      NB_PROBE_FAIL("stage=caps_negotiation rt_caps=0x%X host_caps=0x%X rt_shell=0x%X "
                    "rt_mod=0x%X", rt_caps, nb_host_app_caps(app), rt_shell, rt_mod);
    }
    if (status < 0 || submitted < 1 || submitted > NB_PROBE_MAX_FRAMES) {
      NB_PROBE_FAIL("stage=workbench status=%d submitted=%d", status, submitted);
    }
    NbProbeFrameInfo f0 = nb_probe_parse_frame(0);
    NbProbeFrameInfo fl = nb_probe_parse_frame(submitted - 1);
    if (!f0.ok || !fl.ok || f0.hdr.viewport_w_px != (uint32_t)w_px ||
        f0.hdr.viewport_h_px != (uint32_t)h_px) {
      NB_PROBE_FAIL("stage=nbfp magic=0x%08X version=%u viewport=%ux%u quads=%u",
                    f0.hdr.magic, f0.hdr.version, f0.hdr.viewport_w_px, f0.hdr.viewport_h_px,
                    f0.hdr.quad_count);
    }
    if (shapes < 1 || dark_after != 0) {
      NB_PROBE_FAIL("stage=workbench_state shapes=%d dark_after=%d", shapes, dark_after);
    }
#if TARGET_OS_IPHONE
    // SF Symbol hooks (`UIImage systemImageNamed:`): the workbench's `sparkles` icon must resolve,
    // and a rasterized `arrow.up` must come out upright.
    int32_t sf_ink = 0;
    int32_t sf_widest_row = nb_probe_sf_symbol_widest_row(&sf_ink);
    // Without Metal pipelines render caps are 0, so the runtime never asks for icons.
    if ((metal == 1 && icons < 1) || sf_widest_row < 0 || sf_widest_row >= 32 || sf_ink < 64) {
      NB_PROBE_FAIL("stage=sf_symbol icons=%d arrow_widest_row=%d arrow_ink=%d", icons,
                    sf_widest_row, sf_ink);
    }
    // With NB_CAP_R8_ICON_ATLAS negotiated, the title-bar SF Symbol must travel as an NBEX quad.
    if (metal == 1 && g_side[submitted - 1].length == 0) {
      NB_PROBE_FAIL("stage=nbex sidecar_bytes=0 rt_caps=0x%X", rt_caps);
    }
    char sf_info[64];
    snprintf(sf_info, sizeof(sf_info), "upright(widest_row=%d/64,ink=%d)", sf_widest_row, sf_ink);
#else
    const char *sf_info = "stub";
#endif

    char gpu[256];
    if (metal == 1) {
      // Both frames must be Accepted by the shared Metal renderer and actually draw pixels.
      if (status != 0 || accepted != submitted) {
        NB_PROBE_FAIL("stage=submit status=%d accepted=%d submitted=%d last=%d", status, accepted,
                      submitted, nb_ios_probe_stat(NB_IOS_PROBE_STAT_LAST_RESULT));
      }
      int32_t cap = w_px * h_px * 4;
      uint8_t *rgba = (uint8_t *)malloc((size_t)cap);
      if (rgba == NULL || nb_host_offscreen_read_rgba(g_target, rgba, cap) != cap) {
        free(rgba);
        NB_PROBE_FAIL("stage=readback");
      }
      const uint8_t *ref = rgba + ((size_t)(h_px - 1) * (size_t)w_px + (size_t)(w_px - 1)) * 4U;
      int32_t ink = 0;
      for (int32_t i = 0; i < w_px * h_px; i++) {
        const uint8_t *p = rgba + (size_t)i * 4U;
        if (abs((int)p[0] - (int)ref[0]) + abs((int)p[1] - (int)ref[1]) +
                abs((int)p[2] - (int)ref[2]) >
            24) {
          ink++;
        }
      }
      uint64_t fnv = nb_probe_fnv1a(rgba, (size_t)cap);
      free(rgba);
      if (ink < 1000) {
        NB_PROBE_FAIL("stage=pixels ink=%d", ink);
      }
      const char *snap = getenv("NB_IOS_PROBE_SNAPSHOT");
      if (snap != NULL && snap[0] != '\0' &&
          nb_host_offscreen_save_png(g_target, (const uint8_t *)snap, (int32_t)strlen(snap)) != 1) {
        NB_PROBE_FAIL("stage=snapshot path=%s", snap);
      }

      // Background GPU gate (exercised on frame 1 inside nb_ios_probe_host_submit): the blocked
      // submit must RETRY, the re-enabled one must be Accepted, and in-flight CBs must drain.
      int32_t resumed = submitted > 1 ? g_submit_codes[1] : -1;
      BOOL drained = nb_probe_wait_in_flight_zero(app);
      if (g_gate_blocked != NB_SUBMIT_RETRY || resumed != NB_SUBMIT_ACCEPTED || !drained) {
        NB_PROBE_FAIL("stage=gpu_gate blocked=%d resumed=%d drained=%d", g_gate_blocked, resumed,
                      (int)drained);
      }
      snprintf(gpu, sizeof(gpu),
               "offscreen=%dx%d ink=%d rgba_fnv=%016llx gate_blocked=RETRY gate_resumed=ACCEPTED "
               "in_flight=0",
               w_px, h_px, ink, (unsigned long long)fnv);
    } else {
      snprintf(gpu, sizeof(gpu), "offscreen=skipped(METAL_DEVICE=nil) last_submit=%d",
               nb_ios_probe_stat(NB_IOS_PROBE_STAT_LAST_RESULT));
    }

    if (g_target != 0) {
      nb_host_offscreen_destroy(g_target);
      g_target = 0;
    }
#if TARGET_OS_MACCATALYST
    if (metal == 1) {
      CAMetalLayer *layer = [CAMetalLayer layer];
      nb_apple_app_set_gpu_submission_allowed(app, 0);
      int32_t blocked = nb_ios_probe_present(app, layer, 390, 664, 2);
      nb_apple_app_set_gpu_submission_allowed(app, 1);
      int32_t direct = nb_ios_probe_present(app, layer, 390, 664, 2);
      int32_t frames = nb_ios_probe_stat(NB_IOS_PROBE_STAT_FRAMES_ACCEPTED);
      if (blocked == 0 || direct != 0 || frames != 2 || !nb_probe_wait_in_flight_zero(app)) {
        NB_PROBE_FAIL("stage=drawable blocked=%d status=%d frames=%d", blocked, direct, frames);
      }
      printf("IOS_PROBE_DRAWABLE_OK accepted=%d in_flight=0\n", frames);
    }
#endif
    nb_host_app_destroy(app);

    printf(
        "IOS_PROBE_SELFTEST_OK platform=%s METAL_DEVICE=%s metal_available=%d abi=%d "
        "proto=%u,%u,%u,%u,%u,%u render_caps=0x%X shell_caps=0x%03X primary_mod=0x%X "
        "coretext_lines=%u "
        "frames=%d accepted=%d nbfp_bytes=%u quads=%u cmds=%u nbex_bytes=%lu shapes=%d "
        "sf_symbols=%d sf_raster=%s rows=%d dark_after=%d moonbit_ms=%.2f %s\n",
        platform, device_name.UTF8String, metal, abi, versions[0], versions[1], versions[2],
        versions[3], versions[4], versions[5], rt_caps, shell_caps, primary_mod, coretext_lines,
        submitted,
        accepted, f0.hdr.total_bytes, f0.hdr.quad_count, f0.hdr.cmd_count,
        (unsigned long)g_side[submitted - 1].length, shapes, icons, sf_info, total_rows, dark_after, run_ms,
        gpu);
    fflush(stdout);
    return 0;
  }
}
