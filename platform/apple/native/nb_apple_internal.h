#ifndef NATIVEBIT_APPLE_INTERNAL_H
#define NATIVEBIT_APPLE_INTERNAL_H

// Apple-shared (macOS + iOS) internal definitions for `platform/apple/native/` (`docs/phase4-spec.md` §3.2).
// MUST stay free of any UI-toolkit framework: only Foundation / CoreGraphics / CoreText / Metal /
// QuartzCore / ImageIO / os_unfair_lock / C11 atomics. OS shells implement the 4 platform hooks below.

#import "nb_host_apple.h"
#import <CoreGraphics/CoreGraphics.h>
#import <CoreText/CoreText.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <os/lock.h>
#include <stdatomic.h>
#include <stdbool.h>

#if !__has_feature(objc_arc)
#error "All NativeBit Apple host .m files MUST be compiled with -fobjc-arc"
#endif

#define NB_UPLOAD_RING_SLOTS 3
#define NB_MAX_CLIP_DEPTH 64
#define NB_ATLAS_DIM 1024
#define NB_ATLAS_MAX_PAGES 8

// GPU instance for GlyphPSO and IconPSO (48 bytes, 16-byte aligned)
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
  // NB_LINE_WHOLE, NB_LINE_HIDDEN or NB_LINE_DOTTED
  int32_t cut;
  // Where the line has its 0 and where its first run starts, in x of `ct_line`. CoreText puts the
  // blanks at the end of right-to-left text before 0.
  float left_pt;
  float run_left_pt;
  // Where the U+200B at the end begin. CoreText has no x for them.
  int32_t tail;
} NbHostShapedLine;

typedef struct {
  int32_t start;
  int32_t end;
  uint32_t rgba;
} NbHostColorRange;

// The attribute of a run that is an inline box. Its glyph is not drawn.
extern NSString *const nb_box_attribute;

@interface NbHostShapedParagraph : NSObject
@property(nonatomic, copy) NSString *spacedText;
@property(nonatomic, assign) uint32_t shapeId;
@property(nonatomic, assign) uint32_t fontEpoch;
@property(nonatomic, assign) float widthPt;
@property(nonatomic, assign) float heightPt;
@property(nonatomic, assign) int32_t lineCount;
@property(nonatomic, assign) NbHostShapedLine *lines;
// Ranges whose glyphs override the DrawShape tint, ascending and disjoint. They live beside the
// lines and not in the attributed string, so a recolored paragraph can share its CTLines.
@property(nonatomic, assign) NbHostColorRange *colors;
@property(nonatomic, assign) int32_t colorCount;
@end

@interface NbHostIconEntry : NSObject
@property(nonatomic, assign) uint32_t iconId;
@property(nonatomic, assign) uint32_t iconEpoch;
@property(nonatomic, assign) BOOL isSfSymbol;
@property(nonatomic, copy) NSString *symbolName;
@property(nonatomic, assign) float pointSizePt;
@property(nonatomic, assign) int32_t weight;
@property(nonatomic, assign) float widthPt;
@property(nonatomic, assign) float heightPt;
@property(nonatomic, assign) int32_t rawWidthPx;
@property(nonatomic, assign) int32_t rawHeightPx;
@property(nonatomic, strong) NSData *rawAlpha;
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
  uint64_t alloc_token;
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
@property(nonatomic, strong) NSMutableArray<id<MTLTexture>> *inkTiles;
@property(nonatomic, strong) id<MTLBuffer> quadBuffer;
@property(nonatomic, strong) id<MTLBuffer> strokeBuffer;
@property(nonatomic, strong) id<MTLBuffer> glyphBuffer;
@property(nonatomic, strong) id<MTLBuffer> stagingBuffer;
@property(nonatomic, assign) BOOL inUse;
@end

// Lock-free background GPU submission gate. Owned by NbAppContext; CB completion handlers retain
// only this object (never the app), so app teardown never moves to Metal's completion thread.
@interface NbGpuSubmitGate : NSObject {
@public
  _Atomic bool _allowed;
  _Atomic int32_t _inFlight;
}
@end

@class NbAppContext;
@class NbWindowContext;
@class NbImeSpillPayload;
@class NbEventGroup;
@class NbHostCommandRecord;
@class NbSurfaceBacking;
@class NbOffscreenSurface;

// Immutable 3-slot Metal texture backing generation for one (widthPx, heightPx, storageMode).
// Strongly retained by active producer leases and consumer GPU completion handlers so resize/destroy
// never races in-flight CPU uploads or GPU reads.
@interface NbSurfaceBacking : NSObject {
@public
  int32_t inFlight[3];
}
@property(nonatomic, assign) uint64_t backingGen;
@property(nonatomic, assign) int32_t widthPx;
@property(nonatomic, assign) int32_t heightPx;
@property(nonatomic, assign) uint32_t storageMode;
@property(nonatomic, strong) NSArray<id<MTLTexture>> *slots;
@property(nonatomic, assign) int32_t publishedSlot;
@property(nonatomic, assign) int32_t producerLeasedSlot;
@property(nonatomic, assign) uint64_t leaseToken;
@end

// Controlled host offscreen surface owning a strong-lease 3-slot BGRA8Unorm_sRGB ring.
// Lock hierarchy: domain->_lock -> app->_lock -> surface->_lock (leaf lock).
@interface NbOffscreenSurface : NSObject {
@public
  os_unfair_lock _lock;
}
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic, assign) uint32_t surfaceId;
@property(nonatomic, assign) uint32_t surfaceGen;
@property(nonatomic, assign) BOOL alive;
@property(nonatomic, assign) uint64_t revision;
@property(nonatomic, assign) uint64_t nextBackingGen;
@property(nonatomic, strong) NbSurfaceBacking *backing;
@end

// Isolated rendering/shaping/atlas resource domain (main window uses app.mainDomain;
// an auxiliary panel gets its own private NbResourceDomain while sharing the app's single
// process-wide event pump and focus barrier).
@interface NbResourceDomain : NSObject {
@public
  os_unfair_lock _lock;
}
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic, strong) NSDictionary<NSArray *, NSArray *> *inkCache;
@property(nonatomic, strong) NSArray<NbUploadSlot *> *uploadRing;
@property(nonatomic, strong) NSMutableArray<NbAtlasPage *> *monoPages;
@property(nonatomic, strong) NSMutableArray<NbAtlasPage *> *colorPages;
@property(nonatomic, strong) NSMutableDictionary<NSString *, NSValue *> *glyphCache;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbHostShapedParagraph *> *shapeTable;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbHostIconEntry *> *iconTable;
@property(nonatomic, assign) uint32_t nextShapeId;
@property(nonatomic, assign) uint32_t nextIconId;
@property(nonatomic, assign) uint32_t fontEpoch;
@property(nonatomic, assign) uint32_t iconEpoch;
@property(nonatomic, assign) uint64_t useSeq;
@property(nonatomic, assign) uint64_t nextAllocToken;
@property(nonatomic, assign) int32_t atlasDim;
@property(nonatomic, assign) int32_t atlasMaxPages;
@property(nonatomic, assign) uint32_t atlasEvictions;
// Phase 3 P3.6: Opt-2 shaping & Opt-3 GPU/present timing counters (protected by _lock)
@property(nonatomic, assign) uint64_t shapeCalls;
@property(nonatomic, assign) uint64_t shapeTotalNs; // CLOCK_THREAD_CPUTIME_ID ns
@property(nonatomic, assign) uint64_t shapeWallNs;  // CLOCK_UPTIME_RAW elapsed ns
@property(nonatomic, assign) uint64_t glyphCacheHits;
@property(nonatomic, assign) uint64_t glyphCacheMisses;
@property(nonatomic, assign) uint64_t gpuSampleCount;
@property(nonatomic, assign) uint64_t gpuLastNs;
@property(nonatomic, assign) uint64_t gpuTotalNs;
@property(nonatomic, assign) uint64_t commitLastNs;
@property(nonatomic, assign) uint64_t commitTotalNs;
@property(nonatomic, assign) uint64_t firstPresentNs;
@property(nonatomic, assign) uint64_t presentCount;

- (instancetype)initWithApp:(NbAppContext *)app;
@end

@class NbImageStore;
@class NbEffect;

// Window/menu/dialog shell fields below are only touched by the OS shell; they are plain
// Foundation/CF types so this interface stays UI-toolkit free.
@interface NbAppContext : NSObject {
@public
  os_unfair_lock _lock;
}
@property(nonatomic, strong, readonly) id<MTLDevice> device;
@property(nonatomic, strong, readonly) id<MTLCommandQueue> commandQueue;
@property(nonatomic, strong, readonly) NbGpuSubmitGate *gpuGate;
@property(nonatomic, strong) NbAppContext *widePipelines;
@property(nonatomic) BOOL floating;
- (instancetype)initWide:(id<MTLDevice>)device;
@property(nonatomic, strong) id<MTLRenderPipelineState> quadPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> fillPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> strokePSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> glyphPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> glyphFillPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> iconPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> surfacePSO, blendPSO;
// From each of these to the one that draws the same in a turned group.
@property(nonatomic, strong) NSMapTable<id<MTLRenderPipelineState>, id<MTLRenderPipelineState>> *turnedPSOs;
@property(nonatomic, strong) id<MTLRenderPipelineState> blurPassPSO;
@property(nonatomic, strong) id<MTLRenderPipelineState> blurPanelPSO;
@property(nonatomic, assign) BOOL blurAttempted;
@property(nonatomic, strong) id<MTLSamplerState> glyphSampler;
@property(nonatomic, strong) id<MTLSamplerState> iconSampler;
@property(nonatomic, assign) BOOL pipelinesAttempted;
@property(nonatomic, assign) BOOL corePipelinesReady;
@property(nonatomic, assign) uint32_t supportedCaps;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbOffscreenSurface *> *surfaces;
@property(nonatomic, assign) uint32_t nextSurfaceId;
@property(nonatomic, assign) uint32_t nextSurfaceGen;
@property(nonatomic, strong) NbImageStore *imageStore;  // nil before the first image
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbEffect *> *effects;  // nil before the first
@property(nonatomic, assign) uint32_t lastEffectId;
@property(nonatomic, strong) NbResourceDomain *mainDomain;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSMutableArray *> *pendingFonts;
@property(atomic, copy) NSDictionary<NSNumber *, NSArray *> *appFonts;
@property(atomic) uint32_t defaultFontSlot;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbWindowContext *> *windows;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbImeSpillPayload *> *imeSpills;
@property(nonatomic, strong) NSMutableData *dispatchLedger;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbEventGroup *> *eventGroups;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NbHostCommandRecord *> *hostCommands;
@property(nonatomic, assign) uint64_t nextGroupHandle;
@property(nonatomic, assign) uint64_t nextHostCmdHandle;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *axActions;
@property(nonatomic, assign) uint64_t nextAxActionHandle;
@property(nonatomic, assign) uint64_t dispatchSerial;
@property(nonatomic, assign) uint64_t barrierPendingSerial;
@property(nonatomic, assign) uint32_t barrierWindowId;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *outstandingBarriers;
@property(nonatomic, strong) id pendingDeferredEvent;
@property(nonatomic, assign) uint64_t nextSpillId;
@property(nonatomic, assign) uint32_t nextWindowId;
@property(nonatomic, assign) BOOL windowIdExhausted;
@property(nonatomic, assign) uint32_t nextPointerSeqId;
@property(nonatomic, assign) BOOL appBootstrapped;
@property(nonatomic, assign) BOOL ownsForegroundPump;
@property(nonatomic, assign) BOOL pumpBlocking;
@property(nonatomic, assign) BOOL inMenuTracking;
@property(nonatomic, assign) int32_t menuTrackingDepth;
@property(nonatomic, strong) id menuBeginObserver;
@property(nonatomic, strong) id menuEndObserver;
@property(nonatomic, strong) id appDelegate;
@property(nonatomic, strong) id defaultMainMenu;
@property(nonatomic, strong) id menuTarget;
@property(nonatomic, assign) uint32_t lastKeyPeerWindowId;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *dialogs;
@property(nonatomic, assign) uint64_t nextDialogReqId;
@property(nonatomic, assign) BOOL dialogReqIdExhausted;
@property(nonatomic, assign) NSUInteger reservedDialogSlots;
@property(nonatomic, assign) BOOL testSuppressSheetPresentation;
@property(nonatomic, assign) uint64_t nextQuitToken;
@property(nonatomic, assign) uint64_t pendingQuitToken;
@property(nonatomic, assign) int quitReason;
@property(nonatomic, assign) uint64_t authorizedQuitToken;
@property(nonatomic, assign) BOOL testSuppressTerminateCall;
@property(nonatomic, assign) uint64_t pendingDisplaySerial;
@property(nonatomic, assign) uint64_t observedDisplaySerial;
@property(nonatomic, assign) uint64_t pendingSurfaceSerial;
@property(nonatomic, assign) uint64_t observedSurfaceSerial;
@property(nonatomic, assign) uint64_t nextDisplayLinkGen;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, id> *displayLinks;
@property(nonatomic, assign) void (*liveResizeCallback)(int64_t app_handle);
@property(nonatomic, assign) CFRunLoopObserverRef liveResizeObserver;
@property(nonatomic, strong) NSTimer *liveResizeRetryTimer;
@property(nonatomic, assign) int32_t liveResizeActiveCount;

- (BOOL)ensurePipelinesReady;
@end

#define NB_PRESENT_RING_CAP 512

// Per-command immutable timing box populated directly in MTLCommandBuffer addCompletedHandler:
// so wait_timing() is completely independent of caller wait/polling latency.
@interface NbCommandTiming : NSObject {
@public
  dispatch_semaphore_t _doneSem;
}
@property(nonatomic, assign) uint64_t commitStartNs;
@property(nonatomic, assign) uint64_t gpuNs;
@property(nonatomic, assign) uint64_t commitCompleteNs;
@property(nonatomic, assign) BOOL ok;
@end

@interface NbMetalDamage : NSObject
@property(nonatomic, assign) uint64_t full, partial, unchanged, paintedPixels, totalPixels;
+ (instancetype)fromEnvironment;
@end

// Opt-in, synchronous render inputs. The shell retains the pipeline and sorted
// commands through encoding. A UINT32_MAX sentinel terminates the list.
typedef struct { uint32_t command; uint8_t opacity; CGRect scissor; } NbHole;
typedef struct {
  const NbHole *rows;
  __unsafe_unretained id<MTLRenderPipelineState> pipeline, correction;
} NbMetalHoles;
id<MTLRenderPipelineState> nb_metal_plane_pipeline(id<MTLDevice> device);
void nb_metal_correct_holes(id<MTLRenderCommandEncoder> enc, const NbMetalHoles *holes, CGRect region);
id<MTLRenderPipelineState> nb_metal_hole_pipeline(id<MTLDevice> device);

// Per-window hardware presentation ring populated strictly from MTLDrawable.presentedTime > 0.0.
@class NbMetalBlur;

// The blurs behind the panels of one window or target.
@interface NbMetalBlurs : NSObject {
@public id<MTLTexture> layers[13];
@public uint64_t pictureOwners[13];
}
@property(nonatomic, assign) uint64_t groupAllocations;
@property(nonatomic, copy) NSArray<NbMetalBlur *> *shown; // by the last packet submitted
@property(nonatomic, assign) uint64_t drawn;              // since the start
@end

id<MTLRenderPipelineState> nb_metal_cover_pipeline(id<MTLDevice> device, BOOL alpha);
typedef struct { float bounds[4], clip[4]; uint32_t surface; float tint, radius, pad; } NbRegion;
typedef struct { NbRegion slots[8]; uint32_t clear, count, pad[2]; } NbMaterial;
@interface NbPresentTracker : NSObject {
@public
  os_unfair_lock _lock;
  uint64_t _ringNs[NB_PRESENT_RING_CAP];
}
@property(nonatomic, assign) const NbMetalHoles *holes;
@property(nonatomic, strong) id<MTLRenderPipelineState> alphaPSO;
@property(nonatomic, strong) id<MTLTexture> alphaBacking;
@property(nonatomic) float headroom;
@property(nonatomic) NbMaterial material;
@property(nonatomic, assign) uint64_t firstPresentNs;
@property(nonatomic, assign) uint64_t presentCount;
@property(nonatomic, strong) NbMetalDamage *damage;
@property(nonatomic, strong, readonly) NbMetalBlurs *blurs;
@property(nonatomic, assign) uint64_t skippedCount;
- (void)recordPresentedTime:(CFTimeInterval)presentedTime;
- (void)reset;
@end

@interface NbOffscreenTarget : NSObject
@property(nonatomic, strong) NbMetalDamage *damage;
@property(nonatomic, strong) NbMetalBlurs *blurs;
@property(nonatomic, strong) NbAppContext *app;
@property(nonatomic, strong) NbResourceDomain *domain;
@property(nonatomic, strong) id<MTLTexture> colorTexture;
@property(nonatomic, strong) id<MTLBuffer> readbackBuffer;
@property(nonatomic, strong) id<MTLCommandBuffer> lastCB;
@property(nonatomic, strong) NbCommandTiming *lastTiming;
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

// Resolve either NbAppContext* (returns mainDomain) or NbResourceDomain* (returns self).
NbResourceDomain *nb_resolve_domain(int64_t handle);

// ---------------------------------------------------------------------------
// Platform hooks: implemented once per OS shell (macOS: nb_window_macos.m + nb_sf_symbol_macos.m).
// ---------------------------------------------------------------------------

// Window teardown on nb_host_app_destroy (before surfaces are released) & surface-change wake.
void nb_apple_cleanup_app_on_destroy(NbAppContext *app);
void nb_apple_notify_surface_changed(NbAppContext *app);

// The image drawn into `w` by `h`, as premultiplied sRGB BGRA8 rows of `w * 4` bytes, or NULL. On
// black if `opaque`. The caller frees them.
uint8_t *nb_apple_image_rows(CGImageRef image, size_t w, size_t h, BOOL opaque);

// SF Symbol natural size in logical pt for (name, point size, weight index 0..3 =
// regular/medium/semibold/bold). Returns NO when the symbol does not exist on this OS.
BOOL nb_apple_measure_sf_symbol(
    NSString *name, float point_size_pt, int32_t weight, double *out_w_pt, double *out_h_pt);

// Draw the configured SF Symbol aspect-fit into dst_rect of a zeroed RGBA8 premultiplied-last sRGB
// bitmap context (row 0 = top, non-flipped CG coordinates). Returns NO when drawing failed.
BOOL nb_apple_rasterize_sf_symbol_rgba(
    NSString *name, float point_size_pt, int32_t weight, CGContextRef rgba_ctx, CGRect dst_rect);

// ---------------------------------------------------------------------------
// Lock-free background GPU submission gate (nb_apple_metal.m).
// ---------------------------------------------------------------------------

// Reserve one in-flight command buffer slot. Increment-then-check (seq_cst) so that once
// nb_apple_app_set_gpu_submission_allowed(app, 0) returns, every CB that can still commit is
// already visible in nb_apple_app_in_flight_cb_count(). Returns NO (nothing reserved) when blocked.
BOOL nb_apple_gpu_submit_begin(NbGpuSubmitGate *gate);
// Release a reservation: from the CB completion handler, or on any path that never committed.
int32_t nb_apple_write_gpu(int64_t app_handle, uint32_t surface_id, uint32_t surface_gen,
                           uint32_t storage, BOOL (^encode)(id<MTLCommandBuffer>, id<MTLTexture>));
void nb_apple_gpu_submit_end(NbGpuSubmitGate *gate);

CTFontRef nb_create_face_font(NbAppContext *, uint32_t, CGFloat);
CTFontRef nb_named_font(const uint16_t *, int32_t, double, int32_t, bool);
int32_t nb_outline_resolved(void *, CTFontRef (*)(void *, const uint16_t *, int32_t, double, int32_t, bool),
    const uint16_t *, int32_t, const uint16_t *, int32_t, const double *, int32_t, int32_t, double *, int32_t);

// Internal helpers implemented in nb_apple_text_atlas.m
NSString *nb_font_cache_prefix(CTFontRef ct_font, float scale_factor);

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
    NSData **coverage, NbCachedGlyph *outGlyph);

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
    NbCachedGlyph *outGlyph);

void nb_atlas_unpin_pages_locked(NbResourceDomain *domain, NSArray<NbAtlasPage *> *pages);

// Internal helpers implemented in nb_apple_metal.m
BOOL nb_metal_wide(NbAppContext *app);
uint64_t nb_host_linear(int64_t, int32_t, int32_t, const uint16_t *, int32_t);
BOOL nb_metal_init_pipelines(NbAppContext *app);

int32_t nb_metal_precheck_window_packet_ext(
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    uint32_t host_caps,
    int32_t expected_w_px,
    int32_t expected_h_px,
    float expected_scale);

int32_t nb_metal_submit_ext_to_texture(
    NbAppContext *app,
    NbResourceDomain *domain,
    id<MTLTexture> colorTexture,
    id<CAMetalDrawable> drawable,
    int32_t width_px,
    int32_t height_px,
    float expected_scale,
    BOOL present_with_transaction,
    const uint8_t *base_bytes,
    int32_t base_len,
    const uint8_t *sidecar_bytes,
    int32_t sidecar_len,
    NbOffscreenTarget *offscreen_target,
    NbPresentTracker *present_tracker);

// Optional whitebox test hooks (NULL / NO in production).
extern void (*g_nb_test_surface_resize_alloc_hook)(uint64_t backing_gen);
extern BOOL g_nb_test_force_post_pin_retry;

#endif // NATIVEBIT_APPLE_INTERNAL_H
