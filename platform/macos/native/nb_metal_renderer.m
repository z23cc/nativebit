#import "nb_internal.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

static NSString *const kNbMetalShaders = @R"(
#include <metal_stdlib>
using namespace metal;

struct NbQuad {
  float x;
  float y;
  float w;
  float h;
  float r_tl;
  float r_tr;
  float r_br;
  float r_bl;
  uint fill_rgba;
  uint border_rgba;
  float border_width;
  float shadow_blur;
  uint shadow_rgba;
  float shadow_offset_y;
  float shadow_offset_x;
  uint reserved;
};

struct NbGlyphInstance {
  float x;
  float y;
  float w;
  float h;
  float u0;
  float v0;
  float u1;
  float v1;
  uint color_rgba;
  float opacity;
  uint is_color;
  uint page_index;
};

inline float srgb_ch_to_linear(float c) {
  return (c <= 0.04045f) ? (c / 12.92f) : pow((c + 0.055f) / 1.055f, 2.4f);
}

inline float3 srgb_to_linear(float3 c) {
  return float3(srgb_ch_to_linear(c.r), srgb_ch_to_linear(c.g), srgb_ch_to_linear(c.b));
}

inline float4 unpack_rgba8(uint packed) {
  return float4(
    float(packed & 0xFFu) / 255.0f,
    float((packed >> 8) & 0xFFu) / 255.0f,
    float((packed >> 16) & 0xFFu) / 255.0f,
    float((packed >> 24) & 0xFFu) / 255.0f
  );
}

inline float sd_rounded_box(float2 p, float2 b, float4 r_tl_tr_br_bl) {
  // Select corner radius by quadrant in Y-down coordinates:
  // p.x < 0 -> left (tl/bl), p.x >= 0 -> right (tr/br)
  // p.y < 0 -> top  (tl/tr), p.y >= 0 -> bottom (bl/br)
  float2 rx = (p.x > 0.0f) ? float2(r_tl_tr_br_bl.y, r_tl_tr_br_bl.z)
                           : float2(r_tl_tr_br_bl.x, r_tl_tr_br_bl.w);
  float r = (p.y > 0.0f) ? rx.y : rx.x;
  r = clamp(r, 0.0f, min(b.x, b.y));
  float2 q = abs(p) - b + r;
  return min(max(q.x, q.y), 0.0f) + length(max(q, 0.0f)) - r;
}

// Abramowitz & Stegun erf approximation (max abs error < 1.5e-7)
inline float nb_erf(float x) {
  float s = (x < 0.0f) ? -1.0f : 1.0f;
  float ax = abs(x);
  float t = 1.0f / (1.0f + 0.3275911f * ax);
  float y = 1.0f - (((((1.061405429f * t - 1.453152027f) * t) + 1.421413741f) * t
                     - 0.284496736f) * t + 0.254829592f) * t * exp(-ax * ax);
  return s * y;
}

struct QuadVarying {
  float4 position [[position]];
  float2 px_pos;
  uint instance_id [[flat]];
};

vertex QuadVarying nb_quad_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const NbQuad *quads [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]]) {
  NbQuad q = quads[iid];
  QuadVarying out;
  out.instance_id = iid;
  if (!(q.w > 0.0f && q.h > 0.0f)) {
    out.position = float4(-2.0f, -2.0f, 0.0f, 1.0f);
    out.px_pos = float2(0.0f);
    return out;
  }
  float2 body_min = float2(q.x - 1.0f, q.y - 1.0f);
  float2 body_max = float2(q.x + q.w + 1.0f, q.y + q.h + 1.0f);
  float2 box_min = body_min;
  float2 box_max = body_max;
  uint sh_a = (q.shadow_rgba >> 24) & 0xFFu;
  if (sh_a > 0u) {
    float pad = (q.shadow_blur > 0.0f) ? (ceil(3.0f * q.shadow_blur) + 1.0f) : 1.0f;
    float2 sh_min = float2(q.x + q.shadow_offset_x - pad, q.y + q.shadow_offset_y - pad);
    float2 sh_max = float2(q.x + q.w + q.shadow_offset_x + pad, q.y + q.h + q.shadow_offset_y + pad);
    box_min = min(body_min, sh_min);
    box_max = max(body_max, sh_max);
  }
  float2 corner = float2((vid & 1u) ? box_max.x : box_min.x,
                         (vid & 2u) ? box_max.y : box_min.y);
  float2 ndc = float2((corner.x / viewport.x) * 2.0f - 1.0f,
                      1.0f - (corner.y / viewport.y) * 2.0f);
  out.position = float4(ndc, 0.0f, 1.0f);
  out.px_pos = corner;
  return out;
}

fragment float4 nb_quad_fragment(
    QuadVarying in [[stage_in]],
    device const NbQuad *quads [[buffer(0)]]) {
  NbQuad q = quads[in.instance_id];
  if (!(q.w > 0.0f && q.h > 0.0f)) {
    discard_fragment();
  }
  float2 half_size = float2(q.w, q.h) * 0.5f;
  float2 center = float2(q.x, q.y) + half_size;
  float4 radii = float4(q.r_tl, q.r_tr, q.r_br, q.r_bl);

  float sd_body = sd_rounded_box(in.px_pos - center, half_size, radii);
  float body_cov = clamp(0.5f - sd_body, 0.0f, 1.0f);

  float bw = max(0.0f, q.border_width);
  float inner_cov = (bw > 0.0f) ? clamp(0.5f - (sd_body + bw), 0.0f, 1.0f) : body_cov;
  float border_cov = max(0.0f, body_cov - inner_cov);

  float4 fill = unpack_rgba8(q.fill_rgba);
  float4 border = unpack_rgba8(q.border_rgba);
  float fill_a = fill.a * inner_cov;
  float border_a = border.a * border_cov;

  float3 out_rgb = srgb_to_linear(fill.rgb) * fill_a + srgb_to_linear(border.rgb) * border_a;
  float out_a = fill_a + border_a;

  float4 shadow = unpack_rgba8(q.shadow_rgba);
  if (shadow.a > 0.0f && body_cov < 1.0f) {
    float2 sh_center = center + float2(q.shadow_offset_x, q.shadow_offset_y);
    float sd_sh = sd_rounded_box(in.px_pos - sh_center, half_size, radii);
    float sh_cov = 0.0f;
    if (q.shadow_blur <= 0.0f) {
      // Explicit sharp-shadow branch: NEVER call smoothstep(0.0, 0.0, sd) (MSL UB).
      sh_cov = 1.0f - smoothstep(-0.5f, 0.5f, sd_sh);
    } else {
      // Half-plane Gaussian CDF aligned with 3.0*sigma support
      float z = sd_sh / (1.41421356f * q.shadow_blur);
      sh_cov = clamp(0.5f * (1.0f - nb_erf(z)), 0.0f, 1.0f);
    }
    // Geometric cutout (1 - body_cov): zero shadow bleed through transparent/semi-transparent body
    float sh_out_a = shadow.a * sh_cov * (1.0f - body_cov);
    out_rgb += srgb_to_linear(shadow.rgb) * sh_out_a;
    out_a += sh_out_a;
  }

  return float4(out_rgb, out_a);
}

struct GlyphVarying {
  float4 position [[position]];
  float2 uv;
  float4 color_srgb [[flat]];
  float opacity [[flat]];
  uint is_color [[flat]];
};

vertex GlyphVarying nb_glyph_vertex(
    uint vid [[vertex_id]],
    uint iid [[instance_id]],
    device const NbGlyphInstance *glyphs [[buffer(0)]],
    constant float2 &viewport [[buffer(1)]]) {
  NbGlyphInstance g = glyphs[iid];
  float2 pos = float2((vid & 1u) ? (g.x + g.w) : g.x,
                      (vid & 2u) ? (g.y + g.h) : g.y);
  float2 uv = float2((vid & 1u) ? g.u1 : g.u0,
                     (vid & 2u) ? g.v1 : g.v0);
  float2 ndc = float2((pos.x / viewport.x) * 2.0f - 1.0f,
                      1.0f - (pos.y / viewport.y) * 2.0f);
  GlyphVarying out;
  out.position = float4(ndc, 0.0f, 1.0f);
  out.uv = uv;
  out.color_srgb = unpack_rgba8(g.color_rgba);
  out.opacity = g.opacity;
  out.is_color = g.is_color;
  return out;
}

fragment float4 nb_glyph_fragment(
    GlyphVarying in [[stage_in]],
    texture2d<float> atlasTex [[texture(0)]],
    sampler atlasSampler [[sampler(0)]]) {
  if (in.is_color == 0u) {
    // R8 monochrome coverage with foreground-luminance-adaptive stem darkening:
    // dark ink (fg_luma -> 0) lifts partial coverage via pow(cov, 0.46) so light-theme
    // stem weight matches both our dark-theme weight and native macOS AppKit; light ink stays gamma 1.0.
    float cov = atlasTex.sample(atlasSampler, in.uv).r;
    float3 lin_rgb = srgb_to_linear(in.color_srgb.rgb);
    float fg_luma = dot(lin_rgb, float3(0.2126f, 0.7152f, 0.0722f));
    float text_gamma = mix(0.46f, 1.0f, smoothstep(0.0f, 0.5f, fg_luma));
    float adj_cov = (cov > 0.0f && cov < 1.0f) ? pow(cov, text_gamma) : cov;
    float out_a = adj_cov * in.color_srgb.a * in.opacity;
    float3 out_rgb = lin_rgb * out_a;
    return float4(out_rgb, out_a);
  } else {
    // BGRA8 Color Emoji from CoreGraphics is sRGB-space premultiplied:
    // unpremultiply -> sRGB decode -> linear premultiply -> scale RGBA by node opacity
    float4 tex = atlasTex.sample(atlasSampler, in.uv);
    float a = tex.a;
    float3 srgb = (a > 1e-5f) ? clamp(tex.rgb / a, 0.0f, 1.0f) : float3(0.0f);
    float3 lin = srgb_to_linear(srgb);
    float out_a = a * in.opacity;
    return float4(lin * out_a, out_a);
  }
}
)";

static double nb_srgb_u8_to_linear(uint8_t ch) {
  double c = (double)ch / 255.0;
  return (c <= 0.04045) ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4);
}

static uint8_t nb_linear_to_srgb_u8(double lin) {
  if (!isfinite(lin) || lin <= 0.0) {
    return 0;
  }
  if (lin >= 1.0) {
    return 255;
  }
  double s = (lin <= 0.0031308) ? (12.92 * lin) : (1.055 * pow(lin, 1.0 / 2.4) - 0.055);
  long v = lround(s * 255.0);
  if (v < 0) v = 0;
  if (v > 255) v = 255;
  return (uint8_t)v;
}

static id<MTLBuffer> nb_ensure_shared_buffer(
    id<MTLDevice> device, id<MTLBuffer> existing, NSUInteger needed_bytes) {
  if (needed_bytes == 0) {
    needed_bytes = 256;
  }
  if (existing != nil && existing.length >= needed_bytes) {
    return existing;
  }
  NSUInteger alloc_size = 4096;
  while (alloc_size < needed_bytes) {
    if (alloc_size > (NSUIntegerMax / 2U)) {
      alloc_size = needed_bytes;
      break;
    }
    alloc_size *= 2;
  }
  return [device newBufferWithLength:alloc_size options:MTLResourceStorageModeShared];
}

BOOL nb_metal_init_pipelines(NbAppContext *app) {
  NSError *err = nil;
  id<MTLLibrary> lib = [app.device newLibraryWithSource:kNbMetalShaders options:nil error:&err];
  if (lib == nil) {
    return NO;
  }

  MTLRenderPipelineDescriptor *qdesc = [[MTLRenderPipelineDescriptor alloc] init];
  qdesc.vertexFunction = [lib newFunctionWithName:@"nb_quad_vertex"];
  qdesc.fragmentFunction = [lib newFunctionWithName:@"nb_quad_fragment"];
  qdesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  qdesc.colorAttachments[0].blendingEnabled = YES;
  qdesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
  qdesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  qdesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
  qdesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
  qdesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  qdesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
  app.quadPSO = [app.device newRenderPipelineStateWithDescriptor:qdesc error:&err];
  if (app.quadPSO == nil) {
    return NO;
  }

  MTLRenderPipelineDescriptor *gdesc = [[MTLRenderPipelineDescriptor alloc] init];
  gdesc.vertexFunction = [lib newFunctionWithName:@"nb_glyph_vertex"];
  gdesc.fragmentFunction = [lib newFunctionWithName:@"nb_glyph_fragment"];
  gdesc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm_sRGB;
  gdesc.colorAttachments[0].blendingEnabled = YES;
  gdesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
  gdesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  gdesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
  gdesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
  gdesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  gdesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
  app.glyphPSO = [app.device newRenderPipelineStateWithDescriptor:gdesc error:&err];
  if (app.glyphPSO == nil) {
    return NO;
  }

  MTLSamplerDescriptor *sdesc = [[MTLSamplerDescriptor alloc] init];
  sdesc.minFilter = MTLSamplerMinMagFilterNearest;
  sdesc.magFilter = MTLSamplerMinMagFilterNearest;
  sdesc.sAddressMode = MTLSamplerAddressModeClampToEdge;
  sdesc.tAddressMode = MTLSamplerAddressModeClampToEdge;
  app.glyphSampler = [app.device newSamplerStateWithDescriptor:sdesc];
  return (app.glyphSampler != nil);
}

typedef struct {
  int32_t glyph_start;
  int32_t glyph_count;
} NbCmdGlyphSpan;

typedef struct {
  int32_t x;
  int32_t y;
  int32_t w;
  int32_t h;
} NbClipRect;

static BOOL nb_validate_packet_v1(const uint8_t *bytes, int32_t len, NbFrameHeader *out_hdr) {
  if (bytes == NULL || len < (int32_t)sizeof(NbFrameHeader)) {
    return NO;
  }
  memcpy(out_hdr, bytes, sizeof(NbFrameHeader));
  if (out_hdr->magic != NB_FRAME_MAGIC || out_hdr->version != NB_FRAME_VERSION) {
    return NO;
  }
  // v1 allows only bit0 = FULL_CLEAR (bit1 = P3 is reserved 0 in Phase 1).
  if ((out_hdr->flags & ~1U) != 0U) {
    return NO;
  }
  if (!isfinite(out_hdr->scale_factor) || out_hdr->scale_factor <= 0.0f) {
    return NO;
  }
  if (out_hdr->cmd_offset != (uint32_t)sizeof(NbFrameHeader)) {
    return NO;
  }
  if (out_hdr->aux_offset != 0U || out_hdr->aux_bytes != 0U) {
    return NO;
  }
  for (size_t i = 0; i < sizeof(out_hdr->reserved); i++) {
    if (out_hdr->reserved[i] != 0) {
      return NO;
    }
  }
  uint64_t cmd_bytes = (uint64_t)out_hdr->cmd_count * sizeof(NbCmdWire);
  uint64_t expected_quad_offset = ((uint64_t)sizeof(NbFrameHeader) + cmd_bytes + 15ULL) & ~15ULL;
  uint64_t quad_bytes = (uint64_t)out_hdr->quad_count * sizeof(NbQuad);
  uint64_t expected_total = expected_quad_offset + quad_bytes;
  if ((uint64_t)out_hdr->quad_offset != expected_quad_offset ||
      (uint64_t)out_hdr->total_bytes != expected_total ||
      expected_total != (uint64_t)(uint32_t)len) {
    return NO;
  }

  // Phase A0 pure command-stream validation (zero mutation, zero allocation)
  const uint8_t *cmd_base = bytes + out_hdr->cmd_offset;
  int32_t clip_depth = 0;
  for (uint32_t ci = 0; ci < out_hdr->cmd_count; ci++) {
    NbCmdWire cmd;
    memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
    if (cmd.tag == NB_CMD_PUSH_CLIP) {
      if (cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U || clip_depth >= NB_MAX_CLIP_DEPTH) {
        return NO;
      }
      clip_depth++;
    } else if (cmd.tag == NB_CMD_POP_CLIP) {
      if (cmd.w1 != 0U || cmd.w2 != 0U || cmd.w3 != 0U || cmd.w4 != 0U ||
          cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U || clip_depth <= 0) {
        return NO;
      }
      clip_depth--;
    } else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
      if (cmd.w3 != 0U || cmd.w4 != 0U || cmd.w5 != 0U || cmd.w6 != 0U || cmd.w7 != 0U) {
        return NO;
      }
      uint64_t end_q = (uint64_t)cmd.w1 + (uint64_t)cmd.w2;
      if (end_q > (uint64_t)out_hdr->quad_count) {
        return NO;
      }
    } else if (cmd.tag == NB_CMD_DRAW_SHAPE) {
      // w7 high 16 bits are v1 flags (must be 0)
      if ((cmd.w7 >> 16) != 0U) {
        return NO;
      }
      float ox = 0.0f;
      float oy = 0.0f;
      memcpy(&ox, &cmd.w4, sizeof(float));
      memcpy(&oy, &cmd.w5, sizeof(float));
      if (!isfinite(ox) || !isfinite(oy)) {
        return NO;
      }
    } else {
      return NO;
    }
  }
  if (clip_depth != 0) {
    return NO;
  }

  // Validate v1 fixed quad.reserved == 0 (docs/phase1-spec.md §4.2 ③)
  const uint8_t *quad_base = bytes + out_hdr->quad_offset;
  for (uint32_t qi = 0; qi < out_hdr->quad_count; qi++) {
    uint32_t q_reserved = 0;
    memcpy(&q_reserved, quad_base + (size_t)qi * sizeof(NbQuad) + 60U, sizeof(uint32_t));
    if (q_reserved != 0U) {
      return NO;
    }
  }
  return YES;
}

int64_t nb_host_offscreen_create(int64_t app_handle, int32_t width_px, int32_t height_px) {
  if (app_handle == 0 || width_px <= 0 || height_px <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&app->_lock);
    BOOL ok = [app ensurePipelinesReady];
    os_unfair_lock_unlock(&app->_lock);
    if (!ok) {
      return 0;
    }

    MTLTextureDescriptor *tdesc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
                                     width:(NSUInteger)width_px
                                    height:(NSUInteger)height_px
                                 mipmapped:NO];
    tdesc.storageMode = MTLStorageModePrivate;
    tdesc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [app.device newTextureWithDescriptor:tdesc];
    if (tex == nil) {
      return 0;
    }

    NSUInteger row_bytes = (NSUInteger)width_px * 4U;
    id<MTLBuffer> rb = [app.device newBufferWithLength:(row_bytes * (NSUInteger)height_px)
                                               options:MTLResourceStorageModeShared];
    if (rb == nil) {
      return 0;
    }

    NbOffscreenTarget *t = [[NbOffscreenTarget alloc] init];
    t.app = app;
    t.colorTexture = tex;
    t.readbackBuffer = rb;
    t.widthPx = width_px;
    t.heightPx = height_px;
    return (int64_t)(uintptr_t)CFBridgingRetain(t);
  }
}

void nb_host_offscreen_destroy(int64_t target_handle) {
  if (target_handle == 0) {
    return;
  }
  @autoreleasepool {
    CFTypeRef ref = (CFTypeRef)(uintptr_t)target_handle;
    CFRelease(ref);
  }
}

static id<MTLTexture> nb_resolve_atlas_texture(
    NbAppContext *app,
    NSArray<NbAtlasPage *> *transientMonoPages,
    NSArray<NbAtlasPage *> *transientColorPages,
    BOOL is_color,
    int32_t page_index) {
  if (page_index < 0) {
    return nil;
  }
  int32_t max_pages = app.atlasMaxPages;
  if (page_index < max_pages) {
    NSArray<NbAtlasPage *> *pages = is_color ? app.colorPages : app.monoPages;
    if (page_index < (int32_t)pages.count) {
      return pages[(NSUInteger)page_index].texture;
    }
    return nil;
  }
  int32_t tidx = page_index - max_pages;
  NSArray<NbAtlasPage *> *tpages = is_color ? transientColorPages : transientMonoPages;
  if (tidx >= 0 && tidx < (int32_t)tpages.count) {
    return tpages[(NSUInteger)tidx].texture;
  }
  return nil;
}

int32_t nb_metal_precheck_window_packet(
    const uint8_t *packet_bytes,
    int32_t packet_len,
    int32_t expected_w_px,
    int32_t expected_h_px,
    float expected_scale) {
  NbFrameHeader hdr;
  if (!nb_validate_packet_v1(packet_bytes, packet_len, &hdr)) {
    return NB_SUBMIT_RETRY;
  }
  if (expected_w_px > 0 && expected_h_px > 0 &&
      (hdr.viewport_w_px != (uint32_t)expected_w_px ||
       hdr.viewport_h_px != (uint32_t)expected_h_px)) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (expected_scale > 0.0f && fabsf(hdr.scale_factor - expected_scale) > 1e-4f) {
    return NB_SUBMIT_NEED_FULL;
  }
  // Live swapchain drawables rotate across frames without previous-frame retention:
  // reject non-FULL_CLEAR packets before acquiring a drawable or upload slot.
  if ((hdr.flags & 1U) == 0U) {
    return NB_SUBMIT_NEED_FULL;
  }
  return NB_SUBMIT_ACCEPTED;
}

int32_t nb_metal_submit_to_texture(
    NbAppContext *app,
    id<MTLTexture> colorTexture,
    id<CAMetalDrawable> drawable,
    int32_t width_px,
    int32_t height_px,
    float expected_scale,
    BOOL present_with_transaction,
    const uint8_t *packet_bytes,
    int32_t packet_len,
    NbOffscreenTarget *offscreen_target) {
  if (app == nil || app.device == nil || app.commandQueue == nil ||
      colorTexture == nil || width_px <= 0 || height_px <= 0) {
    return NB_SUBMIT_RETRY;
  }

  NbFrameHeader hdr;
  if (!nb_validate_packet_v1(packet_bytes, packet_len, &hdr)) {
    return NB_SUBMIT_RETRY;
  }
  if (hdr.viewport_w_px != (uint32_t)width_px ||
      hdr.viewport_h_px != (uint32_t)height_px) {
    return NB_SUBMIT_NEED_FULL;
  }
  if (expected_scale > 0.0f && fabsf(hdr.scale_factor - expected_scale) > 1e-4f) {
    return NB_SUBMIT_NEED_FULL;
  }
  // Swapchain drawables have no previous-frame retention contract: disallow MTLLoadActionLoad.
  if (drawable != nil && (hdr.flags & 1U) == 0U) {
    return NB_SUBMIT_NEED_FULL;
  }

  float scale = hdr.scale_factor;

  // Acquire upload slot & execute transactional Phase A1 + Phase B command recording
  // under single serial host executor lock so glyphCache entries and GPU blit queue
  // order stay strictly atomic.
  os_unfair_lock_lock(&app->_lock);
  if (![app ensurePipelinesReady]) {
    os_unfair_lock_unlock(&app->_lock);
    return NB_SUBMIT_RETRY;
  }

    NbUploadSlot *slot = nil;
    for (NbUploadSlot *candidate in app.uploadRing) {
      if (!candidate.inUse) {
        slot = candidate;
        slot.inUse = YES;
        break;
      }
    }
    if (slot == nil) {
      os_unfair_lock_unlock(&app->_lock);
      return NB_SUBMIT_RETRY;
    }

    NSMutableSet<NbAtlasPage *> *pinnedPages = [NSMutableSet set];
    NSMutableArray<NSString *> *stagedKeys = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs = [NSMutableDictionary dictionary];
    NSMutableArray<NbAtlasPage *> *transientMonoPages = [NSMutableArray array];
    NSMutableArray<NbAtlasPage *> *transientColorPages = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSValue *> *transientGlyphCache = [NSMutableDictionary dictionary];
    NSMutableData *stagingData = [NSMutableData data];
    NbPendingBlit *pendingBlits = NULL;
    int32_t pendingBlitCount = 0;
    int32_t pendingBlitCap = 0;

    // Transactional atlas snapshot: if this submission aborts (e.g. in-flight contention Retry,
    // staging/buffer allocation failure, or cb == nil), persistent atlas cursors, page arrays,
    // evicted cache entries, and eviction counters roll back to exact pre-submission state.
    BOOL hasAtlasSnapshot = NO;
    NSUInteger savedMonoCount = 0;
    NSUInteger savedColorCount = 0;
    uint64_t savedUseSeq = 0;
    uint32_t savedEvictions = 0;
    NbAtlasPageState *savedMonoStates = NULL;
    NbAtlasPageState *savedColorStates = NULL;

    NbGlyphInstance *glyphs = NULL;
    int32_t glyphCount = 0;
    int32_t glyphCap = 0;

    NbCmdGlyphSpan *cmdSpans = NULL;
    id<MTLCommandBuffer> submittedCB = nil;
    int32_t abort_result = NB_SUBMIT_ACCEPTED;
    BOOL submitted = NO;
    const uint8_t *cmd_base = packet_bytes + hdr.cmd_offset;

    do {
      // Phase A0.5: pre-validate every DrawShape shape_id, fontEpoch, and line range BEFORE
      // rasterizing or mutating atlas cursors/evictions, so a rejected NeedReshape frame
      // can never waste atlas capacity or evict another window's hot glyphs.
      for (uint32_t ci = 0; ci < hdr.cmd_count; ci++) {
        NbCmdWire cmd;
        memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
        if (cmd.tag != NB_CMD_DRAW_SHAPE) {
          continue;
        }
        uint32_t shape_id = cmd.w1;
        uint32_t line_start = cmd.w2;
        uint32_t line_count = cmd.w3;
        NbHostShapedParagraph *para = app.shapeTable[@(shape_id)];
        if (para == nil || para.fontEpoch != app.fontEpoch) {
          abort_result = NB_SUBMIT_NEED_RESHAPE;
          break;
        }
        if (para.lineCount < 0 ||
            line_start > (uint32_t)para.lineCount ||
            line_count > (uint32_t)para.lineCount - line_start) {
          abort_result = NB_SUBMIT_RETRY;
          break;
        }
      }
      if (abort_result != NB_SUBMIT_ACCEPTED) {
        break;
      }

      if (hdr.cmd_count > 0) {
        cmdSpans = (NbCmdGlyphSpan *)calloc(hdr.cmd_count, sizeof(NbCmdGlyphSpan));
        if (cmdSpans == NULL) {
          abort_result = NB_SUBMIT_RETRY;
          break;
        }
      }

      // Capture persistent atlas page cursors & counters before Phase A1 can mutate them.
      savedMonoCount = app.monoPages.count;
      savedColorCount = app.colorPages.count;
      savedUseSeq = app.useSeq;
      savedEvictions = app.atlasEvictions;
      if (savedMonoCount > 0) {
        savedMonoStates = (NbAtlasPageState *)malloc(savedMonoCount * sizeof(NbAtlasPageState));
        if (savedMonoStates == NULL) {
          abort_result = NB_SUBMIT_RETRY;
          break;
        }
        for (NSUInteger pi = 0; pi < savedMonoCount; pi++) {
          NbAtlasPage *p = app.monoPages[pi];
          savedMonoStates[pi] = (NbAtlasPageState){
              p.cursorX, p.cursorY, p.shelfH, p.lastUsedSeq};
        }
      }
      if (savedColorCount > 0) {
        savedColorStates = (NbAtlasPageState *)malloc(savedColorCount * sizeof(NbAtlasPageState));
        if (savedColorStates == NULL) {
          abort_result = NB_SUBMIT_RETRY;
          break;
        }
        for (NSUInteger pi = 0; pi < savedColorCount; pi++) {
          NbAtlasPage *p = app.colorPages[pi];
          savedColorStates[pi] = (NbAtlasPageState){
              p.cursorX, p.cursorY, p.shelfH, p.lastUsedSeq};
        }
      }
      hasAtlasSnapshot = YES;

    // Phase A1: expand DrawShape lines into glyphs, rasterize & pin atlas pages
    for (uint32_t ci = 0; ci < hdr.cmd_count; ci++) {
      NbCmdWire cmd;
      memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
      if (cmd.tag != NB_CMD_DRAW_SHAPE) {
        continue;
      }
      uint32_t shape_id = cmd.w1;
      uint32_t line_start = cmd.w2;
      uint32_t line_count = cmd.w3;
      float origin_x_px = 0.0f;
      float origin_y_px = 0.0f;
      memcpy(&origin_x_px, &cmd.w4, sizeof(float));
      memcpy(&origin_y_px, &cmd.w5, sizeof(float));
      uint32_t color_rgba = cmd.w6;
      uint16_t op_u16 = (uint16_t)(cmd.w7 & 0xFFFFU);
      float node_opacity = (float)op_u16 / 65535.0f;

      NbHostShapedParagraph *para = app.shapeTable[@(shape_id)];
      if (para == nil || para.fontEpoch != app.fontEpoch) {
        abort_result = NB_SUBMIT_NEED_RESHAPE;
        break;
      }
      if (para.lineCount < 0 ||
          line_start > (uint32_t)para.lineCount ||
          line_count > (uint32_t)para.lineCount - line_start) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }

      int32_t span_start = glyphCount;
      uint32_t end_line = line_start + line_count;
      for (uint32_t li = line_start; li < end_line; li++) {
        const NbHostShapedLine *ln = &para.lines[li];
        if (ln->ct_line == NULL) {
          continue;
        }
        // Vertical baseline integer pixel snapping (spec §3.4)
        float baseline_y_px = roundf(origin_y_px + ln->baseline_y_pt * scale);
        CFArrayRef runs = CTLineGetGlyphRuns(ln->ct_line);
        CFIndex run_count = CFArrayGetCount(runs);
        for (CFIndex ri = 0; ri < run_count; ri++) {
          CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, ri);
          CFIndex rc = CTRunGetGlyphCount(run);
          if (rc <= 0) {
            continue;
          }
          CFDictionaryRef attrs = CTRunGetAttributes(run);
          CTFontRef run_font = (CTFontRef)CFDictionaryGetValue(attrs, kCTFontAttributeName);
          if (run_font == NULL) {
            continue;
          }
          CGGlyph *rg = (CGGlyph *)malloc((size_t)rc * sizeof(CGGlyph));
          CGPoint *rp = (CGPoint *)malloc((size_t)rc * sizeof(CGPoint));
          if (rg == NULL || rp == NULL) {
            free(rg);
            free(rp);
            abort_result = NB_SUBMIT_RETRY;
            break;
          }
          CTRunGetGlyphs(run, CFRangeMake(0, rc), rg);
          CTRunGetPositions(run, CFRangeMake(0, rc), rp);

          NSString *font_prefix = nb_font_cache_prefix(run_font, scale);
          for (CFIndex gi = 0; gi < rc; gi++) {
            NbCachedGlyph cg;
            if (!nb_atlas_lookup_or_rasterize(
                    app,
                    run_font,
                    font_prefix,
                    rg[gi],
                    scale,
                    stagingData,
                    &pendingBlits,
                    &pendingBlitCount,
                    &pendingBlitCap,
                    pinnedPages,
                    stagedKeys,
                    evictedGlyphs,
                    transientMonoPages,
                    transientColorPages,
                    transientGlyphCache,
                    &cg)) {
              abort_result = NB_SUBMIT_RETRY;
              break;
            }
            if (cg.tex_w <= 0 || cg.tex_h <= 0) {
              continue;
            }
            if (glyphCount >= glyphCap) {
              int32_t next_cap = (glyphCap == 0) ? 256 : (glyphCap * 2);
              NbGlyphInstance *grown = (NbGlyphInstance *)realloc(
                  glyphs, (size_t)next_cap * sizeof(NbGlyphInstance));
              if (grown == NULL) {
                abort_result = NB_SUBMIT_RETRY;
                break;
              }
              glyphs = grown;
              glyphCap = next_cap;
            }
            float gx = roundf(origin_x_px + (float)rp[gi].x * scale) + cg.bearing_x_px;
            // CoreText rp[gi].y is Y-up relative to baseline; subtract in Y-down screen coords
            // to preserve diacritics and vertical glyph offsets.
            float gy = roundf(baseline_y_px - (float)rp[gi].y * scale) - cg.bearing_y_px;
            float inv = 1.0f / (float)app.atlasDim;
            NbGlyphInstance inst;
            inst.x = gx;
            inst.y = gy;
            inst.w = cg.draw_w_px;
            inst.h = cg.draw_h_px;
            inst.u0 = (float)cg.tex_x * inv;
            inst.v0 = (float)cg.tex_y * inv;
            inst.u1 = (float)(cg.tex_x + cg.tex_w) * inv;
            inst.v1 = (float)(cg.tex_y + cg.tex_h) * inv;
            inst.color_rgba = color_rgba;
            inst.opacity = node_opacity;
            inst.is_color = cg.is_color ? 1U : 0U;
            inst.page_index = (uint32_t)cg.page_index;
            glyphs[glyphCount++] = inst;
          }
          free(rg);
          free(rp);
          if (abort_result != NB_SUBMIT_ACCEPTED) {
            break;
          }
        }
        if (abort_result != NB_SUBMIT_ACCEPTED) {
          break;
        }
      }
      if (abort_result != NB_SUBMIT_ACCEPTED) {
        break;
      }
      cmdSpans[ci].glyph_start = span_start;
      cmdSpans[ci].glyph_count = glyphCount - span_start;
    }

    if (abort_result != NB_SUBMIT_ACCEPTED) {
      break;
    }

    // Upload Quads, Glyphs, and Staging pixels into this slot's MTLBuffers
    if (hdr.quad_count > 0) {
      NSUInteger qbytes = (NSUInteger)hdr.quad_count * sizeof(NbQuad);
      id<MTLBuffer> qb = nb_ensure_shared_buffer(app.device, slot.quadBuffer, qbytes);
      if (qb == nil || qb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.quadBuffer = qb;
      memcpy(qb.contents, packet_bytes + hdr.quad_offset, qbytes);
    }
    if (glyphCount > 0) {
      NSUInteger gbytes = (NSUInteger)glyphCount * sizeof(NbGlyphInstance);
      id<MTLBuffer> gb = nb_ensure_shared_buffer(app.device, slot.glyphBuffer, gbytes);
      if (gb == nil || gb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.glyphBuffer = gb;
      memcpy(gb.contents, glyphs, gbytes);
    }
    if (pendingBlitCount > 0 && stagingData.length > 0) {
      id<MTLBuffer> sb =
          nb_ensure_shared_buffer(app.device, slot.stagingBuffer, stagingData.length);
      if (sb == nil || sb.contents == NULL) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      slot.stagingBuffer = sb;
      memcpy(sb.contents, stagingData.bytes, stagingData.length);
    }

    // Phase B: Ordered Blit + Paint-Order Render Pass + Completion Handler Release
    id<MTLCommandBuffer> cb = [app.commandQueue commandBuffer];
    if (cb == nil) {
      abort_result = NB_SUBMIT_RETRY;
      break;
    }

    if (pendingBlitCount > 0) {
      id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
      if (blit == nil) {
        abort_result = NB_SUBMIT_RETRY;
        break;
      }
      for (int32_t bi = 0; bi < pendingBlitCount; bi++) {
        const NbPendingBlit *b = &pendingBlits[bi];
        id<MTLTexture> dst = nb_resolve_atlas_texture(
            app, transientMonoPages, transientColorPages, b->is_color, b->page_index);
        if (dst != nil) {
          [blit copyFromBuffer:slot.stagingBuffer
                  sourceOffset:b->staging_offset
             sourceBytesPerRow:b->bytes_per_row
           sourceBytesPerImage:(b->bytes_per_row * (NSUInteger)b->height)
                    sourceSize:MTLSizeMake((NSUInteger)b->width, (NSUInteger)b->height, 1)
                     toTexture:dst
              destinationSlice:0
              destinationLevel:0
             destinationOrigin:MTLOriginMake((NSUInteger)b->dst_x, (NSUInteger)b->dst_y, 0)];
        }
      }
      [blit endEncoding];
    }

    MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
    rp.colorAttachments[0].texture = colorTexture;
    rp.colorAttachments[0].loadAction =
        (hdr.flags & 1U) ? MTLLoadActionClear : MTLLoadActionLoad;
    rp.colorAttachments[0].storeAction = MTLStoreActionStore;
    double ca = (double)((hdr.clear_rgba >> 24) & 0xFFU) / 255.0;
    double cr = nb_srgb_u8_to_linear((uint8_t)(hdr.clear_rgba & 0xFFU)) * ca;
    double cg = nb_srgb_u8_to_linear((uint8_t)((hdr.clear_rgba >> 8) & 0xFFU)) * ca;
    double cb_c = nb_srgb_u8_to_linear((uint8_t)((hdr.clear_rgba >> 16) & 0xFFU)) * ca;
    rp.colorAttachments[0].clearColor = MTLClearColorMake(cr, cg, cb_c, ca);

    id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
    if (enc == nil) {
      abort_result = NB_SUBMIT_RETRY;
      break;
    }
    float viewport[2] = {(float)width_px, (float)height_px};

    NbClipRect clipStack[NB_MAX_CLIP_DEPTH];
    int32_t clipDepth = 0;
    int32_t emptyClipDepth = 0;
    MTLScissorRect fullScissor = {0, 0, (NSUInteger)width_px, (NSUInteger)height_px};
    [enc setScissorRect:fullScissor];

    for (uint32_t ci = 0; ci < hdr.cmd_count; ci++) {
      NbCmdWire cmd;
      memcpy(&cmd, cmd_base + (size_t)ci * sizeof(NbCmdWire), sizeof(NbCmdWire));
      if (cmd.tag == NB_CMD_PUSH_CLIP) {
        int32_t x = (int32_t)cmd.w1;
        int32_t y = (int32_t)cmd.w2;
        int32_t w = (int32_t)cmd.w3;
        int32_t h = (int32_t)cmd.w4;
        int64_t x0 = x;
        int64_t y0 = y;
        int64_t x1 = (w <= 0) ? x0 : (x0 + (int64_t)w);
        int64_t y1 = (h <= 0) ? y0 : (y0 + (int64_t)h);
        if (x0 < 0) x0 = 0;
        if (y0 < 0) y0 = 0;
        if (x1 > width_px) x1 = width_px;
        if (y1 > height_px) y1 = height_px;
        if (clipDepth > 0) {
          NbClipRect top = clipStack[clipDepth - 1];
          int64_t tx0 = top.x;
          int64_t ty0 = top.y;
          int64_t tx1 = tx0 + top.w;
          int64_t ty1 = ty0 + top.h;
          if (tx0 > x0) x0 = tx0;
          if (ty0 > y0) y0 = ty0;
          if (tx1 < x1) x1 = tx1;
          if (ty1 < y1) y1 = ty1;
        }
        NbClipRect next;
        next.x = (int32_t)x0;
        next.y = (int32_t)y0;
        next.w = (x1 > x0) ? (int32_t)(x1 - x0) : 0;
        next.h = (y1 > y0) ? (int32_t)(y1 - y0) : 0;
        clipStack[clipDepth++] = next;
        if (next.w <= 0 || next.h <= 0) {
          emptyClipDepth++;
        } else if (emptyClipDepth == 0) {
          MTLScissorRect sc = {(NSUInteger)next.x, (NSUInteger)next.y, (NSUInteger)next.w,
                               (NSUInteger)next.h};
          [enc setScissorRect:sc];
        }
      } else if (cmd.tag == NB_CMD_POP_CLIP) {
        NbClipRect popped = clipStack[--clipDepth];
        if (popped.w <= 0 || popped.h <= 0) {
          emptyClipDepth--;
        }
        if (emptyClipDepth == 0) {
          if (clipDepth == 0) {
            [enc setScissorRect:fullScissor];
          } else {
            NbClipRect top = clipStack[clipDepth - 1];
            MTLScissorRect sc = {(NSUInteger)top.x, (NSUInteger)top.y, (NSUInteger)top.w,
                                 (NSUInteger)top.h};
            [enc setScissorRect:sc];
          }
        }
      } else if (cmd.tag == NB_CMD_DRAW_QUAD_RANGE) {
        if (emptyClipDepth == 0 && cmd.w2 > 0) {
          [enc setRenderPipelineState:app.quadPSO];
          [enc setVertexBuffer:slot.quadBuffer
                        offset:((NSUInteger)cmd.w1 * sizeof(NbQuad))
                       atIndex:0];
          [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
          [enc setFragmentBuffer:slot.quadBuffer
                          offset:((NSUInteger)cmd.w1 * sizeof(NbQuad))
                         atIndex:0];
          [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                  vertexStart:0
                  vertexCount:4
                instanceCount:cmd.w2];
        }
      } else if (cmd.tag == NB_CMD_DRAW_SHAPE) {
        if (emptyClipDepth == 0 && cmdSpans != NULL && cmdSpans[ci].glyph_count > 0) {
          [enc setRenderPipelineState:app.glyphPSO];
          [enc setVertexBytes:viewport length:sizeof(viewport) atIndex:1];
          [enc setFragmentSamplerState:app.glyphSampler atIndex:0];
          int32_t g_idx = cmdSpans[ci].glyph_start;
          int32_t g_end = g_idx + cmdSpans[ci].glyph_count;
          while (g_idx < g_end) {
            uint32_t cur_color = glyphs[g_idx].is_color;
            uint32_t cur_page = glyphs[g_idx].page_index;
            int32_t run_end = g_idx + 1;
            while (run_end < g_end &&
                   glyphs[run_end].is_color == cur_color &&
                   glyphs[run_end].page_index == cur_page) {
              run_end++;
            }
            id<MTLTexture> atlasTex = nb_resolve_atlas_texture(
                app,
                transientMonoPages,
                transientColorPages,
                cur_color != 0U,
                (int32_t)cur_page);
            if (atlasTex != nil) {
              [enc setVertexBuffer:slot.glyphBuffer
                            offset:((NSUInteger)g_idx * sizeof(NbGlyphInstance))
                           atIndex:0];
              [enc setFragmentTexture:atlasTex atIndex:0];
              [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip
                      vertexStart:0
                      vertexCount:4
                    instanceCount:(NSUInteger)(run_end - g_idx)];
            }
            g_idx = run_end;
          }
        }
      }
    }

    [enc endEncoding];

    NSArray<NbAtlasPage *> *pinnedArray = [pinnedPages allObjects];
    NSArray<NSString *> *stagedKeysCopy = [stagedKeys copy];
    uint32_t submitEpoch = app.fontEpoch;
    [cb addCompletedHandler:^(id<MTLCommandBuffer> completedCB) {
      os_unfair_lock_lock(&app->_lock);
      if (completedCB.status != MTLCommandBufferStatusCompleted &&
          stagedKeysCopy.count > 0 &&
          app.fontEpoch == submitEpoch) {
        [app.glyphCache removeObjectsForKeys:stagedKeysCopy];
      }
      nb_atlas_unpin_pages_locked(app, pinnedArray);
      slot.inUse = NO;
      os_unfair_lock_unlock(&app->_lock);
    }];

    // Enqueue and commit while holding app->_lock so staged atlas blits execute in the
    // exact queue order that glyphCache entries became visible.
    // Normal path uses zero-wait presentDrawable; live-resize uses CoreAnimation
    // presentsWithTransaction (waitUntilScheduled + drawable present after unlock).
    if (drawable != nil && !present_with_transaction) {
      [cb presentDrawable:drawable];
    }
    [cb enqueue];
    if (offscreen_target != nil) {
      offscreen_target.lastCB = cb;
      offscreen_target.lastRenderFailed = NO;
    }
    [cb commit];
    submittedCB = cb;
    submitted = YES;
    } while (0);

    if (!submitted) {
      if (stagedKeys.count > 0) {
        [app.glyphCache removeObjectsForKeys:stagedKeys];
      }
      if (evictedGlyphs.count > 0) {
        [app.glyphCache addEntriesFromDictionary:evictedGlyphs];
      }
      nb_atlas_unpin_pages_locked(app, [pinnedPages allObjects]);
      if (hasAtlasSnapshot) {
        while (app.monoPages.count > savedMonoCount) {
          [app.monoPages removeLastObject];
        }
        while (app.colorPages.count > savedColorCount) {
          [app.colorPages removeLastObject];
        }
        for (NSUInteger pi = 0; pi < savedMonoCount; pi++) {
          NbAtlasPage *p = app.monoPages[pi];
          p.cursorX = savedMonoStates[pi].cursorX;
          p.cursorY = savedMonoStates[pi].cursorY;
          p.shelfH = savedMonoStates[pi].shelfH;
          p.lastUsedSeq = savedMonoStates[pi].lastUsedSeq;
        }
        for (NSUInteger pi = 0; pi < savedColorCount; pi++) {
          NbAtlasPage *p = app.colorPages[pi];
          p.cursorX = savedColorStates[pi].cursorX;
          p.cursorY = savedColorStates[pi].cursorY;
          p.shelfH = savedColorStates[pi].shelfH;
          p.lastUsedSeq = savedColorStates[pi].lastUsedSeq;
        }
        app.useSeq = savedUseSeq;
        app.atlasEvictions = savedEvictions;
      }
      slot.inUse = NO;
    }
    os_unfair_lock_unlock(&app->_lock);

    if (submitted && drawable != nil && present_with_transaction && submittedCB != nil) {
      [submittedCB waitUntilScheduled];
      [drawable present];
    }

    free(savedMonoStates);
    free(savedColorStates);
    free(pendingBlits);
    free(glyphs);
    free(cmdSpans);
    return submitted ? NB_SUBMIT_ACCEPTED : abort_result;
}

int32_t nb_host_offscreen_submit(
    int64_t target_handle, const uint8_t *packet_bytes, int32_t packet_len) {
  if (target_handle == 0) {
    return NB_SUBMIT_RETRY;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    return nb_metal_submit_to_texture(
        target.app,
        target.colorTexture,
        nil,
        target.widthPx,
        target.heightPx,
        0.0f,
        NO,
        packet_bytes,
        packet_len,
        target);
  }
}

static BOOL nb_sync_offscreen_readback(NbOffscreenTarget *target) {
  if (target == nil || target.app == nil || target.colorTexture == nil ||
      target.readbackBuffer == nil) {
    return NO;
  }
  NbAppContext *app = target.app;
  os_unfair_lock_lock(&app->_lock);
  if (target.lastRenderFailed) {
    os_unfair_lock_unlock(&app->_lock);
    return NO;
  }
  id<MTLCommandBuffer> prev_cb = target.lastCB;
  os_unfair_lock_unlock(&app->_lock);

  if (prev_cb != nil) {
    [prev_cb waitUntilCompleted];
    BOOL render_ok = (prev_cb.status == MTLCommandBufferStatusCompleted);
    os_unfair_lock_lock(&app->_lock);
    if (target.lastCB == prev_cb) {
      target.lastCB = nil;
      if (!render_ok) {
        target.lastRenderFailed = YES;
      }
    }
    os_unfair_lock_unlock(&app->_lock);
    if (!render_ok) {
      return NO;
    }
  }
  id<MTLCommandBuffer> rb_cb = [app.commandQueue commandBuffer];
  if (rb_cb == nil) {
    return NO;
  }
  id<MTLBlitCommandEncoder> blit = [rb_cb blitCommandEncoder];
  if (blit == nil) {
    return NO;
  }
  NSUInteger row_bytes = (NSUInteger)target.widthPx * 4U;
  [blit copyFromTexture:target.colorTexture
                 sourceSlice:0
                 sourceLevel:0
                sourceOrigin:MTLOriginMake(0, 0, 0)
                  sourceSize:MTLSizeMake((NSUInteger)target.widthPx, (NSUInteger)target.heightPx, 1)
                    toBuffer:target.readbackBuffer
           destinationOffset:0
      destinationBytesPerRow:row_bytes
    destinationBytesPerImage:(row_bytes * (NSUInteger)target.heightPx)];
  [blit endEncoding];
  [rb_cb commit];
  [rb_cb waitUntilCompleted];
  return (rb_cb.status == MTLCommandBufferStatusCompleted);
}

uint32_t nb_host_offscreen_read_pixel(int64_t target_handle, int32_t x_px, int32_t y_px) {
  if (target_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (x_px < 0 || y_px < 0 || x_px >= target.widthPx || y_px >= target.heightPx) {
      return 0;
    }
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    const uint8_t *px = (const uint8_t *)target.readbackBuffer.contents;
    size_t off = ((size_t)y_px * (size_t)target.widthPx + (size_t)x_px) * 4U;
    // Metal BGRA8Unorm_sRGB memory layout is B, G, R, A -> return RGBA8 packed
    uint32_t b = px[off + 0];
    uint32_t g = px[off + 1];
    uint32_t r = px[off + 2];
    uint32_t a = px[off + 3];
    return r | (g << 8) | (b << 16) | (a << 24);
  }
}

int32_t nb_host_offscreen_read_rgba(
    int64_t target_handle, uint8_t *out_rgba, int32_t out_cap) {
  if (target_handle == 0 || out_rgba == NULL || out_cap <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (target.widthPx <= 0 || target.heightPx <= 0) {
      return 0;
    }
    uint64_t total = (uint64_t)target.widthPx * (uint64_t)target.heightPx * 4ULL;
    if (total > (uint64_t)(uint32_t)out_cap || total > (uint64_t)INT32_MAX) {
      return 0;
    }
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    const uint8_t *src = (const uint8_t *)target.readbackBuffer.contents;
    if (src == NULL) {
      return 0;
    }
    size_t count = (size_t)target.widthPx * (size_t)target.heightPx;
    for (size_t i = 0; i < count; i++) {
      size_t off = i * 4U;
      out_rgba[off + 0] = src[off + 2]; // R
      out_rgba[off + 1] = src[off + 1]; // G
      out_rgba[off + 2] = src[off + 0]; // B
      out_rgba[off + 3] = src[off + 3]; // A
    }
    return (int32_t)total;
  }
}

int32_t nb_host_offscreen_save_png(
    int64_t target_handle, const uint8_t *path_utf8, int32_t path_len) {
  if (target_handle == 0 || path_utf8 == NULL || path_len <= 0) {
    return 0;
  }
  @autoreleasepool {
    NbOffscreenTarget *target =
        (__bridge NbOffscreenTarget *)(void *)(uintptr_t)target_handle;
    if (!nb_sync_offscreen_readback(target)) {
      return 0;
    }
    NSString *path = [[NSString alloc] initWithBytes:path_utf8
                                              length:(NSUInteger)path_len
                                            encoding:NSUTF8StringEncoding];
    if (path == nil) {
      return 0;
    }
    NSInteger w = target.widthPx;
    NSInteger h = target.heightPx;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL
                      pixelsWide:w
                      pixelsHigh:h
                   bitsPerSample:8
                 samplesPerPixel:4
                        hasAlpha:YES
                        isPlanar:NO
                  colorSpaceName:NSCalibratedRGBColorSpace
                    bitmapFormat:NSBitmapFormatAlphaNonpremultiplied
                     bytesPerRow:(w * 4)
                    bitsPerPixel:32];
    if (rep == nil) {
      return 0;
    }
    const uint8_t *src = (const uint8_t *)target.readbackBuffer.contents;
    uint8_t *dst = rep.bitmapData;
    size_t total = (size_t)w * (size_t)h;
    for (size_t i = 0; i < total; i++) {
      // BGRA8Unorm_sRGB stores sRGB-encoded linear-premultiplied RGB.
      // Convert to straight sRGB RGBA8 for PNG: sRGB decode -> linear unpremul -> sRGB encode.
      uint8_t b = src[i * 4 + 0];
      uint8_t g = src[i * 4 + 1];
      uint8_t r = src[i * 4 + 2];
      uint8_t a = src[i * 4 + 3];
      if (a == 0) {
        dst[i * 4 + 0] = 0;
        dst[i * 4 + 1] = 0;
        dst[i * 4 + 2] = 0;
        dst[i * 4 + 3] = 0;
      } else if (a == 255) {
        dst[i * 4 + 0] = r;
        dst[i * 4 + 1] = g;
        dst[i * 4 + 2] = b;
        dst[i * 4 + 3] = 255;
      } else {
        double af = (double)a / 255.0;
        dst[i * 4 + 0] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(r) / af);
        dst[i * 4 + 1] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(g) / af);
        dst[i * 4 + 2] = nb_linear_to_srgb_u8(nb_srgb_u8_to_linear(b) / af);
        dst[i * 4 + 3] = a;
      }
    }
    NSBitmapImageRep *srgbRep =
        [rep bitmapImageRepByRetaggingWithColorSpace:[NSColorSpace sRGBColorSpace]];
    if (srgbRep == nil) {
      return 0;
    }
    NSData *png = [srgbRep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    if (png == nil) {
      return 0;
    }
    return [png writeToFile:path atomically:YES] ? 1 : 0;
  }
}
