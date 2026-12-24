#import "nb_apple_internal.h"
#import <objc/runtime.h>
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
    NbResourceDomain *domain,
    int32_t page_index,
    BOOL is_color,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs) {
  NSMutableArray<NSString *> *to_remove = [NSMutableArray array];
  for (NSString *key in domain.glyphCache) {
    NSValue *val = domain.glyphCache[key];
    NbCachedGlyph g;
    [val getValue:&g];
    if (g.is_color == is_color && g.page_index == page_index) {
      if (evictedGlyphs != nil && evictedGlyphs[key] == nil) {
        evictedGlyphs[key] = val;
      }
      [to_remove addObject:key];
    }
  }
  [domain.glyphCache removeObjectsForKeys:to_remove];
}

static NbAtlasPage *nb_alloc_or_evict_page_locked(
    NbResourceDomain *domain,
    BOOL is_color,
    int32_t w,
    int32_t h,
    NSMutableSet<NbAtlasPage *> *pinnedPages,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs,
    NSMutableArray<NbAtlasPage *> *transientPages,
    int32_t *out_x,
    int32_t *out_y) {
  NbAppContext *app = domain.app;
  if (app == nil || app.device == nil) {
    return nil;
  }
  int32_t atlas_dim = domain.atlasDim;
  int32_t max_pages = domain.atlasMaxPages;
  if (w > atlas_dim || h > atlas_dim) {
    return nil;
  }
  NSMutableArray<NbAtlasPage *> *pages = is_color ? domain.colorPages : domain.monoPages;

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
      page.lastUsedSeq = ++domain.useSeq;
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
    page.lastUsedSeq = ++domain.useSeq;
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
    nb_purge_glyphs_for_page_locked(domain, victim.pageIndex, is_color, evictedGlyphs);
    domain.atlasEvictions += 1;
    victim.cursorX = w;
    victim.cursorY = 0;
    victim.shelfH = h;
    victim.lastUsedSeq = ++domain.useSeq;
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

void nb_atlas_unpin_pages_locked(NbResourceDomain *domain, NSArray<NbAtlasPage *> *pages) {
  (void)domain;
  for (NbAtlasPage *page in pages) {
    if (page.pinCount > 0) {
      page.pinCount -= 1;
    }
  }
}

static BOOL nb_append_pending_blit(
    NbPendingBlit **pendingBlits,
    int32_t *pendingBlitCount,
    int32_t *pendingBlitCap,
    NbPendingBlit blit) {
  if (*pendingBlitCount >= *pendingBlitCap) {
    int32_t next_cap = (*pendingBlitCap == 0) ? 64 : (*pendingBlitCap * 2);
    NbPendingBlit *grown = (NbPendingBlit *)realloc(
        *pendingBlits, (size_t)next_cap * sizeof(NbPendingBlit));
    if (grown == NULL) {
      return NO;
    }
    *pendingBlits = grown;
    *pendingBlitCap = next_cap;
  }
  (*pendingBlits)[(*pendingBlitCount)++] = blit;
  return YES;
}

// Caller MUST hold domain->_lock.
BOOL nb_atlas_lookup_or_rasterize(
    NbResourceDomain *domain,
    CTFontRef ct_font,
    NSString *font_prefix,
    CGGlyph glyph,
    float scale_factor,
    NSMutableData *stagingData,
    NbPendingBlit **pendingBlits,
    int32_t *pendingBlitCount,
    int32_t *pendingBlitCap,
    NSMutableSet<NbAtlasPage *> *pinnedPages,
    NSMutableDictionary<NSString *, NSNumber *> *stagedTokens,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs,
    NSMutableArray<NbAtlasPage *> *transientMonoPages,
    NSMutableArray<NbAtlasPage *> *transientColorPages,
    NSMutableDictionary<NSString *, NSValue *> *transientGlyphCache,
    NSData **coverage, NbCachedGlyph *outGlyph) {
  static char alphaKey;
  NSString *key = [NSString stringWithFormat:@"%@|%@|%u", coverage ? @"INK" : @"FONT", font_prefix, (unsigned)glyph];
  NSValue *cachedVal = domain.glyphCache[key];
  if (cachedVal != nil) {
    domain.glyphCacheHits += 1ULL;
    NbCachedGlyph g;
    [cachedVal getValue:&g];
    if (g.tex_w > 0 && g.tex_h > 0) {
      NSMutableArray<NbAtlasPage *> *pages = g.is_color ? domain.colorPages : domain.monoPages;
      if (g.page_index >= 0 && g.page_index < (int32_t)pages.count) {
        NbAtlasPage *page = pages[(NSUInteger)g.page_index];
        page.lastUsedSeq = ++domain.useSeq;
        if (![pinnedPages containsObject:page]) {
          page.pinCount += 1;
          [pinnedPages addObject:page];
        }
      }
    }
    if (coverage) *coverage = objc_getAssociatedObject(cachedVal, &alphaKey);
    *outGlyph = g;
    return YES;
  }
  if (transientGlyphCache != nil) {
    NSValue *tVal = transientGlyphCache[key];
    if (tVal != nil) {
      domain.glyphCacheHits += 1ULL;
      NbCachedGlyph g;
      [tVal getValue:&g];
      if (coverage) *coverage = objc_getAssociatedObject(tVal, &alphaKey);
      *outGlyph = g;
      return YES;
    }
  }
  domain.glyphCacheMisses += 1ULL;

  CTFontSymbolicTraits traits = CTFontGetSymbolicTraits(ct_font);
  BOOL is_color = (traits & kCTFontTraitColorGlyphs) != 0;
  double scale = (double)scale_factor;

  CGRect bbox_pt = CGRectZero;
  CTFontGetBoundingRectsForGlyphs(ct_font, kCTFontOrientationDefault, &glyph, &bbox_pt, 1);
  if (!isfinite(bbox_pt.origin.x) || !isfinite(bbox_pt.origin.y) ||
      !isfinite(bbox_pt.size.width) || !isfinite(bbox_pt.size.height)) {
    NbCachedGlyph empty;
    memset(&empty, 0, sizeof(empty));
    empty.is_color = is_color;
    empty.alloc_token = ++domain.nextAllocToken;
    domain.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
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
    empty.alloc_token = ++domain.nextAllocToken;
    domain.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
    *outGlyph = empty;
    return YES;
  }

  int32_t atlas_dim = domain.atlasDim;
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
      empty.alloc_token = ++domain.nextAllocToken;
      domain.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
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
      empty.alloc_token = ++domain.nextAllocToken;
      domain.glyphCache[key] = [NSValue valueWithBytes:&empty objCType:@encode(NbCachedGlyph)];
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
      domain, is_color, gw, gh, pinnedPages, evictedGlyphs, transientPages, &dst_x, &dst_y);
  if (page == nil) {
    return NO;
  }

  NSUInteger bpp = is_color ? 4 : 1;
  NSUInteger row_bytes = (((NSUInteger)gw * bpp) + (NSUInteger)3) & ~(NSUInteger)3;
  NSUInteger total_bytes = row_bytes * (NSUInteger)gh;

  NSUInteger cur_len = stagingData.length;
  if (cur_len > NSUIntegerMax - (NSUInteger)15) {
    return NO;
  }
  NSUInteger aligned_off = (cur_len + (NSUInteger)15) & ~(NSUInteger)15;
  if (total_bytes > NSUIntegerMax - aligned_off) {
    return NO;
  }
  NSUInteger needed_len = aligned_off + total_bytes;
  NbAppContext *app = domain.app;
  if (app != nil && app.device != nil && needed_len > app.device.maxBufferLength) {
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

  CGContextTranslateCTM(cg, (CGFloat)(-min_x), (CGFloat)(-min_y));
  CGContextScaleCTM(cg, (CGFloat)rscale, (CGFloat)rscale);
  CGPoint draw_pos = CGPointZero;
  CTFontDrawGlyphs(ct_font, &glyph, &draw_pos, 1, cg);
  CGContextRelease(cg);

  NbPendingBlit blit;
  blit.page_index = page.pageIndex;
  blit.is_color = is_color;
  blit.dst_x = dst_x;
  blit.dst_y = dst_y;
  blit.width = gw;
  blit.height = gh;
  blit.staging_offset = aligned_off;
  blit.bytes_per_row = row_bytes;
  if (!nb_append_pending_blit(pendingBlits, pendingBlitCount, pendingBlitCap, blit)) {
    return NO;
  }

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
  g.bearing_y_px = (fit == 1.0) ? (float)max_y : (float)((double)max_y / fit);
  g.alloc_token = ++domain.nextAllocToken;

  NSValue *boxed = [NSValue valueWithBytes:&g objCType:@encode(NbCachedGlyph)];
  if (coverage) {
    NSMutableData *mask = [NSMutableData dataWithLength:(NSUInteger)gw * gh];
    for (int y = 0; y < gh; ++y) for (int x = 0; x < gw; ++x)
      ((uint8_t *)mask.mutableBytes)[y*gw+x] = pixels[y*row_bytes + (x+1)*bpp-1];
    objc_setAssociatedObject(boxed, &alphaKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    *coverage = mask;
  }
  if (page.pageIndex < domain.atlasMaxPages) {
    domain.glyphCache[key] = boxed;
    if (stagedTokens != nil) {
      stagedTokens[key] = @(g.alloc_token);
    }
  } else if (transientGlyphCache != nil) {
    transientGlyphCache[key] = boxed;
  }
  *outGlyph = g;
  return YES;
}

// Caller MUST hold domain->_lock.
// Rasterizes an SF Symbol (via verified RGBA8 scratch + alpha extraction) or RawR8 mask into
// an R8 mono atlas page with a 1px zeroed transparent gutter on all four sides.
BOOL nb_atlas_lookup_or_rasterize_icon(
    NbResourceDomain *domain,
    NbHostIconEntry *icon,
    float scale_factor,
    NSMutableData *stagingData,
    NbPendingBlit **pendingBlits,
    int32_t *pendingBlitCount,
    int32_t *pendingBlitCap,
    NSMutableSet<NbAtlasPage *> *pinnedPages,
    NSMutableDictionary<NSString *, NSNumber *> *stagedTokens,
    NSMutableDictionary<NSString *, NSValue *> *evictedGlyphs,
    NSMutableArray<NbAtlasPage *> *transientMonoPages,
    NSMutableArray<NbAtlasPage *> *transientColorPages,
    NSMutableDictionary<NSString *, NSValue *> *transientGlyphCache,
    NbCachedGlyph *outGlyph) {
  (void)transientColorPages;
  NSString *key = icon.isSfSymbol
      ? [NSString stringWithFormat:@"ICON|%u|%u|%08x",
            domain.iconEpoch, icon.iconId, nb_float_bits_canonical(scale_factor)]
      : [NSString stringWithFormat:@"ICON|%u|%u", domain.iconEpoch, icon.iconId];

  NSValue *cachedVal = domain.glyphCache[key];
  if (cachedVal != nil) {
    NbCachedGlyph g;
    [cachedVal getValue:&g];
    if (g.tex_w > 0 && g.tex_h > 0 &&
        g.page_index >= 0 && g.page_index < (int32_t)domain.monoPages.count) {
      NbAtlasPage *page = domain.monoPages[(NSUInteger)g.page_index];
      page.lastUsedSeq = ++domain.useSeq;
      if (![pinnedPages containsObject:page]) {
        page.pinCount += 1;
        [pinnedPages addObject:page];
      }
    }
    *outGlyph = g;
    return YES;
  }
  if (transientGlyphCache != nil) {
    NSValue *tVal = transientGlyphCache[key];
    if (tVal != nil) {
      domain.glyphCacheHits += 1ULL;
      NbCachedGlyph g;
      [tVal getValue:&g];
      *outGlyph = g;
      return YES;
    }
  }
  domain.glyphCacheMisses += 1ULL;

  int32_t atlas_dim = domain.atlasDim;
  int32_t max_inner = atlas_dim - 2;
  if (max_inner < 1) {
    return NO;
  }

  int32_t iw = 0;
  int32_t ih = 0;
  uint8_t *alpha_src = NULL; // owned temporary buffer of size iw * ih

  if (icon.isSfSymbol) {
    double meas_w = 0.0;
    double meas_h = 0.0;
    if (!nb_apple_measure_sf_symbol(
            icon.symbolName, icon.pointSizePt, icon.weight, &meas_w, &meas_h)) {
      return NO;
    }
    double w_pt = (meas_w > 0.0) ? meas_w : (double)icon.pointSizePt;
    double h_pt = (meas_h > 0.0) ? meas_h : (double)icon.pointSizePt;
    double sc = (isfinite(scale_factor) && scale_factor > 0.0f) ? (double)scale_factor : 1.0;
    double raw_w = round(w_pt * sc);
    double raw_h = round(h_pt * sc);
    if (raw_w < 1.0) raw_w = 1.0;
    if (raw_h < 1.0) raw_h = 1.0;
    if (raw_w > (double)max_inner || raw_h > (double)max_inner) {
      double fit = fmin((double)max_inner / raw_w, (double)max_inner / raw_h);
      raw_w = floor(raw_w * fit);
      raw_h = floor(raw_h * fit);
      if (raw_w < 1.0) raw_w = 1.0;
      if (raw_h < 1.0) raw_h = 1.0;
    }
    iw = (int32_t)raw_w;
    ih = (int32_t)raw_h;

    // Empirically verified on macOS: draw configured SF Symbol into zeroed RGBA8 premultiplied-last
    // sRGB CGBitmapContext (direct kCGImageAlphaOnly returns 0 alpha), then extract byte [3] (alpha).
    size_t rgba_row = (size_t)iw * 4U;
    uint8_t *rgba_buf = (uint8_t *)calloc((size_t)ih, rgba_row);
    if (rgba_buf == NULL) {
      return NO;
    }
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGBitmapInfo bi =
        (CGBitmapInfo)(kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextRef cg = CGBitmapContextCreate(
        rgba_buf, (size_t)iw, (size_t)ih, 8, rgba_row, cs, bi);
    CGColorSpaceRelease(cs);
    if (cg == NULL) {
      free(rgba_buf);
      return NO;
    }
    // Aspect-fit centered inside (iw, ih) with row 0 = top (standard non-flipped CG context).
    double fit_s = fmin((double)iw / w_pt, (double)ih / h_pt);
    double dw = w_pt * fit_s;
    double dh = h_pt * fit_s;
    CGRect dstRect = CGRectMake(
        ((double)iw - dw) * 0.5, ((double)ih - dh) * 0.5, dw, dh);
    BOOL drawn = nb_apple_rasterize_sf_symbol_rgba(
        icon.symbolName, icon.pointSizePt, icon.weight, cg, dstRect);
    CGContextRelease(cg);
    if (!drawn) {
      free(rgba_buf);
      return NO;
    }

    alpha_src = (uint8_t *)malloc((size_t)iw * (size_t)ih);
    if (alpha_src == NULL) {
      free(rgba_buf);
      return NO;
    }
    size_t count = (size_t)iw * (size_t)ih;
    for (size_t i = 0; i < count; i++) {
      alpha_src[i] = rgba_buf[i * 4U + 3U];
    }
    free(rgba_buf);
  } else {
    if (icon.rawAlpha == nil || icon.rawWidthPx <= 0 || icon.rawHeightPx <= 0) {
      return NO;
    }
    const uint8_t *src = (const uint8_t *)icon.rawAlpha.bytes;
    int32_t sw = icon.rawWidthPx;
    int32_t sh = icon.rawHeightPx;
    if (sw <= max_inner && sh <= max_inner) {
      iw = sw;
      ih = sh;
      alpha_src = (uint8_t *)malloc((size_t)iw * (size_t)ih);
      if (alpha_src == NULL) {
        return NO;
      }
      memcpy(alpha_src, src, (size_t)iw * (size_t)ih);
    } else {
      double fit = fmin((double)max_inner / (double)sw, (double)max_inner / (double)sh);
      iw = (int32_t)floor((double)sw * fit);
      ih = (int32_t)floor((double)sh * fit);
      if (iw < 1) iw = 1;
      if (ih < 1) ih = 1;
      alpha_src = (uint8_t *)malloc((size_t)iw * (size_t)ih);
      if (alpha_src == NULL) {
        return NO;
      }
      for (int32_t y = 0; y < ih; y++) {
        int32_t sy = (int32_t)((int64_t)y * (int64_t)sh / (int64_t)ih);
        if (sy >= sh) sy = sh - 1;
        for (int32_t x = 0; x < iw; x++) {
          int32_t sx = (int32_t)((int64_t)x * (int64_t)sw / (int64_t)iw);
          if (sx >= sw) sx = sw - 1;
          alpha_src[(size_t)y * (size_t)iw + (size_t)x] =
              src[(size_t)sy * (size_t)sw + (size_t)sx];
        }
      }
    }
  }

  // Allocate (iw + 2) x (ih + 2) in R8 mono atlas with 1px zeroed transparent gutter all around.
  int32_t gw = iw + 2;
  int32_t gh = ih + 2;
  int32_t dst_x = 0;
  int32_t dst_y = 0;
  NbAtlasPage *page = nb_alloc_or_evict_page_locked(
      domain, NO, gw, gh, pinnedPages, evictedGlyphs, transientMonoPages, &dst_x, &dst_y);
  if (page == nil) {
    free(alpha_src);
    return NO;
  }

  NSUInteger row_bytes = (((NSUInteger)gw) + (NSUInteger)3) & ~(NSUInteger)3;
  NSUInteger total_bytes = row_bytes * (NSUInteger)gh;
  NSUInteger cur_len = stagingData.length;
  if (cur_len > NSUIntegerMax - (NSUInteger)15) {
    free(alpha_src);
    return NO;
  }
  NSUInteger aligned_off = (cur_len + (NSUInteger)15) & ~(NSUInteger)15;
  if (total_bytes > NSUIntegerMax - aligned_off) {
    free(alpha_src);
    return NO;
  }
  NSUInteger needed_len = aligned_off + total_bytes;
  NbAppContext *app = domain.app;
  if (app != nil && app.device != nil && needed_len > app.device.maxBufferLength) {
    free(alpha_src);
    return NO;
  }
  if (aligned_off > cur_len) {
    uint8_t zeros[16] = {0};
    [stagingData appendBytes:zeros length:(aligned_off - cur_len)];
  }
  [stagingData increaseLengthBy:total_bytes];
  uint8_t *pixels = ((uint8_t *)stagingData.mutableBytes) + aligned_off;
  memset(pixels, 0, total_bytes);
  for (int32_t y = 0; y < ih; y++) {
    memcpy(
        pixels + (size_t)(y + 1) * row_bytes + 1U,
        alpha_src + (size_t)y * (size_t)iw,
        (size_t)iw);
  }
  free(alpha_src);

  NbPendingBlit blit;
  blit.page_index = page.pageIndex;
  blit.is_color = NO;
  blit.dst_x = dst_x;
  blit.dst_y = dst_y;
  blit.width = gw;
  blit.height = gh;
  blit.staging_offset = aligned_off;
  blit.bytes_per_row = row_bytes;
  if (!nb_append_pending_blit(pendingBlits, pendingBlitCount, pendingBlitCap, blit)) {
    return NO;
  }

  // Record exact inner rect (dst_x + 1, dst_y + 1, iw, ih) so UV maps cleanly inside the 1px gutter.
  NbCachedGlyph g;
  g.page_index = page.pageIndex;
  g.is_color = NO;
  g.tex_x = dst_x + 1;
  g.tex_y = dst_y + 1;
  g.tex_w = iw;
  g.tex_h = ih;
  g.draw_w_px = (float)iw;
  g.draw_h_px = (float)ih;
  g.bearing_x_px = 0.0f;
  g.bearing_y_px = 0.0f;
  g.alloc_token = ++domain.nextAllocToken;

  NSValue *boxed = [NSValue valueWithBytes:&g objCType:@encode(NbCachedGlyph)];
  if (page.pageIndex < domain.atlasMaxPages) {
    domain.glyphCache[key] = boxed;
    if (stagedTokens != nil) {
      stagedTokens[key] = @(g.alloc_token);
    }
  } else if (transientGlyphCache != nil) {
    transientGlyphCache[key] = boxed;
  }
  *outGlyph = g;
  return YES;
}

uint32_t nb_host_register_sf_symbol(
    int64_t domain_or_app_handle,
    const uint8_t *name_utf8,
    int32_t name_len,
    float point_size,
    int32_t weight,
    float *out_size_pt2,
    uint32_t *out_epoch) {
  if (name_utf8 == NULL || name_len <= 0 || !isfinite(point_size) || point_size <= 0.0f) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    NSString *name = [[NSString alloc] initWithBytes:name_utf8
                                              length:(NSUInteger)name_len
                                            encoding:NSUTF8StringEncoding];
    if (name == nil || name.length == 0) {
      return 0;
    }
    float clamped_pt = (point_size > 2048.0f) ? 2048.0f : point_size;
    int32_t w_idx = (weight < 0) ? 0 : ((weight > 3) ? 3 : weight);
    double meas_w = 0.0;
    double meas_h = 0.0;
    if (!nb_apple_measure_sf_symbol(name, clamped_pt, w_idx, &meas_w, &meas_h)) {
      return 0;
    }
    float w_pt = (meas_w > 0.0) ? (float)meas_w : clamped_pt;
    float h_pt = (meas_h > 0.0) ? (float)meas_h : clamped_pt;

    os_unfair_lock_lock(&domain->_lock);
    uint32_t iid = 0;
    for (uint32_t tries = 0; tries < 64; tries++) {
      uint32_t cand = domain.nextIconId++;
      if (cand == 0) {
        cand = domain.nextIconId++;
      }
      if (domain.iconTable[@(cand)] == nil) {
        iid = cand;
        break;
      }
    }
    if (iid == 0) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    NbHostIconEntry *entry = [[NbHostIconEntry alloc] init];
    uint32_t allocated_epoch = domain.iconEpoch;
    entry.iconId = iid;
    entry.iconEpoch = allocated_epoch;
    entry.isSfSymbol = YES;
    entry.symbolName = name;
    entry.pointSizePt = clamped_pt;
    entry.weight = w_idx;
    entry.widthPt = w_pt;
    entry.heightPt = h_pt;
    domain.iconTable[@(iid)] = entry;
    os_unfair_lock_unlock(&domain->_lock);

    if (out_size_pt2 != NULL) {
      out_size_pt2[0] = w_pt;
      out_size_pt2[1] = h_pt;
    }
    if (out_epoch != NULL) {
      *out_epoch = allocated_epoch;
    }
    return iid;
  }
}

uint32_t nb_host_register_r8_icon(
    int64_t domain_or_app_handle,
    int32_t width_px,
    int32_t height_px,
    const uint8_t *alpha_bytes,
    int32_t alpha_len,
    uint32_t *out_epoch) {
  if (width_px <= 0 || height_px <= 0 || alpha_bytes == NULL || alpha_len <= 0) {
    return 0;
  }
  uint64_t expected = (uint64_t)width_px * (uint64_t)height_px;
  if ((uint64_t)(uint32_t)alpha_len != expected) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    // Copy caller's borrowed alpha buffer immediately.
    NSData *alphaCopy = [NSData dataWithBytes:alpha_bytes length:(NSUInteger)alpha_len];
    if (alphaCopy == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    uint32_t iid = 0;
    for (uint32_t tries = 0; tries < 64; tries++) {
      uint32_t cand = domain.nextIconId++;
      if (cand == 0) {
        cand = domain.nextIconId++;
      }
      if (domain.iconTable[@(cand)] == nil) {
        iid = cand;
        break;
      }
    }
    if (iid == 0) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    NbHostIconEntry *entry = [[NbHostIconEntry alloc] init];
    uint32_t allocated_epoch = domain.iconEpoch;
    entry.iconId = iid;
    entry.iconEpoch = allocated_epoch;
    entry.isSfSymbol = NO;
    entry.rawWidthPx = width_px;
    entry.rawHeightPx = height_px;
    entry.widthPt = (float)width_px;
    entry.heightPt = (float)height_px;
    entry.rawAlpha = alphaCopy;
    domain.iconTable[@(iid)] = entry;
    os_unfair_lock_unlock(&domain->_lock);
    if (out_epoch != NULL) {
      *out_epoch = allocated_epoch;
    }
    return iid;
  }
}

void nb_host_release_icon(
    int64_t domain_or_app_handle, uint32_t icon_id, uint32_t expected_epoch) {
  if (icon_id == 0) {
    return;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return;
    }
    os_unfair_lock_lock(&domain->_lock);
    if (domain.iconEpoch == expected_epoch) {
      NbHostIconEntry *entry = domain.iconTable[@(icon_id)];
      if (entry != nil && entry.iconEpoch == expected_epoch) {
        [domain.iconTable removeObjectForKey:@(icon_id)];
      }
    }
    os_unfair_lock_unlock(&domain->_lock);
  }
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

enum {
  NB_FACE_WEIGHT = 0x3U,
  NB_FACE_ITALIC = 0x4U,
  NB_FACE_MONO = 0x8U,
  NB_FACE_MASK = 0xFF000FU,
  NB_STYLE_NOWRAP = 0x10U,
  NB_STYLE_ELLIPSIS = 0x20U,
  NB_STYLE_LTR = 0x80U,
  NB_STYLE_RTL = 0x100U,
  NB_RUN_COLORED = 0x10U,
  NB_RUN_BOX = 0x20U,
  NB_RUN_WORDS = 5,
};

// Face data stays private to this app. A descriptor made from bytes works without
// installing its PostScript name or looking it up again through the system.
static CTFontRef nb_app_font(NbAppContext *app, uint32_t slot, double size, int weight, bool italic) {
  NSArray *faces = app.appFonts[@(slot)];
  NSDictionary *pick = nil;
  int best = INT_MAX, picked = 0;
  for (NSDictionary *item in faces) {
    int w = MAX([item[@"lo"] intValue], MIN(weight, [item[@"hi"] intValue]));
    int cost = abs(w - weight) + (italic == [item[@"italic"] boolValue] ? 0 : 2000);
    if (cost < best || (cost == best && w < picked)) {
      pick = item;
      best = cost;
      picked = w;
    }
  }
  if (!pick) return NULL;
  NSData *data = pick[@"name"];
  CTFontRef base = data ? nb_named_font(data.bytes, (int32_t)data.length / 2, size, weight, italic)
                        : CTFontCreateWithFontDescriptor((__bridge CTFontDescriptorRef)pick[@"descriptor"], size, NULL);
  if (!base && data.length >= 2 && ((const uint16_t *)data.bytes)[0] == 31) {
    uint32_t traits = (uint32_t)MIN(3, MAX(0, (weight - 400 + 50) / 100));
    return nb_create_face_font(nil, traits | (italic ? NB_FACE_ITALIC : 0), size);
  }
  if (!base || (!pick[@"features"] && [pick[@"lo"] isEqual:pick[@"hi"]])) return base;
  NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
  NSMutableDictionary *axes = [pick[@"axes"] mutableCopy] ?: [NSMutableDictionary dictionary];
  if (![pick[@"lo"] isEqual:pick[@"hi"]] && !axes[@(0x77676874)]) axes[@(0x77676874)] = @(picked);
  if (axes.count) attrs[(__bridge NSString *)kCTFontVariationAttribute] = axes;
  if ([pick[@"features"] count]) attrs[(__bridge NSString *)kCTFontFeatureSettingsAttribute] = pick[@"features"];
  // Reopening a modified descriptor can lose a private font's backing data.
  CTFontDescriptorRef d = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)attrs);
  CTFontRef font = d ? CTFontCreateCopyWithAttributes(base, size, NULL, d) : NULL;
  CFRelease(base);
  if (d) CFRelease(d);
  return font;
}

static CTFontRef nb_resolve_face(void *ctx, const uint16_t *name, int32_t len, double size,
                                 int32_t weight, bool italic) {
  if (len > 7 && len <= 10 && name[0] == 'n') {
    NSString *key = [NSString stringWithCharacters:name length:len];
    if ([key hasPrefix:@"nb-app-"]) {
      NSInteger slot = [[key substringFromIndex:7] integerValue];
      return nb_app_font((__bridge NbAppContext *)ctx, (uint32_t)slot, size, weight, italic);
    }
  }
  return nb_named_font(name, len, size, weight, italic);
}

int32_t nb_app_outline(int64_t handle, const uint16_t *text, int32_t len,
    const uint16_t *families, int32_t names, const double *spans, int32_t count,
    int32_t rtl, double *out, int32_t capacity) {
  @autoreleasepool {
    return nb_outline_resolved((void *)(uintptr_t)handle, nb_resolve_face, text, len, families,
                               names, spans, count, rtl, out, capacity);
  }
}

CTFontRef nb_create_face_font(NbAppContext *app, uint32_t face, CGFloat size_pt) {
  if (app && !(face >> 16) && !(face & NB_FACE_MONO)) face |= app.defaultFontSlot << 16;
  if (face >> 16) {
    CTFontRef font = nb_app_font(app, face >> 16, size_pt, 400 + 100 * (face & 3U), (face & 4U) != 0);
    if (font) return font;
    face &= 7U;
  }
  if (face == 0U) {
    return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size_pt, NULL);
  }
  uint32_t weight = face & NB_FACE_WEIGHT;
  BOOL italic = (face & NB_FACE_ITALIC) != 0U;
  if ((face & NB_FACE_MONO) != 0U) {
    // Menlo has two weights. As in CSS font matching, medium falls to regular and semibold to bold.
    static const CFStringRef names[4] = {
        CFSTR("Menlo"), CFSTR("Menlo-Italic"), CFSTR("Menlo-Bold"), CFSTR("Menlo-BoldItalic")};
    CTFontRef font =
        CTFontCreateWithName(names[(weight >= 2U ? 2 : 0) + (italic ? 1 : 0)], size_pt, NULL);
    return font != NULL ? font
                        : CTFontCreateUIFontForLanguage(kCTFontUIFontUserFixedPitch, size_pt, NULL);
  }
  CTFontRef font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, size_pt, NULL);
  if (font != NULL && weight != 0U) {
    // The system's own trait values for medium, semibold and bold.
    static const double weights[4] = {0.0, 0.23, 0.3, 0.4};
    CTFontDescriptorRef base = CTFontCopyFontDescriptor(font);
    NSDictionary *attrs = @{
      (__bridge NSString *)kCTFontTraitsAttribute :
          @{(__bridge NSString *)kCTFontWeightTrait : @(weights[weight])},
    };
    CTFontDescriptorRef desc =
        CTFontDescriptorCreateCopyWithAttributes(base, (__bridge CFDictionaryRef)attrs);
    CFRelease(base);
    if (desc != NULL) {
      CFRelease(font);
      font = CTFontCreateWithFontDescriptor(desc, size_pt, NULL);
      CFRelease(desc);
    }
  }
  if (font != NULL && italic) {
    CTFontRef slanted = CTFontCreateCopyWithSymbolicTraits(
        font, 0.0, NULL, kCTFontItalicTrait, kCTFontItalicTrait);
    if (slanted != NULL) {
      CFRelease(font);
      font = slanted;
    }
  }
  return font;
}

static float nb_clamped_size_pt(float size_pt) {
  return size_pt > 2048.0f ? 2048.0f : size_pt;
}

static BOOL nb_run_range(const uint32_t *run, int32_t len, NSRange *out) {
  int64_t s = (int64_t)(int32_t)run[0];
  int64_t e = (int64_t)(int32_t)run[1];
  // Out-of-range ranges would raise NSRangeException, so clamp before applying.
  if (s < 0) {
    s = 0;
  }
  if (e > len) {
    e = len;
  }
  if (s >= e) {
    return NO;
  }
  *out = NSMakeRange((NSUInteger)s, (NSUInteger)(e - s));
  return YES;
}

static float nb_letter_spacing(const uint32_t *word) {
  float value;
  memcpy(&value, word, sizeof(value));
  return isfinite(value) ? value : 0.0f;
}

// On an inline box, with the attributes of the paragraph for a `…` right after it.
NSString *const nb_box_attribute = @"NBInlineBox";

static double nb_text_width(NSString *text, NSDictionary *attrs) {
  NSAttributedString *part = [[NSAttributedString alloc] initWithString:text attributes:attrs];
  CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)part);
  if (line == NULL) {
    return 0.0;
  }
  double w = CTLineGetTypographicBounds(line, NULL, NULL, NULL);
  CFRelease(line);
  return w;
}

static void nb_space_range(NSMutableAttributedString *text, NSRange range, float spacing) {
  if (range.length == 0 || spacing == 0.0f) {
    return;
  }
  [text addAttribute:(__bridge NSString *)kCTLigatureAttributeName value:@0 range:range];
  [text addAttribute:(__bridge NSString *)kCTKernAttributeName value:@(spacing) range:range];
}

typedef struct {
  CGFloat width, ascent, descent;
} NbTextBox;

static CGFloat nb_box_width(void *box) { return ((NbTextBox *)box)->width; }
static CGFloat nb_box_ascent(void *box) { return ((NbTextBox *)box)->ascent; }
static CGFloat nb_box_descent(void *box) { return ((NbTextBox *)box)->descent; }

// `spacing` is that of the paragraph. A delegate sets the width, not kerning: CoreText moves part of
// a kerned letter's width into the Chinese punctuation beside it. The height is that of the font.
static void nb_make_box(
    NSMutableAttributedString *text, NSRange range, float width, float spacing) {
  NSMutableAttributedString *next = [[NSMutableAttributedString alloc]
      initWithString:@"\u2026"
          attributes:[text attributesAtIndex:range.location effectiveRange:NULL]];
  nb_space_range(next, NSMakeRange(0, 1), spacing);
  NSDictionary *plain = [next attributesAtIndex:0 effectiveRange:NULL];
  CTFontRef font = (__bridge CTFontRef)plain[(__bridge NSString *)kCTFontAttributeName];
  NbTextBox *box = (NbTextBox *)malloc(sizeof(NbTextBox));
  if (box == NULL) {
    return;
  }
  *box = (NbTextBox){width, CTFontGetAscent(font), CTFontGetDescent(font)};
  CTRunDelegateCallbacks calls = {
      kCTRunDelegateVersion1, free, nb_box_ascent, nb_box_descent, nb_box_width};
  id delegate = CFBridgingRelease(CTRunDelegateCreate(&calls, box));
  if (delegate == nil) {
    free(box);
    return;
  }
  [text addAttributes:@{
    (__bridge NSString *)kCTRunDelegateAttributeName : delegate,
    nb_box_attribute : plain,
  }
                range:range];
}

static void nb_apply_run_fonts(
    NbAppContext *app,
    NSMutableAttributedString *attr_str,
    float size_pt,
    uint32_t base_face,
    const uint32_t *words,
    int32_t word_count) {
  // CoreText drops private descriptor attributes. Carry the instance on the attributed run.
  if (base_face >> 16)
    [attr_str addAttribute:@"NBInstance" value:@(base_face) range:NSMakeRange(0, attr_str.length)];
  NSMutableDictionary<NSNumber *, id> *fonts = nil;
  const int32_t spaced = word_count >= 3 && (words[0] & 64U);
  const int32_t stride = NB_RUN_WORDS + spaced;
  NSUInteger cursor = 0;
  const float base = spaced ? nb_letter_spacing(words + 2) : 0;
  for (int32_t i = 2 + spaced; i <= word_count - stride; i += stride) {
    uint32_t face = words[i + 2] & NB_FACE_MASK;
    float scale = 1.0f;
    memcpy(&scale, &words[i + 3], sizeof(float));
    if (!isfinite(scale) || scale <= 0.0f) {
      scale = 1.0f;
    }
    NSRange range;
    if (!nb_run_range(&words[i], (int32_t)attr_str.length, &range)) {
      continue;
    }
    if (spaced) {
      NSString *text = attr_str.string;
      NSUInteger start = range.location, end = NSMaxRange(range);
      if (start > 0) {
        start = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:start - 1]);
      }
      end = NSMaxRange([text rangeOfComposedCharacterSequenceAtIndex:end - 1]);
      if (start >= end || start < cursor) {
        continue;
      }
      nb_space_range(attr_str, NSMakeRange(cursor, start - cursor), base);
      range = NSMakeRange(start, end - start);
      float spacing = nb_letter_spacing(words + i + 5);
      cursor = end;
      if (words[i + 2] & NB_RUN_BOX) {
        nb_make_box(attr_str, range, spacing, base);
        continue;
      }
      nb_space_range(attr_str, range, spacing);
    }
    if (face == base_face && scale == 1.0f) {
      continue;
    }
    float run_size = nb_clamped_size_pt(size_pt * scale);
    NSNumber *key = @(((uint64_t)face << 32) | nb_float_bits_canonical(run_size));
    id font = fonts[key];
    if (font == nil) {
      font = (__bridge_transfer id)nb_create_face_font(app, face, (CGFloat)run_size);
      if (font == nil) {
        continue;
      }
      if (fonts == nil) {
        fonts = [NSMutableDictionary dictionary];
      }
      fonts[key] = font;
    }
    [attr_str addAttribute:(__bridge NSString *)kCTFontAttributeName value:font range:range];
    if (face >> 16) [attr_str addAttribute:@"NBInstance" value:@(face) range:range];
    else if (base_face >> 16) [attr_str removeAttribute:@"NBInstance" range:range];
  }
  nb_space_range(attr_str, NSMakeRange(cursor, attr_str.length - cursor), base);
}

// Ranges a later binary search can trust: ascending and disjoint, whatever `words` holds.
static NbHostColorRange *nb_copy_run_colors(
    const uint32_t *words, int32_t word_count, int32_t len, int32_t *out_count) {
  *out_count = 0;
  const int32_t spaced = word_count >= 3 && (words[0] & 64U);
  const int32_t stride = NB_RUN_WORDS + spaced;
  int32_t cap = word_count > 2 ? (word_count - 2 - spaced) / stride : 0;
  if (cap <= 0) {
    return NULL;
  }
  NbHostColorRange *colors = (NbHostColorRange *)malloc((size_t)cap * sizeof(NbHostColorRange));
  if (colors == NULL) {
    return NULL;
  }
  int32_t count = 0;
  int32_t prev = 0;
  for (int32_t i = 2 + spaced; i <= word_count - stride; i += stride) {
    NSRange range;
    if ((words[i + 2] & NB_RUN_COLORED) == 0U || !nb_run_range(&words[i], len, &range) ||
        (int32_t)range.location < prev) {
      continue;
    }
    prev = (int32_t)NSMaxRange(range);
    colors[count++] = (NbHostColorRange){(int32_t)range.location, prev, words[i + 4]};
  }
  *out_count = count;
  return colors;
}

// The breaks CoreText takes besides `\n`, which the caller splits at.
static BOOL nb_is_line_break(unichar c) {
  return (c >= 0x0BU && c <= 0x0DU) || c == 0x85U || c == 0x2028U || c == 0x2029U;
}

// Is the first letter of `[start, end)` a right-to-left one? It gives the text its base direction.
static BOOL nb_reads_right_to_left(NSString *str, CFIndex start, CFIndex end) {
  NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
  for (CFIndex i = start; i < end; i++) {
    UTF32Char c = [str characterAtIndex:(NSUInteger)i];
    if (CFStringIsSurrogateHighCharacter((UniChar)c) && i + 1 < end) {
      c = CFStringGetLongCharacterForSurrogatePair(
          (UniChar)c, [str characterAtIndex:(NSUInteger)++i]);
    }
    if ([letters longCharacterIsMember:c]) {
      return (c >= 0x590U && c <= 0x8FFU) || (c >= 0xFB1DU && c <= 0xFEFCU) ||
             (c >= 0x10800U && c <= 0x10FFFU) || (c >= 0x1E800U && c <= 0x1EFFFU);
    }
  }
  return NO;
}

// The part of `[start, end)` that `StyledText` keeps of a cut line: the longest start that fits
// with a `…` in its own font, or without one when the `…` never fits. After an inline box the `…`
// has the font and spacing of the paragraph. The string keeps everything
// before the cut, so the line answers queries with paragraph offsets. An empty line that has no
// room gives a NULL line, and so does running out of memory with `*out_cut` at `NB_LINE_WHOLE`.
static CTLineRef nb_create_cut_line(
    NSAttributedString *attr_str,
    CTTypesetterRef ts,
    uint32_t style,
    CFIndex para_start,
    CFIndex start,
    CFIndex end,
    BOOL bounded,
    double max_w,
    CFIndex *out_end,
    int32_t *out_cut) {
  NSString *str = attr_str.string;
  NSCharacterSet *blanks = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n\u3000"];
  CFIndex most = end;
  if (bounded && start < end) {
    most = start + CTTypesetterSuggestClusterBreak(ts, start, max_w > 0.0 ? max_w : 1.0e-3);
    NSRange first = [str rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)start];
    most = MIN(end, MAX(most, (CFIndex)NSMaxRange(first)));
  }
  // Without a letter before the cut, a mark keeps the direction the whole line has.
  BOOL rtl = (style & NB_STYLE_RTL) ||
             (!(style & NB_STYLE_LTR) && nb_reads_right_to_left(str, para_start, end));
  NSDictionary *dots_attrs = nil;
  double dots_w = 0.0;
  *out_cut = NB_LINE_WHOLE;
  for (CFIndex stop = most;;) {
    CFIndex cut = stop;
    while (cut > start && [blanks characterIsMember:[str characterAtIndex:(NSUInteger)(cut - 1)]]) {
      cut--;
    }
    NSDictionary *attrs = [attr_str attributesAtIndex:(NSUInteger)(cut > start ? cut - 1 : start)
                                       effectiveRange:NULL];
    attrs = attrs[nb_box_attribute] ?: attrs;
    if (dots_attrs == nil || ![attrs isEqualToDictionary:dots_attrs]) {
      dots_attrs = attrs;
      dots_w = nb_text_width(@"\u2026", attrs);
    }
    double room = max_w - dots_w;
    // Laying the line out is the exact answer, and this skips the ends that are far from it.
    if (!bounded || (room >= 0.0 &&
                     (cut == start ||
                      (room > 0.0 && start + CTTypesetterSuggestClusterBreak(ts, start, room) >= cut)))) {
      NSMutableAttributedString *shown =
          [[attr_str attributedSubstringFromRange:NSMakeRange(0, (NSUInteger)cut)] mutableCopy];
      [shown appendAttributedString:
                 [[NSAttributedString alloc] initWithString:rtl ? @"\u2026\u200F" : @"\u2026"
                                                 attributes:attrs]];
      CTTypesetterRef shown_ts =
          CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)shown);
      CTLineRef line = NULL;
      if (shown_ts != NULL) {
        line = CTTypesetterCreateLine(
            shown_ts, CFRangeMake(start, (CFIndex)shown.length - start));
        CFRelease(shown_ts);
      }
      if (line == NULL) {
        return NULL;
      }
      if (!bounded || CTLineGetTypographicBounds(line, NULL, NULL, NULL) <= max_w) {
        *out_end = cut;
        *out_cut = NB_LINE_DOTTED;
        return line;
      }
      CFRelease(line);
    }
    if (stop <= start) {
      break;
    }
    stop = (CFIndex)[str rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)(stop - 1)].location;
    if (stop <= start) {
      break;
    }
  }
  *out_end = most;
  *out_cut = NB_LINE_HIDDEN;
  return most > start ? CTTypesetterCreateLine(ts, CFRangeMake(start, most - start)) : NULL;
}

// Adds a paragraph that takes over `lines` and `colors`. Returns 0 and frees both when no id is
// left. The caller holds the domain lock.
static uint32_t nb_adopt_paragraph_locked(
    NbResourceDomain *domain,
    NbHostShapedLine *lines,
    int32_t count,
    NbHostColorRange *colors,
    int32_t color_count,
    float width_pt,
    float height_pt,
    uint32_t *out_meta,
    float *out_size) {
  uint32_t sid = 0;
  for (uint32_t tries = 0; tries < 64; tries++) {
    uint32_t cand = domain.nextShapeId++;
    if (cand == 0) {
      cand = domain.nextShapeId++;
    }
    if (domain.shapeTable[@(cand)] == nil) {
      sid = cand;
      break;
    }
  }
  if (sid == 0) {
    nb_free_shaped_lines(lines, count);
    free(colors);
    return 0;
  }
  uint32_t epoch = domain.fontEpoch;
  NbHostShapedParagraph *para = [[NbHostShapedParagraph alloc] init];
  para.shapeId = sid;
  para.fontEpoch = epoch;
  para.widthPt = width_pt;
  para.heightPt = height_pt;
  para.lineCount = count;
  para.lines = lines;
  para.colors = colors;
  para.colorCount = color_count;
  domain.shapeTable[@(sid)] = para;
  out_meta[0] = sid;
  out_meta[1] = epoch;
  out_meta[2] = (uint32_t)count;
  out_meta[3] = 0U;
  out_size[0] = width_pt;
  out_size[1] = height_pt;
  return sid;
}

// The lines of `reuse` under new colors. Returns 0 when that shape is gone, and the caller shapes.
static uint32_t nb_recolor_shape(
    NbResourceDomain *domain,
    uint32_t reuse,
    int32_t len,
    const uint32_t *words,
    int32_t word_count,
    uint32_t *out_meta,
    float *out_size) {
  int32_t color_count = 0;
  NbHostColorRange *colors = nb_copy_run_colors(words, word_count, len, &color_count);
  os_unfair_lock_lock(&domain->_lock);
  NbHostShapedParagraph *old = domain.shapeTable[@(reuse)];
  uint32_t sid = 0;
  NbHostShapedLine *lines = NULL;
  if (old != nil && old.fontEpoch == domain.fontEpoch && old.lineCount > 0) {
    lines = (NbHostShapedLine *)malloc((size_t)old.lineCount * sizeof(NbHostShapedLine));
  }
  if (lines != NULL) {
    memcpy(lines, old.lines, (size_t)old.lineCount * sizeof(NbHostShapedLine));
    for (int32_t i = 0; i < old.lineCount; i++) {
      if (lines[i].ct_line != NULL) {
        CFRetain(lines[i].ct_line);
      }
    }
    sid = nb_adopt_paragraph_locked(
        domain, lines, old.lineCount, colors, color_count, old.widthPt, old.heightPt, out_meta,
        out_size);
    domain.shapeTable[@(sid)].spacedText = old.spacedText;
  } else {
    free(colors);
  }
  os_unfair_lock_unlock(&domain->_lock);
  return sid;
}

// The x where the first run of `line` starts: 0, or the width of the blanks at the end before it.
static double nb_line_run_left(CTLineRef line) {
  CFArrayRef runs = CTLineGetGlyphRuns(line);
  if (CFArrayGetCount(runs) == 0) {
    return 0.0;
  }
  CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, 0);
  CFRange range = CTRunGetStringRange(run);
  CFRange text = CTLineGetStringRange(line);
  BOOL ends = range.location + range.length == text.location + text.length;
  BOOL rtl = (CTRunGetStatus(run) & kCTRunStatusRightToLeft) != 0;
  return ends && rtl ? -CTLineGetTrailingWhitespaceWidth(line) : 0.0;
}

static double nb_glyphs_width(CTLineRef line, CFIndex start, CFIndex end) {
  double width = 0.0;
  CFArrayRef runs = CTLineGetGlyphRuns(line);
  for (CFIndex r = 0; r < CFArrayGetCount(runs); r++) {
    CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
    CFRange range = CTRunGetStringRange(run);
    CFIndex count = range.location + range.length > start ? CTRunGetGlyphCount(run) : 0;
    for (CFIndex g = 0; g < count; g++) {
      CFIndex at = 0;
      CTRunGetStringIndices(run, CFRangeMake(g, 1), &at);
      if (at >= start && at < end) {
        width += CTRunGetTypographicBounds(run, CFRangeMake(g, 1), NULL, NULL, NULL);
      }
    }
  }
  return width;
}

// `words` is NULL for a paragraph in the plain interface font.
static uint32_t nb_shape_paragraph_impl(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    const uint32_t *words,
    int32_t word_count,
    uint32_t reuse,
    uint32_t *out_meta,
    float *out_size) {
  if (out_meta == NULL || out_size == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    uint64_t shape_cpu_t0_ns = nb_host_thread_cpu_ns();
    uint64_t shape_wall_t0_ns = nb_host_now_ns();
    float size_pt = (isfinite(font_size_pt) && font_size_pt > 0.0f) ? font_size_pt : 14.0f;
    size_pt = nb_clamped_size_pt(size_pt);
    int32_t len = (utf16 != NULL && utf16_len > 0) ? utf16_len : 0;
    if (words == NULL || word_count < 2) {
      words = NULL;
      word_count = 0;
    } else if (reuse != 0U) {
      uint32_t shared = nb_recolor_shape(domain, reuse, len, words, word_count, out_meta, out_size);
      if (shared != 0U) {
        return shared;
      }
    }
    uint32_t style = words != NULL ? words[0] : 0U;
    uint32_t face = style & NB_FACE_MASK;
    BOOL ellipsis = (style & NB_STYLE_ELLIPSIS) != 0U;
    int64_t max_lines = (words != NULL && words[1] != 0U) ? (int64_t)words[1] : INT64_MAX;
    BOOL bounded = isfinite(max_w_pt) && max_w_pt >= 0.0f;
    BOOL constrained = bounded && (style & NB_STYLE_NOWRAP) == 0U;
    double suggest_w = constrained ? ((max_w_pt > 0.0f) ? (double)max_w_pt : 1.0e-3) : 1.0e7;

    CTFontRef base_font = nb_create_face_font(domain.app, face, (CGFloat)size_pt);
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

    NSString *spacedText = nil;
    if (len == 0) {
      NbHostShapedLine empty_ln = {
          0, 0, 0.0f, default_asc, default_desc, default_lead, default_asc,
          0.0f, 0.0f, 0.0f, 0.0f, NULL, NB_LINE_WHOLE, 0.0f, 0.0f, 0};
      ok = nb_append_shaped_line(&lines, &count, &cap, &empty_ln);
      total_h = default_asc + default_desc + default_lead;
    } else {
      NSString *str = [[NSString alloc] initWithCharacters:utf16 length:(NSUInteger)len];
      NSDictionary *attrs = @{
        (__bridge NSString *)kCTFontAttributeName : (__bridge id)base_font,
      };
      NSMutableAttributedString *attr_str =
          [[NSMutableAttributedString alloc] initWithString:str attributes:attrs];
      if (word_count >= 3 && (style & 64U)) {
        spacedText = str;
      }
      nb_apply_run_fonts(domain.app, attr_str, size_pt, face, words, word_count);
      if (style & (NB_STYLE_LTR | NB_STYLE_RTL)) {
        CTWritingDirection direction = (style & NB_STYLE_RTL) ? kCTWritingDirectionRightToLeft
                                                             : kCTWritingDirectionLeftToRight;
        CTParagraphStyleSetting setting = {
            kCTParagraphStyleSpecifierBaseWritingDirection, sizeof(direction), &direction};
        CTParagraphStyleRef paragraph = CTParagraphStyleCreate(&setting, 1);
        [attr_str addAttribute:(__bridge NSString *)kCTParagraphStyleAttributeName
                         value:(__bridge id)paragraph range:NSMakeRange(0, attr_str.length)];
        CFRelease(paragraph);
      }
      CTTypesetterRef ts = CTTypesetterCreateWithAttributedString((__bridge CFAttributedStringRef)attr_str);
      if (ts == NULL) {
        nb_free_shaped_lines(lines, count);
        CFRelease(base_font);
        return 0;
      }

      CFIndex start = 0;
      while (ok && start < (CFIndex)len && count < max_lines) {
        CFIndex hard_end = start;
        while (hard_end < (CFIndex)len && utf16[hard_end] != 0x000A) {
          hard_end++;
        }
        // Text after this hard line that no line would show, were it the last one allowed.
        BOOL more = hard_end + 1 < (CFIndex)len;
        if (hard_end == start && !(ellipsis && more && count + 1 == max_lines)) {
          NbHostShapedLine blank_ln = {
              (int32_t)start, 0, 0.0f, default_asc, default_desc, default_lead,
              total_h + default_asc, 0.0f, 0.0f, 0.0f, 0.0f, NULL,
              more && count + 1 == max_lines ? NB_LINE_HIDDEN : NB_LINE_WHOLE, 0.0f, 0.0f, 0};
          if (!nb_append_shaped_line(&lines, &count, &cap, &blank_ln)) {
            ok = NO;
            break;
          }
          total_h += default_asc + default_desc + default_lead;
          start = hard_end + 1;
          continue;
        }

        CFIndex seg_pos = start;
        // `do`, because an empty last line still shows the `…` of the text it hides.
        do {
          BOOL last = count + 1 == max_lines;
          CFIndex take = hard_end - seg_pos;
          CFIndex suggested = CTTypesetterSuggestLineBreak(ts, seg_pos, suggest_w);
          if (suggested <= 0) {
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
          // CoreText starts a line with a tab after a space, which would hang there.
          for (CFIndex at = seg_pos + take;
               at < hard_end && nb_blank_hangs(utf16[at]) && !nb_is_line_break(utf16[at]) &&
               !nb_is_line_break(utf16[at - 1]) &&
               [str rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)at].length == 1U;
               at++) {
            take++;
          }
          CTLineRef ct_line = NULL;
          BOOL hides = last && (take < hard_end - seg_pos || more);
          BOOL shorten = ellipsis && hides;
          int32_t cut = hides ? NB_LINE_HIDDEN : NB_LINE_WHOLE;
          if (!shorten) {
            ct_line = CTTypesetterCreateLine(ts, CFRangeMake(seg_pos, take));
            shorten = ellipsis && bounded && !constrained && ct_line != NULL &&
                      CTLineGetTypographicBounds(ct_line, NULL, NULL, NULL) -
                              CTLineGetTrailingWhitespaceWidth(ct_line) > (double)max_w_pt;
          }
          CFIndex next_pos = seg_pos + take;
          if (shorten) {
            if (ct_line != NULL) {
              CFRelease(ct_line);
            }
            // Text behind a break of its own is not part of this line.
            CFIndex line_end =
                take > 0 && nb_is_line_break(utf16[next_pos - 1]) ? next_pos - 1 : hard_end;
            CFIndex cut_at = seg_pos;
            ct_line = nb_create_cut_line(
                attr_str, ts, style, start, seg_pos, line_end, bounded, (double)max_w_pt, &cut_at, &cut);
            if (cut == NB_LINE_WHOLE) {
              ok = NO;
              break;
            }
            take = cut_at - seg_pos;
          }
          CGFloat asc = 0.0, desc = 0.0, lead = 0.0;
          double w = (ct_line != NULL)
                         ? CTLineGetTypographicBounds(ct_line, &asc, &desc, &lead)
                         : 0.0;
          CFIndex end = seg_pos + take;
          CFIndex solid = end;
          while (cut != NB_LINE_DOTTED && solid > seg_pos && nb_blank_hangs(utf16[solid - 1])) {
            solid--;
          }
          CFIndex tail = end;
          while (tail > solid && utf16[tail - 1] == 0x200BU) {
            tail--;
          }
          double run_left = ct_line != NULL ? nb_line_run_left(ct_line) : 0.0;
          double hang = constrained && ct_line != NULL && solid < end
                            ? nb_glyphs_width(ct_line, solid, end)
                            : 0.0;
          double left = run_left < 0.0 ? run_left + hang : 0.0;
          double visible_w = w - hang;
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
              ink_l = (float)(gpb.origin.x - left);
              ink_r = (float)(gpb.origin.x + gpb.size.width - left);
              ink_t = (float)(-(gpb.origin.y + gpb.size.height));
              ink_b = (float)(-gpb.origin.y);
            }
          }

          NbHostShapedLine ln = {
              (int32_t)seg_pos, (int32_t)take, line_w, line_asc, line_desc, line_lead,
              total_h + line_asc, ink_l, ink_t, ink_r, ink_b, ct_line, cut,
              (float)left, (float)run_left, (int32_t)tail};
          if (!nb_append_shaped_line(&lines, &count, &cap, &ln)) {
            ok = NO;
            break;
          }
          if (line_w > max_line_w) {
            max_line_w = line_w;
          }
          total_h += line_asc + line_desc + line_lead;
          if (last) {
            break;
          }
          seg_pos = next_pos;
        } while (seg_pos < hard_end);
        start = (hard_end < (CFIndex)len) ? (hard_end + 1) : hard_end;
      }

      CFRelease(ts);
    }
    CFRelease(base_font);

    if (!ok) {
      nb_free_shaped_lines(lines, count);
      return 0;
    }

    int32_t color_count = 0;
    NbHostColorRange *colors = nb_copy_run_colors(words, word_count, len, &color_count);
    os_unfair_lock_lock(&domain->_lock);
    uint32_t sid = nb_adopt_paragraph_locked(
        domain, lines, count, colors, color_count, max_line_w, total_h, out_meta, out_size);
    if (sid == 0) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    domain.shapeTable[@(sid)].spacedText = spacedText;
    uint64_t shape_cpu_t1_ns = nb_host_thread_cpu_ns();
    uint64_t shape_wall_t1_ns = nb_host_now_ns();
    domain.shapeCalls += 1ULL;
    if (shape_cpu_t1_ns >= shape_cpu_t0_ns) {
      domain.shapeTotalNs += (shape_cpu_t1_ns - shape_cpu_t0_ns);
    }
    if (shape_wall_t1_ns >= shape_wall_t0_ns) {
      domain.shapeWallNs += (shape_wall_t1_ns - shape_wall_t0_ns);
    }
    os_unfair_lock_unlock(&domain->_lock);
    return sid;
  }
}

uint32_t nb_host_shape_paragraph(
    int64_t app_handle,
    const uint16_t *utf16,
    int32_t utf16_len,
    float font_size_pt,
    float max_w_pt,
    uint32_t *out_meta,
    float *out_size) {
  return nb_shape_paragraph_impl(
      app_handle, utf16, utf16_len, font_size_pt, max_w_pt, NULL, 0, 0, out_meta, out_size);
}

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
    float *out_size) {
  return nb_shape_paragraph_impl(
      app_handle, utf16, utf16_len, font_size_pt, max_w_pt, words, word_count, reuse_shape,
      out_meta, out_size);
}

// Single-glyph advance queries can count a combining mark twice. Use the
// painter’s positions, grouping glyphs by composed sequence in visual order.
static void nb_run_edges(NSString *text, CTRunRef run, double left,
                         void (^visit)(CFIndex, double)) {
  const BOOL rtl = (CTRunGetStatus(run) & kCTRunStatusRightToLeft) != 0;
  CFRange range = CTRunGetStringRange(run);
  CFIndex end = range.location + range.length;
  double right = left + CTRunGetTypographicBounds(run, CFRangeMake(0, 0), NULL, NULL, NULL);
  visit(rtl ? end : range.location, left);
  CFIndex previous = -1;
  for (CFIndex i = 0; i < CTRunGetGlyphCount(run); ++i) {
    CFIndex index;
    CTRunGetStringIndices(run, CFRangeMake(i, 1), &index);
    if (index < 0 || index >= (CFIndex)text.length) {
      continue;
    }
    NSRange cluster = [text rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)index];
    CFIndex at = (CFIndex)(rtl ? NSMaxRange(cluster) : cluster.location);
    if (at > range.location && at < end && at != previous) {
      CGPoint position;
      CTRunGetPositions(run, CFRangeMake(i, 1), &position);
      visit(at, position.x);
    }
    previous = at;
  }
  visit(rtl ? range.location : end, right);
}

static double nb_run_edge(NSString *text, CTLineRef line, CTRunRef run, double left, CFIndex at) {
  CFRange range = CTRunGetStringRange(run);
  if (text == nil || (at > range.location && at < range.location + range.length &&
                      !CFDictionaryContainsKey(CTRunGetAttributes(run), kCTKernAttributeName))) {
    return CTLineGetOffsetForStringIndex(line, at, NULL);
  }
  __block double x = left;
  __block CFIndex best = -1;
  nb_run_edges(text, run, left, ^(CFIndex index, double edge) {
    if (index <= at && index > best) {
      x = edge;
      best = index;
    }
  });
  return x;
}

static double nb_spaced_caret(NSString *source, CTLineRef line, double x, CFIndex at) {
  CFArrayRef runs = CTLineGetGlyphRuns(line);
  CFRange text = CTLineGetStringRange(line);
  CFIndex end = text.location + text.length;
  for (CFIndex i = 0; i < CFArrayGetCount(runs); ++i) {
    CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, i);
    CFRange range = CTRunGetStringRange(run);
    if (at >= range.location && (at < range.location + range.length ||
                                 (at == end && at == range.location + range.length))) {
      return nb_run_edge(source, line, run, x, at);
    }
    x += CTRunGetTypographicBounds(run, CFRangeMake(0, 0), NULL, NULL, NULL);
  }
  return CTLineGetOffsetForStringIndex(line, at, NULL);
}

int32_t nb_host_shape_line_spans(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    int32_t start,
    int32_t end,
    float *out_spans,
    int32_t capacity) {
  if (shape_id == 0 || out_spans == NULL || capacity < 0) {
    return -1;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return -1;
    }
    os_unfair_lock_lock(&domain->_lock);
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&domain->_lock);
      return -1;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    CFIndex lo = MAX(start, ln->utf16_start);
    CFIndex hi = MIN(end, ln->utf16_start + ln->utf16_len);
    lo = lo >= ln->tail ? hi : lo;
    hi = hi >= ln->tail ? ln->utf16_start + ln->utf16_len : hi;
    const double line_left = ln->left_pt;
    double pen = ln->run_left_pt;
    CTLineRef ct_line = ln->ct_line != NULL ? (CTLineRef)CFRetain(ln->ct_line) : NULL;
    os_unfair_lock_unlock(&domain->_lock);
    if (ct_line == NULL) {
      return 0;
    }

    int32_t count = 0;
    double open_left = 0.0;
    double open_right = 0.0;
    BOOL open = NO;
    CFArrayRef runs = CTLineGetGlyphRuns(ct_line);
    CFIndex run_count = runs != NULL ? CFArrayGetCount(runs) : 0;
    for (CFIndex r = 0; r <= run_count; r++) {
      double left = 0.0;
      double right = 0.0;
      if (r < run_count) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
        CFRange range = CTRunGetStringRange(run);
        // At a direction change an offset has two positions, and the first glyph of a run can be a
        // mark drawn right of its edge, so the edges are the summed widths of the runs before it.
        double run_left = pen;
        pen += CTRunGetTypographicBounds(run, CFRangeMake(0, 0), NULL, NULL, NULL);
        double run_right = pen;
        CFIndex a = MAX(lo, range.location);
        CFIndex b = MIN(hi, range.location + range.length);
        if (a >= b || CTRunGetGlyphCount(run) <= 0) {
          continue;
        }
        BOOL rtl = (CTRunGetStatus(run) & kCTRunStatusRightToLeft) != 0;
        double at_a = rtl ? run_right : run_left;
        double at_b = rtl ? run_left : run_right;
        if (a > range.location) {
          at_a = nb_run_edge(para.spacedText, ct_line, run, run_left, a);
        }
        if (b < range.location + range.length) {
          at_b = nb_run_edge(para.spacedText, ct_line, run, run_left, b);
        }
        left = MIN(at_a, at_b);
        right = MAX(at_a, at_b);
        if (!(right > left)) {
          continue;
        }
        if (open && fabs(left - open_right) < 0.01) {
          open_right = right;
          continue;
        }
      }
      if (open) {
        if (count < capacity) {
          out_spans[count * 2] = (float)(open_left - line_left);
          out_spans[count * 2 + 1] = (float)(open_right - line_left);
        }
        count++;
      }
      open = YES;
      open_left = left;
      open_right = right;
    }
    CFRelease(ct_line);
    return count;
  }
}

int32_t nb_host_shape_read_lines(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t *out_ints,
    float *out_floats,
    int32_t capacity) {
  if (shape_id == 0 || out_ints == NULL || out_floats == NULL || capacity < 0) {
    return -1;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return -1;
    }
    os_unfair_lock_lock(&domain->_lock);
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch) {
      os_unfair_lock_unlock(&domain->_lock);
      return -1;
    }
    int32_t n = (para.lineCount < capacity) ? para.lineCount : capacity;
    for (int32_t i = 0; i < n; i++) {
      const NbHostShapedLine *ln = &para.lines[i];
      out_ints[i * 3 + 0] = ln->utf16_start;
      out_ints[i * 3 + 1] = ln->utf16_len;
      out_ints[i * 3 + 2] = ln->cut;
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
    os_unfair_lock_unlock(&domain->_lock);
    return n;
  }
}

void nb_host_release_shape_epoch(
    int64_t domain_or_app_handle,
    uint32_t shape_id,
    uint32_t expected_font_epoch) {
  if (shape_id == 0U) {
    return;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return;
    }
    os_unfair_lock_lock(&domain->_lock);
    if (expected_font_epoch == 0U || domain.fontEpoch == expected_font_epoch) {
      NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
      if (para != nil &&
          (expected_font_epoch == 0U || para.fontEpoch == expected_font_epoch)) {
        [domain.shapeTable removeObjectForKey:@(shape_id)];
      }
    }
    os_unfair_lock_unlock(&domain->_lock);
  }
}

void nb_host_release_shape(int64_t app_handle, uint32_t shape_id) {
  nb_host_release_shape_epoch(app_handle, shape_id, 0U);
}

int32_t nb_host_shape_caret_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    int32_t abs_utf16,
    float *out_x_pt) {
  if (shape_id == 0 || out_x_pt == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    CTLineRef ct_line = NULL;
    os_unfair_lock_lock(&domain->_lock);
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    int32_t lo = ln->utf16_start;
    int32_t hi = ln->utf16_start + ln->utf16_len;
    if (abs_utf16 < lo || abs_utf16 > hi) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    if (ln->ct_line == NULL) {
      os_unfair_lock_unlock(&domain->_lock);
      *out_x_pt = 0.0f;
      return 1;
    }
    ct_line = (CTLineRef)CFRetain(ln->ct_line);
    const CFIndex at = abs_utf16 >= ln->tail ? hi : abs_utf16;
    const double left = ln->left_pt;
    const double run_left = ln->run_left_pt;
    os_unfair_lock_unlock(&domain->_lock);

    CGFloat off = para.spacedText ? nb_spaced_caret(para.spacedText, ct_line, run_left, at)
                              : CTLineGetOffsetForStringIndex(ct_line, at, NULL);
    off -= left;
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
  if (shape_id == 0 || out_utf16 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    CTLineRef ct_line = NULL;
    int32_t lo = 0;
    int32_t hi = 0;
    os_unfair_lock_lock(&domain->_lock);
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    lo = ln->utf16_start;
    hi = ln->utf16_start + ln->utf16_len;
    if (ln->ct_line == NULL) {
      os_unfair_lock_unlock(&domain->_lock);
      *out_utf16 = lo;
      return 1;
    }
    ct_line = (CTLineRef)CFRetain(ln->ct_line);
    x_pt += ln->left_pt;
    double pen = ln->run_left_pt;
    os_unfair_lock_unlock(&domain->_lock);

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
    NSString *text = para.spacedText;
    if (text && idx >= lo && idx <= hi) {
      CFArrayRef runs = CTLineGetGlyphRuns(ct_line);
      for (CFIndex r = 0; r < CFArrayGetCount(runs); ++r) {
        CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
        double right = pen + CTRunGetTypographicBounds(run, CFRangeMake(0, 0), NULL, NULL, NULL);
        if (x_pt >= pen && x_pt <= right &&
            CFDictionaryContainsKey(CTRunGetAttributes(run), kCTKernAttributeName)) {
          __block double distance = INFINITY;
          __block CFIndex nearest = idx;
          nb_run_edges(text, run, pen, ^(CFIndex at, double edge) {
            if (at >= lo && at <= hi && fabs(edge - x_pt) < distance) {
              nearest = at;
              distance = fabs(edge - x_pt);
            }
          });
          idx = nearest;
          break;
        }
        pen = right;
      }
      if (idx < hi) {
        idx = (CFIndex)[text rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)idx].location;
      }
    }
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

int32_t nb_host_shape_glyph_utf16_for_x(
    int64_t app_handle,
    uint32_t shape_id,
    int32_t line_idx,
    float x_pt,
    int32_t *out_utf16) {
  if (shape_id == 0 || out_utf16 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    CTLineRef ct_line = NULL;
    int32_t lo = 0;
    int32_t hi = 0;
    os_unfair_lock_lock(&domain->_lock);
    NbHostShapedParagraph *para = domain.shapeTable[@(shape_id)];
    if (para == nil || para.fontEpoch != domain.fontEpoch ||
        line_idx < 0 || line_idx >= para.lineCount) {
      os_unfair_lock_unlock(&domain->_lock);
      return 0;
    }
    const NbHostShapedLine *ln = &para.lines[line_idx];
    lo = ln->utf16_start;
    hi = ln->utf16_start + ln->utf16_len;
    if (ln->ct_line == NULL || lo >= hi) {
      os_unfair_lock_unlock(&domain->_lock);
      *out_utf16 = lo;
      return 1;
    }
    ct_line = (CTLineRef)CFRetain(ln->ct_line);
    x_pt += ln->left_pt;
    os_unfair_lock_unlock(&domain->_lock);

    if (isnan(x_pt)) {
      CFRelease(ct_line);
      *out_utf16 = lo;
      return 1;
    }
    double x = isinf(x_pt) ? (x_pt < 0.0f ? -1.0e30 : 1.0e30) : (double)x_pt;

    CFArrayRef runs = CTLineGetGlyphRuns(ct_line);
    CFIndex run_count = runs != NULL ? CFArrayGetCount(runs) : 0;
    int have_best = 0;
    double best_dist = 0.0;
    int32_t best_idx = lo;
    int have_any = 0;
    int32_t any_idx = lo;
    int found_exact = 0;

    for (CFIndex r = 0; r < run_count && !found_exact; r++) {
      CTRunRef run = (CTRunRef)CFArrayGetValueAtIndex(runs, r);
      CFIndex gc = CTRunGetGlyphCount(run);
      if (gc <= 0) {
        continue;
      }
      CGPoint pos_stack[64];
      CGSize adv_stack[64];
      CFIndex idx_stack[64];
      CGPoint *pos_heap = NULL;
      CGSize *adv_heap = NULL;
      CFIndex *idx_heap = NULL;

      const CGPoint *positions = CTRunGetPositionsPtr(run);
      if (positions == NULL) {
        if (gc <= 64) {
          CTRunGetPositions(run, CFRangeMake(0, gc), pos_stack);
          positions = pos_stack;
        } else {
          pos_heap = (CGPoint *)malloc((size_t)gc * sizeof(CGPoint));
          if (pos_heap != NULL) {
            CTRunGetPositions(run, CFRangeMake(0, gc), pos_heap);
            positions = pos_heap;
          }
        }
      }
      const CGSize *advances = CTRunGetAdvancesPtr(run);
      if (advances == NULL) {
        if (gc <= 64) {
          CTRunGetAdvances(run, CFRangeMake(0, gc), adv_stack);
          advances = adv_stack;
        } else {
          adv_heap = (CGSize *)malloc((size_t)gc * sizeof(CGSize));
          if (adv_heap != NULL) {
            CTRunGetAdvances(run, CFRangeMake(0, gc), adv_heap);
            advances = adv_heap;
          }
        }
      }
      const CFIndex *indices = CTRunGetStringIndicesPtr(run);
      if (indices == NULL) {
        if (gc <= 64) {
          CTRunGetStringIndices(run, CFRangeMake(0, gc), idx_stack);
          indices = idx_stack;
        } else {
          idx_heap = (CFIndex *)malloc((size_t)gc * sizeof(CFIndex));
          if (idx_heap != NULL) {
            CTRunGetStringIndices(run, CFRangeMake(0, gc), idx_heap);
            indices = idx_heap;
          }
        }
      }

      if (positions != NULL && advances != NULL && indices != NULL) {
        for (CFIndex g = 0; g < gc; g++) {
          CFIndex si = indices[g];
          if (si < (CFIndex)lo || si >= (CFIndex)hi) {
            continue;
          }
          if (!have_any) {
            have_any = 1;
            any_idx = (int32_t)si;
          }
          double w = (double)advances[g].width;
          double gx0 = (double)positions[g].x;
          if (!isfinite(w) || !isfinite(gx0) || w <= 0.0) {
            continue;
          }
          double gx1 = gx0 + w;
          if (x >= gx0 && x < gx1) {
            best_idx = (int32_t)si;
            have_best = 1;
            found_exact = 1;
            break;
          }
          double dist = (x < gx0) ? (gx0 - x) : (x - gx1);
          if (!have_best || dist < best_dist) {
            have_best = 1;
            best_dist = dist;
            best_idx = (int32_t)si;
          }
        }
      }

      free(pos_heap);
      free(adv_heap);
      free(idx_heap);
    }

    CFRelease(ct_line);
    int32_t at = have_best ? best_idx : (have_any ? any_idx : lo);
    if (para.spacedText && at < hi) {
      at = (int32_t)[para.spacedText rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)at].location;
    }
    *out_utf16 = at;
    return 1;
  }
}
