#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <CoreText/CoreText.h>
#import <CoreGraphics/CoreGraphics.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <mach/mach_time.h>

#if __has_feature(objc_arc)
#define NB_HAS_ARC 1
#define NB_RELEASE(x) ((void)(x))
#define NB_RETAIN(x) (x)
#else
#define NB_HAS_ARC 0
#define NB_RELEASE(x) do { if (x) [(x) release]; } while (0)
#define NB_RETAIN(x) ((x) ? [(x) retain] : nil)
#endif

// ============================================================================
// Packed GPU Instance Layouts (must match MoonBit encoder byte-for-byte)
// ============================================================================

typedef struct __attribute__((packed)) {
  float x, y, w, h;           // 16B: rect in physical pixels
  float r_tl, r_tr, r_br, r_bl; // 16B: corner radii in physical pixels
  uint32_t fill_rgba;         // 4B:  R | (G<<8) | (B<<16) | (A<<24)
  uint32_t border_rgba;       // 4B
  float border_width;         // 4B
  float shadow_blur;          // 4B
  uint32_t shadow_rgba;       // 4B
  float shadow_offset_y;      // 4B
  uint32_t flags;             // 4B
  uint32_t reserved;          // 4B
} NbUberQuad;                 // 64 bytes

_Static_assert(sizeof(NbUberQuad) == 64, "NbUberQuad must be 64 bytes");

typedef struct {
  float x, y, w, h;           // destination rect in physical pixels
  float u0, v0, u1, v1;       // atlas UV rect
  uint32_t color_rgba;        // tint for grayscale, or 0xFFFFFFFF for color emoji
  uint32_t is_color;          // 0 = grayscale alpha mask, 1 = premultiplied BGRA color
  float pad0, pad1;
} NbGlyphQuad;                // 48 bytes

typedef struct {
  float viewport_w;
  float viewport_h;
  float pad0;
  float pad1;
} NbUniforms;

// ============================================================================
// Embedded Metal Shading Language (MSL) Source
// (Fallback when offline xcrun metallib / MetalToolchain is unavailable)
// ============================================================================

static NSString *const kNbShaderSource = @
"#include <metal_stdlib>\n"
"using namespace metal;\n"
"\n"
"struct Uniforms {\n"
"  float2 viewport;\n"
"  float2 pad;\n"
"};\n"
"\n"
"struct UberQuad {\n"
"  float4 rect;\n"
"  float4 radii;\n"
"  uint fill_rgba;\n"
"  uint border_rgba;\n"
"  float border_width;\n"
"  float shadow_blur;\n"
"  uint shadow_rgba;\n"
"  float shadow_offset_y;\n"
"  uint flags;\n"
"  uint reserved;\n"
"};\n"
"\n"
"struct QuadOut {\n"
"  float4 pos [[position]];\n"
"  float2 local_px;\n"
"  float2 half_size;\n"
"  float4 radii;\n"
"  float4 fill_color;\n"
"  float4 border_color;\n"
"  float4 shadow_color;\n"
"  float border_width;\n"
"  float shadow_blur;\n"
"  float shadow_offset_y;\n"
"};\n"
"\n"
"static inline float4 unpack_rgba(uint c) {\n"
"  return float4(\n"
"    float(c & 0xFFu) / 255.0,\n"
"    float((c >> 8) & 0xFFu) / 255.0,\n"
"    float((c >> 16) & 0xFFu) / 255.0,\n"
"    float((c >> 24) & 0xFFu) / 255.0\n"
"  );\n"
"}\n"
"\n"
"static inline float sd_rounded_box(float2 p, float2 b, float4 r) {\n"
"  // r: (tl, tr, br, bl)\n"
"  float2 rr = (p.x > 0.0) ? float2(r.y, r.z) : float2(r.x, r.w);\n"
"  float rad = (p.y > 0.0) ? rr.y : rr.x;\n"
"  float2 q = abs(p) - b + rad;\n"
"  return min(max(q.x, q.y), 0.0) + length(max(q, 0.0)) - rad;\n"
"}\n"
"\n"
"vertex QuadOut nb_quad_vs(\n"
"  uint vid [[vertex_id]],\n"
"  uint iid [[instance_id]],\n"
"  const device UberQuad *quads [[buffer(0)]],\n"
"  constant Uniforms &u [[buffer(1)]]\n"
") {\n"
"  UberQuad q = quads[iid];\n"
"  float outset = max(q.shadow_blur * 2.5 + abs(q.shadow_offset_y), 2.0);\n"
"  float2 unit = float2((vid & 1u) ? 1.0 : 0.0, (vid & 2u) ? 1.0 : 0.0);\n"
"  float2 min_p = q.rect.xy - float2(outset);\n"
"  float2 max_p = q.rect.xy + q.rect.zw + float2(outset);\n"
"  float2 px = mix(min_p, max_p, unit);\n"
"  float2 ndc = float2((px.x / u.viewport.x) * 2.0 - 1.0, 1.0 - (px.y / u.viewport.y) * 2.0);\n"
"  QuadOut out;\n"
"  out.pos = float4(ndc, 0.0, 1.0);\n"
"  out.local_px = px - (q.rect.xy + q.rect.zw * 0.5);\n"
"  out.half_size = q.rect.zw * 0.5;\n"
"  out.radii = q.radii;\n"
"  out.fill_color = unpack_rgba(q.fill_rgba);\n"
"  out.border_color = unpack_rgba(q.border_rgba);\n"
"  out.shadow_color = unpack_rgba(q.shadow_rgba);\n"
"  out.border_width = q.border_width;\n"
"  out.shadow_blur = q.shadow_blur;\n"
"  out.shadow_offset_y = q.shadow_offset_y;\n"
"  return out;\n"
"}\n"
"\n"
"fragment float4 nb_quad_fs(QuadOut in [[stage_in]]) {\n"
"  float4 col = float4(0.0);\n"
"  if (in.shadow_blur > 0.01 && in.shadow_color.a > 0.001) {\n"
"    float2 sp = in.local_px - float2(0.0, in.shadow_offset_y);\n"
"    float sd = sd_rounded_box(sp, in.half_size, in.radii);\n"
"    float sa = 1.0 - smoothstep(-in.shadow_blur * 0.5, in.shadow_blur * 1.5, sd);\n"
"    float a = sa * in.shadow_color.a;\n"
"    col = float4(in.shadow_color.rgb * a, a);\n"
"  }\n"
"  float d = sd_rounded_box(in.local_px, in.half_size, in.radii);\n"
"  float fill_cov = 1.0 - smoothstep(-0.5, 0.5, d);\n"
"  if (fill_cov > 0.001) {\n"
"    float4 body = in.fill_color;\n"
"    if (in.border_width > 0.01 && in.border_color.a > 0.001) {\n"
"      float inner_d = d + in.border_width;\n"
"      float border_t = smoothstep(-0.5, 0.5, inner_d);\n"
"      body = mix(body, in.border_color, border_t * in.border_color.a);\n"
"    }\n"
"    float ba = body.a * fill_cov;\n"
"    float4 premul = float4(body.rgb * ba, ba);\n"
"    col = premul + col * (1.0 - ba);\n"
"  }\n"
"  return col;\n"
"}\n"
"\n"
"struct GlyphQuad {\n"
"  float4 rect;\n"
"  float4 uv;\n"
"  uint color_rgba;\n"
"  uint is_color;\n"
"  float2 pad;\n"
"};\n"
"\n"
"struct GlyphOut {\n"
"  float4 pos [[position]];\n"
"  float2 uv;\n"
"  float4 color;\n"
"  uint is_color;\n"
"};\n"
"\n"
"vertex GlyphOut nb_glyph_vs(\n"
"  uint vid [[vertex_id]],\n"
"  uint iid [[instance_id]],\n"
"  const device GlyphQuad *glyphs [[buffer(0)]],\n"
"  constant Uniforms &u [[buffer(1)]]\n"
") {\n"
"  GlyphQuad g = glyphs[iid];\n"
"  float2 unit = float2((vid & 1u) ? 1.0 : 0.0, (vid & 2u) ? 1.0 : 0.0);\n"
"  float2 px = g.rect.xy + g.rect.zw * unit;\n"
"  float2 ndc = float2((px.x / u.viewport.x) * 2.0 - 1.0, 1.0 - (px.y / u.viewport.y) * 2.0);\n"
"  GlyphOut out;\n"
"  out.pos = float4(ndc, 0.0, 1.0);\n"
"  out.uv = mix(g.uv.xy, g.uv.zw, unit);\n"
"  out.color = unpack_rgba(g.color_rgba);\n"
"  out.is_color = g.is_color;\n"
"  return out;\n"
"}\n"
"\n"
"fragment float4 nb_glyph_fs(\n"
"  GlyphOut in [[stage_in]],\n"
"  texture2d<float> atlas [[texture(0)]]\n"
") {\n"
"  constexpr sampler s(mag_filter::linear, min_filter::linear);\n"
"  float4 tex = atlas.sample(s, in.uv);\n"
"  if (in.is_color != 0u) {\n"
"    return tex;\n"
"  }\n"
"  float a = tex.a * in.color.a;\n"
"  return float4(in.color.rgb * a, a);\n"
"}\n"
"\n"
"struct BlitOut {\n"
"  float4 pos [[position]];\n"
"  float2 uv;\n"
"};\n"
"\n"
"vertex BlitOut nb_blit_vs(uint vid [[vertex_id]]) {\n"
"  float2 unit = float2((vid & 1u) ? 1.0 : 0.0, (vid & 2u) ? 1.0 : 0.0);\n"
"  BlitOut out;\n"
"  out.pos = float4(unit.x * 2.0 - 1.0, 1.0 - unit.y * 2.0, 0.0, 1.0);\n"
"  out.uv = unit;\n"
"  return out;\n"
"}\n"
"\n"
"fragment float4 nb_blit_fs(BlitOut in [[stage_in]], texture2d<float> src [[texture(0)]]) {\n"
"  constexpr sampler s(mag_filter::nearest, min_filter::nearest);\n"
"  return src.sample(s, in.uv);\n"
"}\n";

// ============================================================================
// High-resolution monotonic clock helper
// ============================================================================

static double nb_now_ms(void) {
  static mach_timebase_info_data_t tb = {0, 0};
  if (tb.denom == 0) mach_timebase_info(&tb);
  uint64_t t = mach_absolute_time();
  return (double)t * (double)tb.numer / (double)tb.denom / 1e6;
}

// ============================================================================
// Metal + CoreText Context
// ============================================================================

typedef int32_t (*nb_event_cb_t)(int32_t kind, double a, double b);

typedef struct {
  id<MTLDevice> device;
  id<MTLCommandQueue> queue;
  id<MTLRenderPipelineState> quad_pso;
  id<MTLRenderPipelineState> glyph_pso;
  id<MTLRenderPipelineState> blit_pso;
  id<MTLTexture> offscreen_tex;
  id<MTLTexture> atlas_tex;
  uint32_t offscreen_w;
  uint32_t offscreen_h;
  uint32_t atlas_w;
  uint32_t atlas_h;
  uint32_t atlas_pen_x;
  uint32_t atlas_pen_y;
  uint32_t atlas_row_h;
  double shader_compile_ms;
  double last_text_ms;
  double last_full_gpu_ms;
  double last_dirty_gpu_ms;
} NbMetalEngine;

static NbMetalEngine g_engine = {0};
static nb_event_cb_t g_event_cb = NULL;

static id<MTLRenderPipelineState> nb_make_pso(
  id<MTLDevice> device,
  id<MTLLibrary> lib,
  NSString *vs_name,
  NSString *fs_name,
  BOOL blend_premul
) {
  id<MTLFunction> vs = [lib newFunctionWithName:vs_name];
  id<MTLFunction> fs = [lib newFunctionWithName:fs_name];
  MTLRenderPipelineDescriptor *desc = [[MTLRenderPipelineDescriptor alloc] init];
  desc.vertexFunction = vs;
  desc.fragmentFunction = fs;
  desc.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  if (blend_premul) {
    desc.colorAttachments[0].blendingEnabled = YES;
    desc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
    desc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    desc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorOne;
    desc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  }
  NSError *err = nil;
  id<MTLRenderPipelineState> pso = [device newRenderPipelineStateWithDescriptor:desc error:&err];
  if (!pso) {
    fprintf(stderr, "nativebit: PSO %s/%s failed: %s\n",
      vs_name.UTF8String, fs_name.UTF8String, err.localizedDescription.UTF8String);
  }
  NB_RELEASE(desc);
  NB_RELEASE(vs);
  NB_RELEASE(fs);
  return pso;
}

static void nb_ensure_offscreen(uint32_t w, uint32_t h) {
  if (g_engine.offscreen_tex && g_engine.offscreen_w == w && g_engine.offscreen_h == h) {
    return;
  }
  NB_RELEASE(g_engine.offscreen_tex);
  MTLTextureDescriptor *td = [MTLTextureDescriptor
    texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                 width:w
                                height:h
                             mipmapped:NO];
  td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  td.storageMode = MTLStorageModeShared;
  g_engine.offscreen_tex = [g_engine.device newTextureWithDescriptor:td];
  g_engine.offscreen_w = w;
  g_engine.offscreen_h = h;
}

static void nb_reset_atlas(void) {
  if (!g_engine.atlas_tex) {
    g_engine.atlas_w = 1024;
    g_engine.atlas_h = 1024;
    MTLTextureDescriptor *td = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                   width:g_engine.atlas_w
                                  height:g_engine.atlas_h
                               mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead;
    td.storageMode = MTLStorageModeShared;
    g_engine.atlas_tex = [g_engine.device newTextureWithDescriptor:td];
  }
  g_engine.atlas_pen_x = 1;
  g_engine.atlas_pen_y = 1;
  g_engine.atlas_row_h = 0;
}

int32_t nb_engine_init(void) {
  @autoreleasepool {
    if (g_engine.device) return 1;
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    if (!dev) return 0;
    g_engine.device = dev;
    g_engine.queue = [dev newCommandQueue];

    double t0 = nb_now_ms();
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:kNbShaderSource options:nil error:&err];
    if (!lib) {
      fprintf(stderr, "nativebit: MSL compile failed: %s\n", err.localizedDescription.UTF8String);
      return 0;
    }
    g_engine.quad_pso = nb_make_pso(dev, lib, @"nb_quad_vs", @"nb_quad_fs", YES);
    g_engine.glyph_pso = nb_make_pso(dev, lib, @"nb_glyph_vs", @"nb_glyph_fs", YES);
    g_engine.blit_pso = nb_make_pso(dev, lib, @"nb_blit_vs", @"nb_blit_fs", NO);
    g_engine.shader_compile_ms = nb_now_ms() - t0;
    NB_RELEASE(lib);

    nb_reset_atlas();
    return (g_engine.quad_pso && g_engine.glyph_pso && g_engine.blit_pso) ? 1 : 0;
  }
}

// ============================================================================
// CoreText Shaping + Glyph Rasterization into Metal Atlas
// ============================================================================

static int32_t nb_build_text_glyphs(
  const uint16_t *utf16,
  int32_t len,
  float origin_x_px,
  float baseline_y_px,
  float font_size_px,
  uint32_t color_rgba,
  NbGlyphQuad *out_quads,
  int32_t max_quads
) {
  if (!utf16 || len <= 0 || max_quads <= 0) return 0;
  double t0 = nb_now_ms();
  int32_t emitted = 0;

  @autoreleasepool {
    CFStringRef cfstr = CFStringCreateWithCharactersNoCopy(
      kCFAllocatorDefault, utf16, (CFIndex)len, kCFAllocatorNull
    );
    if (!cfstr) return 0;

    CTFontRef base_font = CTFontCreateWithName(CFSTR("PingFang SC"), (CGFloat)font_size_px, NULL);
    if (!base_font) {
      base_font = CTFontCreateWithName(CFSTR("Helvetica Neue"), (CGFloat)font_size_px, NULL);
    }
    CFStringRef keys[] = { kCTFontAttributeName };
    CFTypeRef values[] = { base_font };
    CFDictionaryRef attrs = CFDictionaryCreate(
      kCFAllocatorDefault,
      (const void **)keys,
      (const void **)values,
      1,
      &kCFTypeDictionaryKeyCallBacks,
      &kCFTypeDictionaryValueCallBacks
    );
    CFAttributedStringRef attr_str = CFAttributedStringCreate(kCFAllocatorDefault, cfstr, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(attr_str);

    CFArrayRef runs = CTLineGetGlyphRuns(line);
    CFIndex run_count = CFArrayGetCount(runs);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();

    for (CFIndex r = 0; r < run_count && emitted < max_quads; r++) {
      CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
      CFIndex gcount = CTRunGetGlyphCount(run);
      if (gcount <= 0) continue;

      CFDictionaryRef run_attrs = CTRunGetAttributes(run);
      CTFontRef run_font = (CTFontRef)CFDictionaryGetValue(run_attrs, kCTFontAttributeName);
      if (!run_font) run_font = base_font;

      CTFontSymbolicTraits traits = CTFontGetSymbolicTraits(run_font);
      BOOL is_color_glyph = (traits & kCTFontTraitColorGlyphs) != 0;

      CGGlyph *glyphs = (CGGlyph *)malloc((size_t)gcount * sizeof(CGGlyph));
      CGPoint *positions = (CGPoint *)malloc((size_t)gcount * sizeof(CGPoint));
      CGRect *bboxes = (CGRect *)malloc((size_t)gcount * sizeof(CGRect));
      CTRunGetGlyphs(run, CFRangeMake(0, gcount), glyphs);
      CTRunGetPositions(run, CFRangeMake(0, gcount), positions);
      CTFontGetBoundingRectsForGlyphs(run_font, kCTFontOrientationDefault, glyphs, bboxes, gcount);

      for (CFIndex i = 0; i < gcount && emitted < max_quads; i++) {
        CGRect bb = bboxes[i];
        int32_t gw = (int32_t)ceil(bb.size.width) + 4;
        int32_t gh = (int32_t)ceil(bb.size.height) + 4;
        if (gw <= 4 || gh <= 4 || gw > 256 || gh > 256) continue;

        if (g_engine.atlas_pen_x + (uint32_t)gw + 1 >= g_engine.atlas_w) {
          g_engine.atlas_pen_x = 1;
          g_engine.atlas_pen_y += g_engine.atlas_row_h + 2;
          g_engine.atlas_row_h = 0;
        }
        if (g_engine.atlas_pen_y + (uint32_t)gh + 1 >= g_engine.atlas_h) {
          break;
        }

        size_t stride = (size_t)gw * 4;
        uint8_t *pixels = (uint8_t *)calloc((size_t)gh, stride);
        CGContextRef ctx = CGBitmapContextCreate(
          pixels,
          (size_t)gw,
          (size_t)gh,
          8,
          stride,
          cs,
          kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst
        );
        CGContextSetAllowsAntialiasing(ctx, true);
        CGContextSetShouldAntialias(ctx, true);
        CGContextSetAllowsFontSmoothing(ctx, false);
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);

        CGPoint draw_pt = CGPointMake(2.0 - bb.origin.x, 2.0 - bb.origin.y);
        CTFontDrawGlyphs(run_font, &glyphs[i], &draw_pt, 1, ctx);
        CGContextRelease(ctx);

        MTLRegion region = MTLRegionMake2D(g_engine.atlas_pen_x, g_engine.atlas_pen_y, (NSUInteger)gw, (NSUInteger)gh);
        [g_engine.atlas_tex replaceRegion:region mipmapLevel:0 withBytes:pixels bytesPerRow:stride];
        free(pixels);

        NbGlyphQuad *q = &out_quads[emitted++];
        q->x = origin_x_px + (float)positions[i].x + (float)bb.origin.x - 2.0f;
        // CoreText y is up from baseline; screen y is down from top
        q->y = baseline_y_px - (float)positions[i].y - (float)(bb.origin.y + bb.size.height) - 2.0f;
        q->w = (float)gw;
        q->h = (float)gh;
        q->u0 = (float)g_engine.atlas_pen_x / (float)g_engine.atlas_w;
        q->v0 = (float)g_engine.atlas_pen_y / (float)g_engine.atlas_h;
        q->u1 = (float)(g_engine.atlas_pen_x + (uint32_t)gw) / (float)g_engine.atlas_w;
        q->v1 = (float)(g_engine.atlas_pen_y + (uint32_t)gh) / (float)g_engine.atlas_h;
        q->color_rgba = is_color_glyph ? 0xFFFFFFFFu : color_rgba;
        q->is_color = is_color_glyph ? 1u : 0u;
        q->pad0 = 0.0f;
        q->pad1 = 0.0f;

        g_engine.atlas_pen_x += (uint32_t)gw + 2;
        if ((uint32_t)gh > g_engine.atlas_row_h) g_engine.atlas_row_h = (uint32_t)gh;
      }

      free(glyphs);
      free(positions);
      free(bboxes);
    }

    CGColorSpaceRelease(cs);
    CFRelease(line);
    CFRelease(attr_str);
    CFRelease(attrs);
    CFRelease(base_font);
    CFRelease(cfstr);
  }

  g_engine.last_text_ms = nb_now_ms() - t0;
  return emitted;
}

// ============================================================================
// Offscreen Render (Full & Dirty-Rect Scissor Incremental Redraw)
// ============================================================================

static void nb_encode_scene_into_offscreen(
  id<MTLCommandBuffer> cb,
  const uint8_t *quad_bytes,
  int32_t quad_byte_len,
  const NbGlyphQuad *glyphs,
  int32_t glyph_count,
  BOOL use_dirty_scissor,
  uint32_t sx, uint32_t sy, uint32_t sw, uint32_t sh
) {
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.colorAttachments[0].texture = g_engine.offscreen_tex;
  rp.colorAttachments[0].loadAction = use_dirty_scissor ? MTLLoadActionLoad : MTLLoadActionClear;
  rp.colorAttachments[0].clearColor = MTLClearColorMake(0.06, 0.07, 0.10, 1.0);
  rp.colorAttachments[0].storeAction = MTLStoreActionStore;

  id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
  if (use_dirty_scissor) {
    MTLScissorRect sc = { sx, sy, sw, sh };
    [enc setScissorRect:sc];
  }

  NbUniforms u = { (float)g_engine.offscreen_w, (float)g_engine.offscreen_h, 0.0f, 0.0f };
  int32_t quad_count = quad_byte_len / (int32_t)sizeof(NbUberQuad);
  if (quad_count > 0 && quad_bytes) {
    [enc setRenderPipelineState:g_engine.quad_pso];
    [enc setVertexBytes:quad_bytes length:(NSUInteger)(quad_count * (int32_t)sizeof(NbUberQuad)) atIndex:0];
    [enc setVertexBytes:&u length:sizeof(u) atIndex:1];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:(NSUInteger)quad_count];
  }

  if (glyph_count > 0 && glyphs) {
    [enc setRenderPipelineState:g_engine.glyph_pso];
    [enc setVertexBytes:glyphs length:(NSUInteger)(glyph_count * (int32_t)sizeof(NbGlyphQuad)) atIndex:0];
    [enc setVertexBytes:&u length:sizeof(u) atIndex:1];
    [enc setFragmentTexture:g_engine.atlas_tex atIndex:0];
    [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4 instanceCount:(NSUInteger)glyph_count];
  }

  [enc endEncoding];
}

int32_t nb_render_offscreen_full(
  int32_t width,
  int32_t height,
  const uint8_t *quad_bytes,
  int32_t quad_byte_len,
  const uint16_t *text_utf16,
  int32_t text_len,
  float text_x,
  float text_y,
  float font_size_px,
  uint32_t text_rgba
) {
  @autoreleasepool {
    if (!nb_engine_init()) return 0;
    nb_ensure_offscreen((uint32_t)width, (uint32_t)height);
    nb_reset_atlas();

    NbGlyphQuad glyphs[256];
    int32_t gcount = nb_build_text_glyphs(
      text_utf16, text_len, text_x, text_y, font_size_px, text_rgba, glyphs, 256
    );

    double t0 = nb_now_ms();
    id<MTLCommandBuffer> cb = [g_engine.queue commandBuffer];
    nb_encode_scene_into_offscreen(cb, quad_bytes, quad_byte_len, glyphs, gcount, NO, 0, 0, 0, 0);
    [cb commit];
    [cb waitUntilCompleted];
    g_engine.last_full_gpu_ms = nb_now_ms() - t0;
    return gcount;
  }
}

int32_t nb_render_offscreen_dirty_quads(
  const uint8_t *quad_bytes,
  int32_t quad_byte_len,
  int32_t sx, int32_t sy, int32_t sw, int32_t sh
) {
  @autoreleasepool {
    if (!g_engine.offscreen_tex) return 0;
    double t0 = nb_now_ms();
    id<MTLCommandBuffer> cb = [g_engine.queue commandBuffer];
    nb_encode_scene_into_offscreen(
      cb, quad_bytes, quad_byte_len, NULL, 0, YES,
      (uint32_t)sx, (uint32_t)sy, (uint32_t)sw, (uint32_t)sh
    );
    [cb commit];
    [cb waitUntilCompleted];
    g_engine.last_dirty_gpu_ms = nb_now_ms() - t0;
    return 1;
  }
}

uint32_t nb_read_offscreen_pixel_rgba(int32_t x, int32_t y) {
  if (!g_engine.offscreen_tex) return 0;
  if (x < 0 || y < 0 || (uint32_t)x >= g_engine.offscreen_w || (uint32_t)y >= g_engine.offscreen_h) {
    return 0;
  }
  uint8_t bgra[4] = {0, 0, 0, 0};
  MTLRegion r = MTLRegionMake2D((NSUInteger)x, (NSUInteger)y, 1, 1);
  [g_engine.offscreen_tex getBytes:bgra bytesPerRow:4 fromRegion:r mipmapLevel:0];
  return ((uint32_t)bgra[2]) | ((uint32_t)bgra[1] << 8) | ((uint32_t)bgra[0] << 16) | ((uint32_t)bgra[3] << 24);
}

int32_t nb_save_offscreen_png(const uint8_t *path_utf8, int32_t path_len) {
  @autoreleasepool {
    if (!g_engine.offscreen_tex || !path_utf8 || path_len <= 0) return 0;
    uint32_t w = g_engine.offscreen_w;
    uint32_t h = g_engine.offscreen_h;
    size_t stride = (size_t)w * 4;
    uint8_t *bgra = (uint8_t *)malloc(stride * h);
    uint8_t *rgba = (uint8_t *)malloc(stride * h);
    if (!bgra || !rgba) { free(bgra); free(rgba); return 0; }

    MTLRegion r = MTLRegionMake2D(0, 0, w, h);
    [g_engine.offscreen_tex getBytes:bgra bytesPerRow:stride fromRegion:r mipmapLevel:0];
    for (size_t i = 0; i < (size_t)w * h; i++) {
      rgba[i * 4 + 0] = bgra[i * 4 + 2];
      rgba[i * 4 + 1] = bgra[i * 4 + 1];
      rgba[i * 4 + 2] = bgra[i * 4 + 0];
      rgba[i * 4 + 3] = bgra[i * 4 + 3];
    }
    free(bgra);

    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
      initWithBitmapDataPlanes:&rgba
                    pixelsWide:(NSInteger)w
                    pixelsHigh:(NSInteger)h
                 bitsPerSample:8
               samplesPerPixel:4
                      hasAlpha:YES
                      isPlanar:NO
                colorSpaceName:NSCalibratedRGBColorSpace
                   bytesPerRow:(NSInteger)stride
                  bitsPerPixel:32];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    NSString *path = [[NSString alloc] initWithBytes:path_utf8 length:(NSUInteger)path_len encoding:NSUTF8StringEncoding];
    BOOL ok = [png writeToFile:path atomically:YES];
    NB_RELEASE(path);
    NB_RELEASE(rep);
    free(rgba);
    return ok ? 1 : 0;
  }
}

// ============================================================================
// Live AppKit Host Window + CAMetalLayer + NSTextInputClient + FuncRef Re-entry
// ============================================================================

static const uint8_t *g_live_quads = NULL;
static int32_t g_live_quads_len = 0;
static NbGlyphQuad g_live_glyphs[256];
static int32_t g_live_glyph_count = 0;

@interface NbMetalView : NSView <NSTextInputClient> {
  NSMutableString *_markedText;
  NSRange _markedRange;
  NSRange _selectedRange;
}
- (void)presentOffscreenToLayer;
@end

@implementation NbMetalView

+ (Class)layerClass {
  return [CAMetalLayer class];
}

- (instancetype)initWithFrame:(NSRect)frame {
  self = [super initWithFrame:frame];
  if (self) {
    self.wantsLayer = YES;
    CAMetalLayer *ml = [CAMetalLayer layer];
    ml.device = g_engine.device;
    ml.pixelFormat = MTLPixelFormatBGRA8Unorm;
    ml.framebufferOnly = YES;
    self.layer = ml;
    _markedText = [[NSMutableString alloc] init];
    _markedRange = NSMakeRange(NSNotFound, 0);
    _selectedRange = NSMakeRange(0, 0);
  }
  return self;
}

#if !__has_feature(objc_arc)
- (void)dealloc {
  [_markedText release];
  [super dealloc];
}
#endif

- (BOOL)acceptsFirstResponder { return YES; }

- (void)presentOffscreenToLayer {
  CAMetalLayer *ml = (CAMetalLayer *)self.layer;
  if (!ml || !g_engine.offscreen_tex) return;
  CGFloat scale = self.window ? self.window.backingScaleFactor : 2.0;
  ml.contentsScale = scale;
  CGSize px = CGSizeMake(self.bounds.size.width * scale, self.bounds.size.height * scale);
  if (px.width < 1 || px.height < 1) return;
  ml.drawableSize = px;

  id<CAMetalDrawable> drawable = [ml nextDrawable];
  if (!drawable) return;

  id<MTLCommandBuffer> cb = [g_engine.queue commandBuffer];
  MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
  rp.colorAttachments[0].texture = drawable.texture;
  rp.colorAttachments[0].loadAction = MTLLoadActionDontCare;
  rp.colorAttachments[0].storeAction = MTLStoreActionStore;
  id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:rp];
  [enc setRenderPipelineState:g_engine.blit_pso];
  [enc setFragmentTexture:g_engine.offscreen_tex atIndex:0];
  [enc drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  [enc endEncoding];
  [cb presentDrawable:drawable];
  [cb commit];
}

- (void)mouseDown:(NSEvent *)event {
  NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
  if (g_event_cb) {
    g_event_cb(1, pt.x, self.bounds.size.height - pt.y);
  }
  [self presentOffscreenToLayer];
}

- (void)keyDown:(NSEvent *)event {
  [self interpretKeyEvents:@[event]];
  if (g_event_cb && _markedRange.location == NSNotFound) {
    g_event_cb(2, (double)event.keyCode, (double)event.modifierFlags);
  }
  [self presentOffscreenToLayer];
}

// --- NSTextInputClient skeleton ---
- (void)insertText:(id)string replacementRange:(NSRange)replacementRange {
  (void)replacementRange;
  NSString *s = [string isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)string string] : (NSString *)string;
  [_markedText setString:@""];
  _markedRange = NSMakeRange(NSNotFound, 0);
  if (g_event_cb) g_event_cb(3, (double)s.length, 0.0);
}

- (void)setMarkedText:(id)string selectedRange:(NSRange)selectedRange replacementRange:(NSRange)replacementRange {
  (void)replacementRange;
  NSString *s = [string isKindOfClass:[NSAttributedString class]] ? [(NSAttributedString *)string string] : (NSString *)string;
  [_markedText setString:s];
  _markedRange = s.length > 0 ? NSMakeRange(0, s.length) : NSMakeRange(NSNotFound, 0);
  _selectedRange = selectedRange;
  if (g_event_cb) g_event_cb(4, (double)s.length, (double)selectedRange.location);
}

- (void)unmarkText {
  [_markedText setString:@""];
  _markedRange = NSMakeRange(NSNotFound, 0);
}

- (NSRange)selectedRange { return _selectedRange; }
- (NSRange)markedRange { return _markedRange; }
- (BOOL)hasMarkedText { return _markedRange.location != NSNotFound; }
- (NSArray<NSAttributedStringKey> *)validAttributesForMarkedText { return @[]; }
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
  (void)range; (void)actualRange; return nil;
}
- (NSUInteger)characterIndexForPoint:(NSPoint)point { (void)point; return 0; }
- (NSRect)firstRectForCharacterRange:(NSRange)range actualRange:(NSRangePointer)actualRange {
  (void)range; (void)actualRange;
  NSRect local = NSMakeRect(80, self.bounds.size.height - 140, 2, 24);
  NSRect win = [self convertRect:local toView:nil];
  return self.window ? [self.window convertRectToScreen:win] : win;
}
- (void)doCommandBySelector:(SEL)selector { (void)selector; }

@end

@interface NbAutoCloseTarget : NSObject {
  NbMetalView *_view;
  int32_t _ticks;
}
- (instancetype)initWithView:(NbMetalView *)view;
- (void)onTick:(NSTimer *)timer;
@end

@implementation NbAutoCloseTarget
- (instancetype)initWithView:(NbMetalView *)view {
  self = [super init];
  if (self) { _view = view; _ticks = 0; }
  return self;
}
- (void)onTick:(NSTimer *)timer {
  _ticks++;
  // Trigger FuncRef callback re-entrantly from inside [NSApp run] RunLoop!
  if (g_event_cb) {
    g_event_cb(10, (double)_ticks, 0.0);
  }
  [_view presentOffscreenToLayer];
  if (_ticks >= 3) {
    [timer invalidate];
    [NSApp stop:nil];
    // Post dummy event to wake up RunLoop immediately
    NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                     location:NSZeroPoint
                                modifierFlags:0
                                    timestamp:0
                                 windowNumber:0
                                      context:nil
                                      subtype:0
                                        data1:0
                                        data2:0];
    [NSApp postEvent:ev atStart:YES];
  }
}
@end

int32_t nb_run_window_probe(int32_t width_pt, int32_t height_pt, int32_t auto_close_ms) {
  @autoreleasepool {
    if (!nb_engine_init()) return 0;
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];

    NSRect frame = NSMakeRect(200, 200, width_pt, height_pt);
    NSWindow *win = [[NSWindow alloc]
      initWithContentRect:frame
                styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable)
                  backing:NSBackingStoreBuffered
                    defer:NO];
    [win setTitle:@"NativeBit Phase 0 Probe (AppKit + Metal + CoreText)"];
    [win setReleasedWhenClosed:NO];

    NbMetalView *view = [[NbMetalView alloc] initWithFrame:NSMakeRect(0, 0, width_pt, height_pt)];
    [win setContentView:view];
    [win makeFirstResponder:view];
    [win makeKeyAndOrderFront:nil];
    [view presentOffscreenToLayer];

    NbAutoCloseTarget *closer = nil;
    if (auto_close_ms > 0) {
      closer = [[NbAutoCloseTarget alloc] initWithView:view];
      double interval = (double)auto_close_ms / 3000.0;
      if (interval < 0.016) interval = 0.016;
      [NSTimer scheduledTimerWithTimeInterval:interval
                                       target:closer
                                     selector:@selector(onTick:)
                                     userInfo:nil
                                      repeats:YES];
    }

    [NSApp run];
    [win close];
    NB_RELEASE(closer);
    NB_RELEASE(view);
    NB_RELEASE(win);
    return 1;
  }
}

// ============================================================================
// Telemetry & Basic Probe FFI Exports
// ============================================================================

int32_t nb_probe_has_arc(void) { return NB_HAS_ARC; }

int32_t nb_probe_register_cb(nb_event_cb_t cb) {
  g_event_cb = cb;
  return cb != NULL ? 1 : 0;
}

int32_t nb_probe_fire_cb(int32_t kind, double a, double b) {
  return g_event_cb ? g_event_cb(kind, a, b) : -1;
}

int32_t nb_probe_sum_borrowed_bytes(const uint8_t *buf, int32_t len) {
  int32_t sum = 0;
  for (int32_t i = 0; i < len; i++) sum += buf[i];
  return sum;
}

int32_t nb_probe_measure_utf16_text(const uint16_t *utf16, int32_t len, double font_size, double *out_width) {
  @autoreleasepool {
    CFStringRef cfstr = CFStringCreateWithCharactersNoCopy(
      kCFAllocatorDefault, utf16, (CFIndex)len, kCFAllocatorNull
    );
    if (!cfstr) return -1;
    CTFontRef font = CTFontCreateWithName(CFSTR("PingFang SC"), (CGFloat)font_size, NULL);
    if (!font) font = CTFontCreateWithName(CFSTR("Helvetica Neue"), (CGFloat)font_size, NULL);
    CFStringRef keys[] = { kCTFontAttributeName };
    CFTypeRef values[] = { font };
    CFDictionaryRef attrs = CFDictionaryCreate(
      kCFAllocatorDefault, (const void **)keys, (const void **)values, 1,
      &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    CFAttributedStringRef attr_str = CFAttributedStringCreate(kCFAllocatorDefault, cfstr, attrs);
    CTLineRef line = CTLineCreateWithAttributedString(attr_str);
    double width = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
    CFIndex glyph_count = CTLineGetGlyphCount(line);
    if (out_width) *out_width = width;
    CFRelease(line);
    CFRelease(attr_str);
    CFRelease(attrs);
    CFRelease(font);
    CFRelease(cfstr);
    return (int32_t)glyph_count;
  }
}

int32_t nb_probe_metal_device_ok(void) {
  return nb_engine_init();
}

int32_t nb_probe_gpu_is_uma(void) {
  if (!nb_engine_init()) return 0;
  return g_engine.device.hasUnifiedMemory ? 1 : 0;
}

double nb_probe_shader_compile_ms(void) { return g_engine.shader_compile_ms; }
double nb_probe_last_text_ms(void) { return g_engine.last_text_ms; }
double nb_probe_last_full_gpu_ms(void) { return g_engine.last_full_gpu_ms; }
double nb_probe_last_dirty_gpu_ms(void) { return g_engine.last_dirty_gpu_ms; }

void nb_probe_print_gpu_info(void) {
  @autoreleasepool {
    if (!nb_engine_init()) {
      printf("gpu=none\n");
      return;
    }
    printf("gpu=\"%s\" uma=%d arc=%d\n",
      g_engine.device.name.UTF8String,
      g_engine.device.hasUnifiedMemory ? 1 : 0,
      NB_HAS_ARC);
  }
}
