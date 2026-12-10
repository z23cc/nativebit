#import "nb_internal.h"

@implementation NbHostShapedParagraph
- (void)dealloc {
  if (_lines != NULL) {
    for (int32_t i = 0; i < _lineCount; i++) {
      if (_lines[i].ct_line != NULL) {
        CFRelease(_lines[i].ct_line);
        _lines[i].ct_line = NULL;
      }
    }
    free(_lines);
    _lines = NULL;
  }
}
@end

@implementation NbAtlasPage
@end

@implementation NbUploadSlot
@end

@implementation NbOffscreenTarget
@end

@implementation NbAppContext
- (instancetype)init {
  self = [super init];
  if (self) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _device = MTLCreateSystemDefaultDevice();
    if (_device != nil) {
      _commandQueue = [_device newCommandQueue];
      NSMutableArray<NbUploadSlot *> *ring =
          [NSMutableArray arrayWithCapacity:NB_UPLOAD_RING_SLOTS];
      for (int i = 0; i < NB_UPLOAD_RING_SLOTS; i++) {
        NbUploadSlot *slot = [[NbUploadSlot alloc] init];
        slot.inUse = NO;
        [ring addObject:slot];
      }
      _uploadRing = [ring copy];
    }
    _monoPages = [NSMutableArray array];
    _colorPages = [NSMutableArray array];
    _glyphCache = [NSMutableDictionary dictionary];
    _shapeTable = [NSMutableDictionary dictionary];
    _windows = [NSMutableDictionary dictionary];
    _imeSpills = [NSMutableDictionary dictionary];
    _eventBuffer = [NSMutableData dataWithCapacity:16384];
    _nextSpillId = 1ULL;
    _nextShapeId = 1;
    _nextWindowId = 1;
    _nextPointerSeqId = 1;
    _fontEpoch = 1;
    _useSeq = 1;
    _atlasDim = NB_ATLAS_DIM;
    _atlasMaxPages = NB_ATLAS_MAX_PAGES;
    _atlasEvictions = 0;
    _appBootstrapped = NO;
    _pumpBlocking = NO;
    _focusBarrierPending = NO;
    _liveResizeCallback = NULL;
    _liveResizeObserver = NULL;
    _liveResizeRetryTimer = nil;
    _liveResizeActiveCount = 0;
  }
  return self;
}

- (void)dealloc {
  if (_liveResizeRetryTimer != nil) {
    [_liveResizeRetryTimer invalidate];
    _liveResizeRetryTimer = nil;
  }
  if (_liveResizeObserver != NULL) {
    CFRunLoopObserverInvalidate(_liveResizeObserver);
    CFRelease(_liveResizeObserver);
    _liveResizeObserver = NULL;
  }
}

- (BOOL)ensurePipelinesReady {
  if (_device == nil || _commandQueue == nil) {
    return NO;
  }
  if (_quadPSO != nil && _glyphPSO != nil && _glyphSampler != nil) {
    return YES;
  }
  return nb_metal_init_pipelines(self);
}
@end

int32_t nb_host_arc(void) {
  return 1;
}

int64_t nb_host_app_create(void) {
  @autoreleasepool {
    NbAppContext *ctx = [[NbAppContext alloc] init];
    if (ctx == nil) {
      return 0;
    }
    return (int64_t)(uintptr_t)CFBridgingRetain(ctx);
  }
}

void nb_host_app_destroy(int64_t app_handle) {
  if (app_handle == 0) {
    return;
  }
  @autoreleasepool {
    CFTypeRef ref = (CFTypeRef)(uintptr_t)app_handle;
    CFRelease(ref);
  }
}

int32_t nb_host_app_metal_available(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    return (ctx.device != nil && ctx.commandQueue != nil) ? 1 : 0;
  }
}

int32_t nb_host_app_gpu_is_uma(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    if (ctx.device == nil) {
      return 0;
    }
    return ctx.device.hasUnifiedMemory ? 1 : 0;
  }
}

uint32_t nb_host_app_font_epoch(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&ctx->_lock);
    uint32_t ep = ctx.fontEpoch;
    os_unfair_lock_unlock(&ctx->_lock);
    return ep;
  }
}

uint32_t nb_host_app_bump_font_epoch(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&ctx->_lock);
    ctx.fontEpoch += 1;
    if (ctx.fontEpoch == 0) {
      ctx.fontEpoch = 1;
    }
    [ctx.shapeTable removeAllObjects];
    [ctx.glyphCache removeAllObjects];
    uint32_t ep = ctx.fontEpoch;
    os_unfair_lock_unlock(&ctx->_lock);
    return ep;
  }
}

int32_t nb_host_app_configure_atlas(
    int64_t app_handle, int32_t atlas_dim, int32_t max_pages) {
  if (app_handle == 0 || atlas_dim < 64 || atlas_dim > 4096 ||
      max_pages < 1 || max_pages > 64) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&ctx->_lock);
    int32_t ok = 0;
    if (ctx.monoPages.count == 0 && ctx.colorPages.count == 0) {
      ctx.atlasDim = atlas_dim;
      ctx.atlasMaxPages = max_pages;
      ok = 1;
    }
    os_unfair_lock_unlock(&ctx->_lock);
    return ok;
  }
}

uint32_t nb_host_app_atlas_evictions(int64_t app_handle) {
  if (app_handle == 0) {
    return 0;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&ctx->_lock);
    uint32_t ev = ctx.atlasEvictions;
    os_unfair_lock_unlock(&ctx->_lock);
    return ev;
  }
}
