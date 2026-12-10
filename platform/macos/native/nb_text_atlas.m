#import "nb_internal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static uint32_t nb_float_bits_canonical(float v) {
  if (v == 0.0f) {
    v = 0.0f;
  }
  uint32_t bits = 0;
  memcpy(&bits, &v, sizeof(uint32_t));
  return bits;
}

NSString *nb_font_cache_prefix(CTFontRef ct_font, float scale_factor) {
  CFStringRef ps_name = CTFontCopyPostScriptName(ct_font);
  NSString *name = nil;
  if (ps_name != NULL) {
    name = (__bridge_transfer NSString *)ps_name;
  } else {
    CFStringRef full_name = CTFontCopyFullName(ct_font);
    name = (full_name != NULL) ? (__bridge_transfer NSString *)full_name : @"sys";
  }
  CTFontSymbolicTraits traits = CTFontGetSymbolicTraits(ct_font);
  // Use exact IEEE-754 float bits for logical pt size and backing scale so cache lookup
  // matches rasterization bit-for-bit with zero quantization drift across cache history.
  uint32_t pt_bits = nb_float_bits_canonical((float)CTFontGetSize(ct_font));
  uint32_t sc_bits = nb_float_bits_canonical(scale_factor);
  return [NSString stringWithFormat:@"%@|%u|%08x|%08x", name, (unsigned)traits, pt_bits, sc_bits];
}

static void nb_purge_glyphs_for_page_locked(
    NbAppContext *app,
    int32_t page_index,
    BOOL is_color,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs) {
  NSMutableArray<NSString *> *to_remove = [NSMutableArray array];
  for (NSString *key in app.glyphCache) {
    NSValue *val = app.glyphCache[key];
    NbCachedGlyph g;
    [val getValue:&g];
    if (g.is_color == is_color && g.page_index == page_index) {
      if (evictedGlyphs != nil && evictedGlyphs[key] == nil) {
        evictedGlyphs[key] = val;
      }
      [to_remove addObject:key];
    }
  }
  [app.glyphCache removeObjectsForKeys:to_remove];
}

static NbAtlasPage *nb_alloc_or_evict_page_locked(
    NbAppContext *app,
    BOOL is_color,
    int32_t w,
    int32_t h,
    NSMutableSet<NbAtlasPage *> *pinnedPages,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs,
    NSMutableArray<NbAtlasPage *> *transientPages,
    int32_t *out_x,
    int32_t *out_y) {
  int32_t atlas_dim = app.atlasDim;
  int32_t max_pages = app.atlasMaxPages;
  if (w > atlas_dim || h > atlas_dim) {
    return nil;
  }
  NSMutableArray<NbAtlasPage *> *pages = is_color ? app.colorPages : app.monoPages;

  // 1. Try existing persistent pages
  for (NbAtlasPage *page in pages) {
    int32_t cx = page.cursorX;
    int32_t cy = page.cursorY;
    int32_t sh = page.shelfH;
    if (cx + w > atlas_dim) {
      cx = 0;
      cy = cy + sh;
      sh = 0;
    }
    if (cy + h <= atlas_dim) {
      *out_x = cx;
      *out_y = cy;
      page.cursorX = cx + w;
      page.cursorY = cy;
      page.shelfH = (h > sh) ? h : sh;
      page.lastUsedSeq = ++app.useSeq;
      if (![pinnedPages containsObject:page]) {
        page.pinCount += 1;
        [pinnedPages addObject:page];
      }
      return page;
    }
  }

  // 2. Create a new persistent page if under cap
  if ((int32_t)pages.count < max_pages) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:(is_color ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatR8Unorm)
                                     width:(NSUInteger)atlas_dim
                                    height:(NSUInteger)atlas_dim
                                 mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageShaderRead;
    id<MTLTexture> tex = [app.device newTextureWithDescriptor:desc];
    if (tex == nil) {
      return nil;
    }
    NbAtlasPage *page = [[NbAtlasPage alloc] init];
    page.texture = tex;
    page.isColor = is_color;
    page.pageIndex = (int32_t)pages.count;
    page.cursorX = w;
    page.cursorY = 0;
    page.shelfH = h;
    page.pinCount = 1;
    page.lastUsedSeq = ++app.useSeq;
    [pages addObject:page];
    [pinnedPages addObject:page];
    *out_x = 0;
    *out_y = 0;
    return page;
  }

  // 3. Evict LRU unpinned persistent page (pinCount == 0 only!)
  NbAtlasPage *victim = nil;
  for (NbAtlasPage *page in pages) {
    if (page.pinCount == 0) {
      if (victim == nil || page.lastUsedSeq < victim.lastUsedSeq) {
        victim = page;
      }
    }
  }
  if (victim != nil) {
    nb_purge_glyphs_for_page_locked(app, victim.pageIndex, is_color, evictedGlyphs);
    app.atlasEvictions += 1;
    victim.cursorX = w;
    victim.cursorY = 0;
    victim.shelfH = h;
    victim.lastUsedSeq = ++app.useSeq;
    victim.pinCount = 1;
    [pinnedPages addObject:victim];
    *out_x = 0;
    *out_y = 0;
    return victim;
  }

  // 4. All persistent pages are pinned. Distinguish transient contention from another
  //    in-flight GPU submission (must Retry) vs this single submission's own working set
  //    exceeding max_pages (use submission-private transient overflow pages).
  for (NbAtlasPage *page in pages) {
    int32_t self_pin = [pinnedPages containsObject:page] ? 1 : 0;
    if (page.pinCount > self_pin) {
      return nil;
    }
  }
  if (transientPages == nil) {
    return nil;
  }

  // 5. Try existing submission-private transient overflow pages
  for (NbAtlasPage *page in transientPages) {
    int32_t cx = page.cursorX;
    int32_t cy = page.cursorY;
    int32_t sh = page.shelfH;
    if (cx + w > atlas_dim) {
      cx = 0;
      cy = cy + sh;
      sh = 0;
    }
    if (cy + h <= atlas_dim) {
      *out_x = cx;
      *out_y = cy;
      page.cursorX = cx + w;
      page.cursorY = cy;
      page.shelfH = (h > sh) ? h : sh;
      return page;
    }
  }

  // 6. Allocate a new submission-private transient overflow page (pageIndex >= max_pages)
  MTLTextureDescriptor *desc = [MTLTextureDescriptor
      texture2DDescriptorWithPixelFormat:(is_color ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatR8Unorm)
                                   width:(NSUInteger)atlas_dim
                                  height:(NSUInteger)atlas_dim
                               mipmapped:NO];
  desc.storageMode = MTLStorageModePrivate;
  desc.usage = MTLTextureUsageShaderRead;
  id<MTLTexture> tex = [app.device newTextureWithDescriptor:desc];
  if (tex == nil) {
    return nil;
  }
  NbAtlasPage *page = [[NbAtlasPage alloc] init];
  page.texture = tex;
  page.isColor = is_color;
  page.pageIndex = max_pages + (int32_t)transientPages.count;
  page.cursorX = w;
  page.cursorY = 0;
  page.shelfH = h;
  page.pinCount = 0;
  page.lastUsedSeq = 0;
  [transientPages addObject:page];
  *out_x = 0;
  *out_y = 0;
  return page;
}

void nb_atlas_unpin_pages_locked(NbAppContext *app, NSArray<NbAtlasPage *> *pages) {
  (void)app;
  for (NbAtlasPage *page in pages) {
    if (page.pinCount > 0) {
      page.pinCount -= 1;
    }
  }
}

// Caller MUST hold app->_lock.
BOOL nb_atlas_lookup_or_rasterize(
    NbAppContext *app,
    CTFontRef ct_font,
    NSString *font_prefix,
    CGGlyph glyph,
    float scale_factor,
    NSMutableData *stagingData,
    NbPendingBlit **pendingBlits,
    int32_t *pendingBlitCount,
    int32_t *pendingBlitCap,
    NSMutableSet<NbAtlasPage *> *pinnedPages,
    NSMutableArray<NSString *> *stagedKeys,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs,
    NSMutableArray<NbAtlasPage *> *transientMonoPages,
    NSMutableArray<NbAtlasPage *> *transientColorPages,
    NSMutableDictionary<NSString *, NSValue *> *transientGlyphCache,
    NbCachedGlyph *outGlyph) {
  NSString *key = [NSString stringWithFormat:@"%@|%u", font_prefix, (unsigned)glyph];
  NSValue *cachedVal = app.glyphCache[key];
  if (cachedVal != nil) {
    NbCachedGlyph g;
    [cachedVal getValue:&g];
    if (g.tex_w > 0 && g.tex_h > 0) {
      NSMutableArray<NbAtlasPage *> *pages = g.is_color ? app.colorPages : app.monoPages;
      if (g.page_index >= 0 && g.page_index < (int32_t)pages.count) {
        NbAtlasPage *page = pages[(NSUInteger)g.page_index];
        page.lastUsedSeq = ++app.useSeq;
        if (![pinnedPages containsObject:page]) {
          page.pinCount += 1;
          [pinnedPages addObject:page];
        }
      }
    }
    *outGlyph = g;
    return YES;
  }
  if (transientGlyphCache != nil) {
    NSValue *tVal = transientGlyphCache[key];
    if (tVal != nil) {
      NbCachedGlyph g;
      [tVal getValue:&g];
      *outGlyph = g;
      return YES;
    }
  }

  CTFontSymbolicTraits traits = CTFontGetSymbolicTraits(ct_font);
  BOOL is_color = (traits & kCTFontTraitColorGlyphs) != 0;
  // Caller validates finite scale_factor > 0 once in nb_validate_packet_v1; use the exact
  // same scale for both positioning and rasterization so no scale mismatch can occur.
  double scale = (double)scale_factor;

  // Measure and draw with the original logical-pt CTFont + CTM scale so SF optical size (opsz)
  // and font variations stay identical to CoreText shaping metrics at 2x/3x Retina.
  CGRect bbox_pt = CGRectZero;
  CTFontGetBoundingRectsForGlyphs(ct_font, kCTFontOrientationDefault, &glyph, &bbox_pt, 1);
  if (!isfinite(bbox_pt.origin.x) || !isfinite(bbox_pt.origin.y) ||
      !isfinite(bbox_pt.size.width) || !isfinite(bbox_pt.size.height)) {
    NbCachedGlyph empty;
    memset(&empty, 0, sizeof(empty));
    empty.is_color = is_color;
    app.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
    *outGlyph = empty;
    return YES;
  }
  double sx0 = bbox_pt.origin.x * scale;
  double sy0 = bbox_pt.origin.y * scale;
  double sx1 = (bbox_pt.origin.x + bbox_pt.size.width) * scale;
  double sy1 = (bbox_pt.origin.y + bbox_pt.size.height) * scale;
  double bbox_w_px = sx1 - sx0;
  double bbox_h_px = sy1 - sy0;
  if (bbox_pt.size.width <= 0.0 || bbox_pt.size.height <= 0.0 ||
      bbox_w_px <= 0.01 || bbox_h_px <= 0.01) {
    NbCachedGlyph empty;
    memset(&empty, 0, sizeof(empty));
    empty.is_color = is_color;
    app.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
    *outGlyph = empty;
    return YES;
  }

  // Fit oversized glyphs (> atlas_dim) into the atlas via proportional downscale while
  // keeping exact screen-space geometry (draw_w_px/draw_h_px/bearing), so huge font sizes
  // or extreme scales render cleanly and NEVER cause a permanent Retry livelock.
  int32_t atlas_dim = app.atlasDim;
  double fit = 1.0;
  double rscale = scale;
  double fmin_x = 0.0, fmin_y = 0.0, fmax_x = 0.0, fmax_y = 0.0;
  BOOL needs_fit = (!isfinite(sx0) || !isfinite(sy0) || !isfinite(sx1) || !isfinite(sy1) ||
                    !isfinite(bbox_w_px) || !isfinite(bbox_h_px));
  if (!needs_fit) {
    fmin_x = floor(sx0) - 1.0;
    fmin_y = floor(sy0) - 1.0;
    fmax_x = ceil(sx1) + 1.0;
    fmax_y = ceil(sy1) + 1.0;
    needs_fit = ((fmax_x - fmin_x) > (double)atlas_dim ||
                 (fmax_y - fmin_y) > (double)atlas_dim);
  }
  if (needs_fit) {
    double target_max = (double)(atlas_dim - 4);
    rscale = fmin(target_max / bbox_pt.size.width, target_max / bbox_pt.size.height);
    fit = rscale / scale;
    if (!isfinite(rscale) || rscale <= 0.0 || !isfinite(fit) || fit <= 0.0) {
      NbCachedGlyph empty;
      memset(&empty, 0, sizeof(empty));
      empty.is_color = is_color;
      app.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
      *outGlyph = empty;
      return YES;
    }
    fmin_x = floor(bbox_pt.origin.x * rscale) - 1.0;
    fmin_y = floor(bbox_pt.origin.y * rscale) - 1.0;
    fmax_x = ceil((bbox_pt.origin.x + bbox_pt.size.width) * rscale) + 1.0;
    fmax_y = ceil((bbox_pt.origin.y + bbox_pt.size.height) * rscale) + 1.0;
    if (!isfinite(fmin_x) || !isfinite(fmin_y) || !isfinite(fmax_x) || !isfinite(fmax_y) ||
        (fmax_x - fmin_x) > (double)atlas_dim || (fmax_y - fmin_y) > (double)atlas_dim) {
      NbCachedGlyph empty;
      memset(&empty, 0, sizeof(empty));
      empty.is_color = is_color;
      app.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
      *outGlyph = empty;
      return YES;
    }
  }
  int32_t min_x = (int32_t)fmin_x;
  int32_t min_y = (int32_t)fmin_y;
  int32_t max_x = (int32_t)fmax_x;
  int32_t max_y = (int32_t)fmax_y;
  int32_t gw = max_x - min_x;
  int32_t gh = max_y - min_y;

  int32_t dst_x = 0;
  int32_t dst_y = 0;
  NSMutableArray<NbAtlasPage *> *transientPages =
      is_color ? transientColorPages : transientMonoPages;
  NbAtlasPage *page = nb_alloc_or_evict_page_locked(
      app, is_color, gw, gh, pinnedPages, evictedGlyphs, transientPages, &dst_x, &dst_y);
  if (page == nil) {
    return NO;
  }

  NSUInteger bpp = is_color ? 4 : 1;
  NSUInteger row_bytes = (((NSUInteger)gw * bpp) + (NSUInteger)3) & ~(NSUInteger)3;
  NSUInteger total_bytes = row_bytes * (NSUInteger)gh;

  // Align staging offset to 16 bytes with full 64-bit NSUInteger mask and overflow guards
  NSUInteger cur_len = stagingData.length;
  if (cur_len > NSUIntegerMax - (NSUInteger)15) {
    return NO;
  }
  NSUInteger aligned_off = (cur_len + (NSUInteger)15) & ~(NSUInteger)15;
  if (total_bytes > NSUIntegerMax - aligned_off) {
    return NO;
  }
  NSUInteger needed_len = aligned_off + total_bytes;
  if (app.device != nil && needed_len > app.device.maxBufferLength) {
    return NO;
  }
  if (aligned_off > cur_len) {
    uint8_t zeros[16] = {0};
    [stagingData appendBytes:zeros length:(aligned_off - cur_len)];
  }
  [stagingData increaseLengthBy:total_bytes];
  uint8_t *pixels = ((uint8_t *)stagingData.mutableBytes) + aligned_off;
  memset(pixels, 0, total_bytes);

  CGColorSpaceRef cs = is_color ? CGColorSpaceCreateWithName(kCGColorSpaceSRGB)
                                : CGColorSpaceCreateDeviceGray();
  CGBitmapInfo bmp_info = is_color
                              ? (CGBitmapInfo)(kCGImageAlphaPremultipliedFirst |
                                               kCGBitmapByteOrder32Little)
                              : (CGBitmapInfo)kCGImageAlphaNone;
  CGContextRef cg = CGBitmapContextCreate(pixels, (size_t)gw, (size_t)gh, 8, row_bytes, cs, bmp_info);
  CGColorSpaceRelease(cs);
  if (cg == NULL) {
    return NO;
  }

  CGContextSetAllowsAntialiasing(cg, true);
  CGContextSetShouldAntialias(cg, true);
  CGContextSetAllowsFontSmoothing(cg, false);
  CGContextSetShouldSmoothFonts(cg, false);
  CGContextSetAllowsFontSubpixelPositioning(cg, true);
  CGContextSetShouldSubpixelPositionFonts(cg, true);
  if (!is_color) {
    CGContextSetGrayFillColor(cg, 1.0, 1.0);
  }

  // CoreGraphics origin is bottom-left; Translate(-min_x, -min_y) * Scale(rscale, rscale) maps
  // logical-pt glyph coordinates snugly into [1..gw-1, 1..gh-1] with exact optical size.
  CGContextTranslateCTM(cg, (CGFloat)(-min_x), (CGFloat)(-min_y));
  CGContextScaleCTM(cg, (CGFloat)rscale, (CGFloat)rscale);
  CGPoint draw_pos = CGPointZero;
  CTFontDrawGlyphs(ct_font, &glyph, &draw_pos, 1, cg);
  CGContextRelease(cg);

  // Record staged blit for Metal BlitCommandEncoder
  if (*pendingBlitCount >= *pendingBlitCap) {
    int32_t next_cap = (*pendingBlitCap == 0) ? 64 : (*pendingBlitCap * 2);
    NbPendingBlit *grown = (NbPendingBlit *)realloc(*pendingBlits, (size_t)next_cap * sizeof(NbPendingBlit));
    if (grown == NULL) {
      return NO;
    }
    *pendingBlits = grown;
    *pendingBlitCap = next_cap;
  }
  NbPendingBlit blit;
  blit.page_index = page.pageIndex;
  blit.is_color = is_color;
  blit.dst_x = dst_x;
  blit.dst_y = dst_y;
  blit.width = gw;
  blit.height = gh;
  blit.staging_offset = aligned_off;
  blit.bytes_per_row = row_bytes;
  (*pendingBlits)[(*pendingBlitCount)++] = blit;

  NbCachedGlyph g;
  g.page_index = page.pageIndex;
  g.is_color = is_color;
  g.tex_x = dst_x;
  g.tex_y = dst_y;
  g.tex_w = gw;
  g.tex_h = gh;
  g.draw_w_px = (fit == 1.0) ? (float)gw : (float)((double)gw / fit);
  g.draw_h_px = (fit == 1.0) ? (float)gh : (float)((double)gh / fit);
  g.bearing_x_px = (fit == 1.0) ? (float)min_x : (float)((double)min_x / fit);
  // Top edge of bitmap is at baseline_y - max_y (Y-down screen coords)
  g.bearing_y_px = (fit == 1.0) ? (float)max_y : (float)((double)max_y / fit);
  // Persistent pages (< max_pages) enter shared glyphCache & stagedKeys;
  // submission-private transient overflow pages (>= max_pages) stay local to this frame.
  NSValue *boxed = [NSValue valueWithBytes:&g objCType:@encode(NbCachedGlyph)];
  if (page.pageIndex < app.atlasMaxPages) {
    app.glyphCache[key] = boxed;
    if (stagedKeys != nil) {
      [stagedKeys addObject:key];
    }
  } else if (transientGlyphCache != nil) {
    transientGlyphCache[key] = boxed;
  }
  *outGlyph = g;
  return YES;
}

static void nb_free_shaped_lines(NbHostShapedLine *lines, int32_t count) {
  if (lines == NULL) {
    return;
  }
  for (int32_t i = 0; i < count; i++) {
    if (lines[i].ct_line != NULL) {
      CFRelease(lines[i].ct_line);
      lines[i].ct_line = NULL;
    }
  }
  free(lines);
}

static BOOL nb_append_shaped_line(
    NbHostShapedLine **lines_ptr,
    int32_t *count_ptr,
    int32_t *cap_ptr,
    const NbHostShapedLine *ln) {
  if (*count_ptr >= *cap_ptr) {
    if (*cap_ptr > INT32_MAX / 2) {
      if (ln->ct_line != NULL) {
        CFRelease(ln->ct_line);
      }
      return NO;
    }
    int32_t next_cap = (*cap_ptr == 0) ? 8 : (*cap_ptr * 2);
    NbHostShapedLine *grown =
        (NbHostShapedLine *)realloc(*lines_ptr, (size_t)next_cap * sizeof(NbHostShapedLine));
    if (grown == NULL) {
      if (ln->ct_line != NULL) {
        CFRelease(ln->ct_line);
      }
      return NO;
    }
    *lines_ptr = grown;
    *cap_ptr = next_cap;
  }
  (*lines_ptr)[(*count_ptr)++] = *ln;
  return YES;
}

uint32_t nb_host_shape_paragraph(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    uint32_t *out_meta,
    float *out_size) {
  if (app_handle == 0 || out_meta == NULL || out_size == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    float size_pt = (isfinite(font_size_pt) && font_size_pt > 0.0f) ? font_size_pt : 14.0f;
    if (size_pt > 2048.0f) {
      size_pt = 2048.0f;
    }
    // Negative or non-finite max_w_pt means unconstrained (no soft wrap);
    // max_w_pt >= 0.0f wraps at that width (0.0f = narrowest wrap, 1 cluster per line).
    BOOL constrained = isfinite(max_w_pt) && max_w_pt >= 0.0f;
    double suggest_w = constrained ? ((max_w_pt > 0.0f) ? (double)max_w_pt : 1.0e-3) : 1.0e7;
    int32_t len = (utf16 != NULL && utf16_len > 0) ? utf16_len : 0;

    CTFontRef base_font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, (CGFloat)size_pt, NULL);
    if (base_font == NULL) {
      return 0;
    }
    float default_asc = (float)CTFontGetAscent(base_font);
    float default_desc = (float)CTFontGetDescent(base_font);
    float default_lead = (float)CTFontGetLeading(base_font);

    int32_t cap = 8;
    int32_t count = 0;
    NbHostShapedLine *lines = (NbHostShapedLine *)calloc((size_t)cap, sizeof(NbHostShapedLine));
    if (lines == NULL) {
      CFRelease(base_font);
      return 0;
    }

    float max_line_w = 0.0f;
    float total_h = 0.0f;
    BOOL ok = YES;

    if (len == 0) {
      NbHostShapedLine empty_ln = {
          0, 0, 0.0f, default_asc, default_desc, default_lead, default_asc,
          0.0f, 0.0f, 0.0f, 0.0f, NULL};
      ok = nb_append_shaped_line(&lines, &count, &cap, &empty_ln);
      total_h = default_asc + default_desc + default_lead;
    } else {
      NSString *str = [[NSString alloc] initWithCharacters:utf16 length:(NSUInteger)len];
      NSDictionary *attrs = @{
        (__bridge NSString *)kCTFontAttributeName : (__bridge id)base_font,
      };
      NSAttributedString *attr_str = [[NSAttributedString alloc] initWithString:str attributes:attrs];
      CTTypesetterRef ts = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);
      if (ts == NULL) {
        nb_free_shaped_lines(lines, count);
        CFRelease(base_font);
        return 0;
      }

      CFIndex start = 0;
      while (ok && start < (CFIndex)len) {
        // Handle explicit '\n' line by line (trailing '\n' terminates its line without
        // appending an extra empty line, matching DeterministicMetricsShaper).
        CFIndex hard_end = start;
        while (hard_end < (CFIndex)len && utf16[hard_end] != 0x000A) {
          hard_end++;
        }
        if (hard_end == start) {
          NbHostShapedLine blank_ln = {
              (int32_t)start, 0, 0.0f, default_asc, default_desc, default_lead,
              total_h + default_asc, 0.0f, 0.0f, 0.0f, 0.0f, NULL};
          if (!nb_append_shaped_line(&lines, &count, &cap, &blank_ln)) {
            ok = NO;
            break;
          }
          total_h += default_asc + default_desc + default_lead;
          start = hard_end + 1;
          continue;
        }

        CFIndex seg_pos = start;
        while (ok && seg_pos < hard_end) {
          CFIndex take = hard_end - seg_pos;
          // Always query CTTypesetterSuggestLineBreak (using 1e7 when unconstrained) so secondary
          // Unicode breaks (\r, U+2028/2029, NEL, \v, \f) behave identically for constrained and unconstrained.
          CFIndex suggested = CTTypesetterSuggestLineBreak(ts, seg_pos, suggest_w);
          if (suggested <= 0) {
            // Keep UTF-16 surrogate pairs indivisible even on degenerate zero-width fallback.
            if (seg_pos + 1 < hard_end &&
                utf16[seg_pos] >= 0xD800 && utf16[seg_pos] <= 0xDBFF &&
                utf16[seg_pos + 1] >= 0xDC00 && utf16[seg_pos + 1] <= 0xDFFF) {
              suggested = 2;
            } else {
              suggested = 1;
            }
          }
          if (suggested < take) {
            take = suggested;
          }
          CTLineRef ct_line = CTTypesetterCreateLine(ts, CFRangeMake(seg_pos, take));
          CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
          double w = (ct_line != NULL)
                         ? CTLineGetTypographicBounds(ct_line, &asc, &desc, &lead)
                         : 0.0;
          double trailing_ws =
              (ct_line != NULL) ? CTLineGetTrailingWhitespaceWidth(ct_line) : 0.0;
          double visible_w = w - trailing_ws;
          float line_asc = (asc > 0.0) ? (float)asc : default_asc;
          float line_desc = (desc > 0.0) ? (float)desc : default_desc;
          float line_lead = (lead > 0.0) ? (float)lead : default_lead;
          float line_w = (visible_w > 0.0) ? (float)visible_w : 0.0f;

          float ink_l = 0.0f, ink_t = 0.0f, ink_r = 0.0f, ink_b = 0.0f;
          if (ct_line != NULL) {
            CGRect gpb = CTLineGetBoundsWithOptions(ct_line, kCTLineBoundsUseGlyphPathBounds);
            if (!CGRectIsEmpty(gpb) &&
                isfinite(gpb.origin.x) && isfinite(gpb.origin.y) &&
                isfinite(gpb.size.width) && isfinite(gpb.size.height)) {
              // Convert CoreText Y-up relative-to-baseline bounds into Y-down relative-to-baseline
              ink_l = (float)gpb.origin.x;
              ink_r = (float)(gpb.origin.x + gpb.size.width);
              ink_t = (float)(-(gpb.origin.y + gpb.size.height));
              ink_b = (float)(-gpb.origin.y);
            }
          }

          NbHostShapedLine ln = {
              (int32_t)seg_pos, (int32_t)take, line_w, line_asc, line_desc, line_lead,
              total_h + line_asc, ink_l, ink_t, ink_r, ink_b, ct_line};
          if (!nb_append_shaped_line(&lines, &count, &cap, &ln)) {
            ok = NO;
            break;
          }
          if (line_w > max_line_w) {
            max_line_w = line_w;
          }
          total_h += line_asc + line_desc + line_lead;
          seg_pos += take;
        }
        start = (hard_end < (CFIndex)len) ? (hard_end + 1) : hard_end;
      }

      CFRelease(ts);
    }
    CFRelease(base_font);

    if (!ok) {
      nb_free_shaped_lines(lines, count);
      return 0;
    }

    os_unfair_lock_lock(&app->_lock);
    uint32_t sid = 0;
    for (uint32_t tries = 0; tries < 64; tries++) {
      uint32_t cand = app.nextShapeId++;
      if (cand == 0) {
        cand = app.nextShapeId++;
      }
      if (app.shapeTable[@(cand)] == nil) {
        sid = cand;
        break;
      }
    }
    if (sid == 0) {
      os_unfair_lock_unlock(&app->_lock);
      nb_free_shaped_lines(lines, count);
      return 0;
    }
    uint32_t epoch = app.fontEpoch;
    NbHostShapedParagraph *para = [[NbHostShapedParagraph alloc] init];
    para.shapeId = sid;
    para.fontEpoch = epoch;
    para.widthPt = max_line_w;
    para.heightPt = total_h;
    para.lineCount = count;
    para.lines = lines;
    app.shapeTable[@(sid)] = para;
    os_unfair_lock_unlock(&app->_lock);

    out_meta[0] = sid;
    out_meta[1] = epoch;
    out_meta[2] = (uint32_t)count;
    out_meta[3] = 0U;
    out_size[0] = max_line_w;
    out_size[1] = total_h;
    return sid;
  }
}

int32_t nb_host_shape_read_lines(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t *out_ints,
    float *out_floats,
    int32_t capacity) {
  if (app_handle == 0 || shape_id == 0 || out_ints == NULL || out_floats == NULL || capacity < 0) {
    return -1;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&app->_lock);
    NbHostShapedParagraph *para = app.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != app.fontEpoch) {
      os_unfair_lock_unlock(&app->_lock);
      return -1;
    }
    int32_t n = (para.lineCount < capacity) ? para.lineCount : capacity;
    for (int32_t i = 0; i < n; i++) {
      const NbHostShapedLine *ln = &para.lines[i];
      out_ints[i * 2 + 0] = ln->utf16_start;
      out_ints[i * 2 + 1] = ln->utf16_len;
      out_floats[i * 9 + 0] = ln->width_pt;
      out_floats[i * 9 + 1] = ln->ascent_pt;
      out_floats[i * 9 + 2] = ln->descent_pt;
      out_floats[i * 9 + 3] = ln->leading_pt;
      out_floats[i * 9 + 4] = ln->baseline_y_pt;
      out_floats[i * 9 + 5] = ln->ink_left_pt;
      out_floats[i * 9 + 6] = ln->ink_top_pt;
      out_floats[i * 9 + 7] = ln->ink_right_pt;
      out_floats[i * 9 + 8] = ln->ink_bottom_pt;
    }
    os_unfair_lock_unlock(&app->_lock);
    return n;
  }
}

void nb_host_release_shape(int64_t app_handle, uint32_t shape_id) {
  if (app_handle == 0 || shape_id == 0) {
    return;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&app->_lock);
    [app.shapeTable removeObjectForKey:@(shape_id)];
    os_unfair_lock_unlock(&app->_lock);
  }
}

int32_t nb_host_shape_caret_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    int32_t abs_utf16,
    float *out_x_pt) {
  if (app_handle == 0 || shape_id == 0 || out_x_pt == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    CTLineRef ct_line = NULL;
    os_unfair_lock_lock(&app->_lock);
    NbHostShapedParagraph *para = app.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != app.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&app->_lock);
      return 0;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    int32_t lo = ln->utf16_start;
    int32_t hi = ln->utf16_start + ln->utf16_len;
    if (abs_utf16 < lo || abs_utf16 > hi) {
      os_unfair_lock_unlock(&app->_lock);
      return 0;
    }
    if (ln->ct_line == NULL) {
      os_unfair_lock_unlock(&app->_lock);
      *out_x_pt = 0.0f;
      return 1;
    }
    ct_line = (CTLineRef)CFRetain(ln->ct_line);
    os_unfair_lock_unlock(&app->_lock);

    CGFloat off = CTLineGetOffsetForStringIndex(ct_line, (CFIndex)abs_utf16, NULL);
    CFRelease(ct_line);
    *out_x_pt = (isfinite(off) && off >= 0.0) ? (float)off : 0.0f;
    return 1;
  }
}

int32_t nb_host_shape_utf16_for_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    float x_pt,
    int32_t *out_utf16) {
  if (app_handle == 0 || shape_id == 0 || out_utf16 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *app = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    CTLineRef ct_line = NULL;
    int32_t lo = 0;
    int32_t hi = 0;
    os_unfair_lock_lock(&app->_lock);
    NbHostShapedParagraph *para = app.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != app.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&app->_lock);
      return 0;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    lo = ln->utf16_start;
    hi = ln->utf16_start + ln->utf16_len;
    if (ln->ct_line == NULL) {
      os_unfair_lock_unlock(&app->_lock);
      *out_utf16 = lo;
      return 1;
    }
    ct_line = (CTLineRef)CFRetain(ln->ct_line);
    os_unfair_lock_unlock(&app->_lock);

    if (isnan(x_pt) || (isinf(x_pt) && x_pt < 0.0f)) {
      CFRelease(ct_line);
      *out_utf16 = lo;
      return 1;
    }
    if (isinf(x_pt) && x_pt > 0.0f) {
      CFRelease(ct_line);
      *out_utf16 = hi;
      return 1;
    }
    CFIndex idx = CTLineGetStringIndexForPosition(ct_line, CGPointMake((CGFloat)x_pt, 0.0));
    CFRelease(ct_line);
    if (idx == kCFNotFound || idx < (CFIndex)lo) {
      idx = (CFIndex)lo;
    } else if (idx > (CFIndex)hi) {
      idx = (CFIndex)hi;
    }
    *out_utf16 = (int32_t)idx;
    return 1;
  }
}
