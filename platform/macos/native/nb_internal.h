#ifndef NATIVEBIT_INTERNAL_H
#define NATIVEBIT_INTERNAL_H

#import "nb_host.h"
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <os/lock.h>

#if !__has_feature(objc_arc)
#error "All NativeBit macOS host .m files MUST be compiled with -fobjc-arc"
#endif

#define NB_UPLOAD_RING_SLOTS 3
#define NB_MAX_CLIP_DEPTH 64
#define NB_ATLAS_DIM 1024
#define NB_ATLAS_MAX_PAGES 8

// GPU instance for GlyphPSO (48 bytes, 16-byte aligned)
typedef struct {
  float x;
  float y;
  float w;
  float h;
  float u0;
  float v0;
  float u1;
  float v1;
  uint32_t color_rgba;
  float opacity;
  uint32_t is_color;   // 0 = R8 mono atlas, 1 = BGRA8 color emoji atlas
  uint32_t page_index; // resolved on CPU when batching; kept for alignment
} NbGlyphInstance;

_Static_assert(sizeof(NbGlyphInstance) == 48, "NbGlyphInstance must be 48 bytes");

typedef struct {
  int32_t utf16_start;
  int32_t utf16_len;
  float width_pt;
  float ascent_pt;
  float descent_pt;
  float leading_pt;
  float baseline_y_pt;
  float ink_left_pt;
  float ink_top_pt;
  float ink_right_pt;
  float ink_bottom_pt;
  // CoreText line retained inside host (released when paragraph is released)
  CTLineRef ct_line;
} NbHostShapedLine;

@interface NbHostShapedParagraph : NSObject
@property(nonatomic, assign) uint32_t shapeId;
@property(nonatomic, assign) uint32_t fontEpoch;
@property(nonatomic, assign) float widthPt;
@property(nonatomic, assign) float heightPt;
@property(nonatomic, assign) int32_t lineCount;
@property(nonatomic, assign) NbHostShapedLine *lines;
@end

@interface NbAtlasPage : NSObject
@property(nonatomic, strong) id<MTLTexture> texture;
@property(nonatomic, assign) BOOL isColor;
@property(nonatomic, assign) int32_t pageIndex;
@property(nonatomic, assign) int32_t cursorX;
@property(nonatomic, assign) int32_t cursorY;
@property(nonatomic, assign) int32_t shelfH;
@property(nonatomic, assign) int32_t pinCount;
@property(nonatomic, assign) uint64_t lastUsedSeq;
@end

typedef struct {
  int32_t page_index;
  BOOL is_color;
  int32_t tex_x;
  int32_t tex_y;
  int32_t tex_w;
  int32_t tex_h;
  float draw_w_px;
  float draw_h_px;
  float bearing_x_px;
  float bearing_y_px;
} NbCachedGlyph;

typedef struct {
  int32_t page_index;
  BOOL is_color;
  int32_t dst_x;
  int32_t dst_y;
  int32_t width;
  int32_t height;
  NSUInteger staging_offset;
  NSUInteger bytes_per_row;
} NbPendingBlit;

@interface NbUploadSlot : NSObject
@property(nonatomic, strong) id<MTLBuffer> quadBuffer;
@property(nonatomic, strong) id<MTLBuffer> glyphBuffer;
@property(nonatomic, strong) id<MTLBuffer> stagingBuffer;
@property(nonatomic, assign) BOOL inUse;
@end

@class NbWindowContext;
@class NbImeSpillPayload;

@interface NbAppContext : NSObject {
@public
  os_unfair_lock _lock;
}
@property(nonatomic, strong, readonly) id<MTLDevice> device;
@property(nonatomic, strong, readonly) id<MTLCommandQueue> commandQueue;
@property(nonatomic, strong) id<MTLRenderPipelineState> quadPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> glyphPSO;
@property(nonatomic, strong) id<MTLSamplerState> glyphSampler;
@property(nonatomic, strong) NSArray<NbUploadSlot *> *uploadRing;
@property(nonatomic, strong) NSMutableArray<NbAtlasPage *> *monoPages;
@property(nonatomic, strong) NSMutableArray<NbAtlasPage *> *colorPages;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *glyphCache;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbHostShapedParagraph *> *shapeTable;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbWindowContext *> *windows;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbImeSpillPayload *> *imeSpills;
@property(nonatomic, strong) NSMutableData *eventBuffer;
@property(nonatomic, assign) uint64_t nextSpillId;
@property(nonatomic, assign) uint32_t nextShapeId;
@property(nonatomic, assign) uint32_t nextWindowId;
@property(nonatomic, assign) uint32_t nextPointerSeqId;
@property(nonatomic, assign) uint32_t fontEpoch;
@property(nonatomic, assign) uint64_t useSeq;
@property(nonatomic, assign) int32_t atlasDim;
@property(nonatomic, assign) int32_t atlasMaxPages;
@property(nonatomic, assign) uint32_t atlasEvictions;
@property(nonatomic, assign) BOOL appBootstrapped;
@property(nonatomic, assign) BOOL pumpBlocking;
@property(nonatomic, assign) BOOL focusBarrierPending;
@property(nonatomic, assign) NbLiveResizeCallback liveResizeCallback;
@property(nonatomic, assign) CFRunLoopObserverRef liveResizeObserver;
@property(nonatomic, strong) NSTimer *liveResizeRetryTimer;
@property(nonatomic, assign) int32_t liveResizeActiveCount;

- (BOOL)ensurePipelinesReady;
@end

@interface NbOffscreenTarget : NSObject
@property(nonatomic, strong) NbAppContext *app;
@property(nonatomic, strong) id<MTLTexture> colorTexture;
@property(nonatomic, strong) id<MTLBuffer> readbackBuffer;
@property(nonatomic, strong) id<MTLCommandBuffer> lastCB;
@property(nonatomic, assign) BOOL lastRenderFailed;
@property(nonatomic, assign) int32_t widthPx;
@property(nonatomic, assign) int32_t heightPx;
@end

typedef struct {
  int32_t cursorX;
  int32_t cursorY;
  int32_t shelfH;
  uint64_t lastUsedSeq;
} NbAtlasPageState;

// Internal helpers implemented in nb_text_atlas.m
NSString *nb_font_cache_prefix(CTFontRef ct_font, float scale_factor);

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
    NbCachedGlyph *outGlyph);

void nb_atlas_unpin_pages_locked(NbAppContext *app, NSArray<NbAtlasPage *> *pages);

// Internal helpers implemented in nb_metal_renderer.m
BOOL nb_metal_init_pipelines(NbAppContext *app);

int32_t nb_metal_precheck_window_packet(
    const uint8_t *packet_bytes,
    int32_t packet_len,
    int32_t expected_w_px,
    int32_t expected_h_px,
    float expected_scale);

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
    NbOffscreenTarget *offscreen_target);

#endif // NATIVEBIT_INTERNAL_H
