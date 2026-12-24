#import "nb_apple_internal.h"
#include <time.h>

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
  free(_colors);
  _colors = NULL;
}
@end

@implementation NbHostIconEntry
@end

@implementation NbAtlasPage
@end

@implementation NbUploadSlot
@end

@implementation NbGpuSubmitGate
- (instancetype)init {
  self = [super init];
  if (self) {
    atomic_init(&_allowed, true);
    atomic_init(&_inFlight, 0);
  }
  return self;
}
@end

@implementation NbCommandTiming
- (instancetype)init {
  self = [super init];
  if (self) {
    _doneSem = dispatch_semaphore_create(0);
    _commitStartNs = 0ULL;
    _gpuNs = 0ULL;
    _commitCompleteNs = 0ULL;
    _ok = NO;
  }
  return self;
}
@end

@implementation NbPresentTracker
- (instancetype)init {
  self = [super init];
  if (self) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _firstPresentNs = 0ULL;
    _presentCount = 0ULL;
    _blurs = [[NbMetalBlurs alloc] init];
    _skippedCount = 0ULL;
  }
  return self;
}

- (void)recordPresentedTime:(CFTimeInterval)presentedTime {
  // Apple Metal SDK contract: presentedTime == 0.0 indicates a skipped/unpresented drawable.
  if (!(presentedTime > 0.0 && isfinite(presentedTime))) {
    os_unfair_lock_lock(&_lock);
    _skippedCount += 1ULL;
    os_unfair_lock_unlock(&_lock);
    return;
  }
  uint64_t pns = (uint64_t)(presentedTime * 1.0e9);
  os_unfair_lock_lock(&_lock);
  if (_firstPresentNs == 0ULL) {
    _firstPresentNs = pns;
  }
  _ringNs[_presentCount % NB_PRESENT_RING_CAP] = pns;
  _presentCount += 1ULL;
  os_unfair_lock_unlock(&_lock);
}

- (void)reset {
  os_unfair_lock_lock(&_lock);
  _firstPresentNs = 0ULL;
  _presentCount = 0ULL;
  _skippedCount = 0ULL;
  os_unfair_lock_unlock(&_lock);
}
@end

@implementation NbOffscreenTarget
@end

@implementation NbResourceDomain
- (instancetype)initWithApp:(NbAppContext *)app {
  self = [super init];
  if (self) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _app = app;
    if (app != nil) {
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
    _iconTable = [NSMutableDictionary dictionary];
    _nextShapeId = 1;
    _nextIconId = 1;
    _fontEpoch = 1;
    _iconEpoch = 1;
    _useSeq = 1;
    _nextAllocToken = 1;
    _atlasDim = NB_ATLAS_DIM;
    _atlasMaxPages = NB_ATLAS_MAX_PAGES;
    _atlasEvictions = 0;
    _shapeCalls = 0ULL;
    _shapeTotalNs = 0ULL;
    _shapeWallNs = 0ULL;
    _glyphCacheHits = 0ULL;
    _glyphCacheMisses = 0ULL;
    _gpuSampleCount = 0ULL;
    _gpuLastNs = 0ULL;
    _gpuTotalNs = 0ULL;
    _commitLastNs = 0ULL;
    _commitTotalNs = 0ULL;
    _firstPresentNs = 0ULL;
    _presentCount = 0ULL;
  }
  return self;
}
@end

@implementation NbAppContext {
  dispatch_group_t _deviceGroup;
}
@synthesize device = _device;
@synthesize commandQueue = _commandQueue;

// Only pipeline state, on the same device. Resource domains, queues and
// surface ownership stay with the original context.
- (instancetype)initWide:(id<MTLDevice>)device {
  if ((self = [super init])) {
    _deviceGroup = dispatch_group_create();
    _device = device;
    _floating = YES;
  }
  return self;
}

- (instancetype)init {
  self = [super init];
  if (self) {
    _lock = OS_UNFAIR_LOCK_INIT;
    _gpuGate = [[NbGpuSubmitGate alloc] init];
    // The device is created off the main thread, overlapping the OS shell's application
    // bootstrap and window creation on a cold launch. The `device` and `commandQueue` getters
    // wait for it.
    _deviceGroup = dispatch_group_create();
    dispatch_group_async(_deviceGroup, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
      id<MTLDevice> device = MTLCreateSystemDefaultDevice();
      self->_device = device;
      if (device != nil) {
        self->_commandQueue = [device newCommandQueue];
      }
    });
    _mainDomain = [[NbResourceDomain alloc] initWithApp:self];
    _windows = [NSMutableDictionary dictionary];
    _imeSpills = [NSMutableDictionary dictionary];
    _dispatchLedger = [NSMutableData dataWithCapacity:(24U * 64U)];
    _eventGroups = [NSMutableDictionary dictionary];
    _hostCommands = [NSMutableDictionary dictionary];
    _nextGroupHandle = 1ULL;
    _nextHostCmdHandle = 1ULL;
    _axActions = [NSMutableDictionary dictionary];
    _nextAxActionHandle = 1ULL;
    _dispatchSerial = 0ULL;
    _barrierPendingSerial = 0ULL;
    _barrierWindowId = 0U;
    _outstandingBarriers = [NSMutableDictionary dictionary];
    _pendingDeferredEvent = nil;
    _nextSpillId = 1ULL;
    _nextWindowId = 1;
    _windowIdExhausted = NO;
    _nextPointerSeqId = 1;
    _appBootstrapped = NO;
    _ownsForegroundPump = NO;
    _pumpBlocking = NO;
    _inMenuTracking = NO;
    _menuTrackingDepth = 0;
    _menuBeginObserver = nil;
    _menuEndObserver = nil;
    _appDelegate = nil;
    _defaultMainMenu = nil;
    _menuTarget = nil;
    _lastKeyPeerWindowId = 0U;
    _dialogs = [NSMutableDictionary dictionary];
    _nextDialogReqId = 0ULL;
    _dialogReqIdExhausted = NO;
    _reservedDialogSlots = 0U;
    _testSuppressSheetPresentation = NO;
    _nextQuitToken = 0ULL;
    _pendingQuitToken = 0ULL;
    _authorizedQuitToken = 0ULL;
    _testSuppressTerminateCall = NO;
    _pendingDisplaySerial = 0ULL;
    _observedDisplaySerial = 0ULL;
    _pendingSurfaceSerial = 0ULL;
    _observedSurfaceSerial = 0ULL;
    _pipelinesAttempted = NO;
    _corePipelinesReady = NO;
    _supportedCaps = NB_CAP_NONE;
    _surfaces = [NSMutableDictionary dictionary];
    _nextSurfaceId = 1U;
    _nextSurfaceGen = 1U;
    _nextDisplayLinkGen = 0ULL;
    _displayLinks = [NSMutableDictionary dictionary];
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

- (id<MTLDevice>)device {
  dispatch_group_wait(_deviceGroup, DISPATCH_TIME_FOREVER);
  return _device;
}

- (id<MTLCommandQueue>)commandQueue {
  dispatch_group_wait(_deviceGroup, DISPATCH_TIME_FOREVER);
  return _commandQueue;
}

- (BOOL)ensurePipelinesReady {
  if (self.device == nil || self.commandQueue == nil) {
    return NO;
  }
  if (_pipelinesAttempted) {
    return _corePipelinesReady;
  }
  return nb_metal_init_pipelines(self);
}
@end

NbResourceDomain *nb_resolve_domain(int64_t handle) {
  if (handle == 0) {
    return nil;
  }
  id obj = (__bridge id)(void *)(uintptr_t)handle;
  if ([obj isKindOfClass:[NbResourceDomain class]]) {
    return (NbResourceDomain *)obj;
  }
  if ([obj isKindOfClass:[NbAppContext class]]) {
    return ((NbAppContext *)obj).mainDomain;
  }
  return nil;
}

static void nb_remove_cache_keys_with_prefix_locked(
    NbResourceDomain *domain, NSString *prefix) {
  NSMutableArray<NSString *> *toRemove = [NSMutableArray array];
  for (NSString *k in domain.glyphCache) {
    if ([k hasPrefix:prefix]) {
      [toRemove addObject:k];
    }
  }
  if (toRemove.count > 0) {
    [domain.glyphCache removeObjectsForKeys:toRemove];
  }
}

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
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    nb_apple_cleanup_app_on_destroy(ctx);
    os_unfair_lock_lock(&ctx->_lock);
    NSArray<NbOffscreenSurface *> *allSurfs = [ctx.surfaces allValues];
    [ctx.surfaces removeAllObjects];
    os_unfair_lock_unlock(&ctx->_lock);
    for (NbOffscreenSurface *s in allSurfs) {
      os_unfair_lock_lock(&s->_lock);
      s.alive = NO;
      s.revision = 0ULL;
      s.backing = nil;
      os_unfair_lock_unlock(&s->_lock);
    }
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

uint32_t nb_host_app_caps(int64_t app_handle) {
  if (app_handle == 0) {
    return NB_CAP_NONE;
  }
  @autoreleasepool {
    NbAppContext *ctx = (__bridge NbAppContext *)(void *)(uintptr_t)app_handle;
    os_unfair_lock_lock(&ctx->_lock);
    BOOL ok = [ctx ensurePipelinesReady];
    uint32_t caps = ok ? ctx.supportedCaps : NB_CAP_NONE;
    os_unfair_lock_unlock(&ctx->_lock);
    return caps;
  }
}

uint32_t nb_host_app_font_epoch(int64_t app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    uint32_t ep = domain.fontEpoch;
    os_unfair_lock_unlock(&domain->_lock);
    return ep;
  }
}

uint32_t nb_host_app_bump_font_epoch(int64_t app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    domain.fontEpoch += 1;
    if (domain.fontEpoch == 0) {
      domain.fontEpoch = 1;
    }
    [domain.shapeTable removeAllObjects];
    nb_remove_cache_keys_with_prefix_locked(domain, @"FONT|");
    uint32_t ep = domain.fontEpoch;
    os_unfair_lock_unlock(&domain->_lock);
    return ep;
  }
}

uint32_t nb_host_app_icon_epoch(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    uint32_t ep = domain.iconEpoch;
    os_unfair_lock_unlock(&domain->_lock);
    return ep;
  }
}

uint32_t nb_host_app_bump_icon_epoch(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    domain.iconEpoch += 1;
    if (domain.iconEpoch == 0) {
      domain.iconEpoch = 1;
    }
    [domain.iconTable removeAllObjects];
    nb_remove_cache_keys_with_prefix_locked(domain, @"ICON|");
    uint32_t ep = domain.iconEpoch;
    os_unfair_lock_unlock(&domain->_lock);
    return ep;
  }
}

int32_t nb_host_app_shape_count(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    int32_t c = (int32_t)domain.shapeTable.count;
    os_unfair_lock_unlock(&domain->_lock);
    return c;
  }
}

int32_t nb_host_app_icon_count(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    int32_t c = (int32_t)domain.iconTable.count;
    os_unfair_lock_unlock(&domain->_lock);
    return c;
  }
}

int32_t nb_host_app_configure_atlas(
    int64_t app_handle, int32_t atlas_dim, int32_t max_pages) {
  if (atlas_dim < 64 || atlas_dim > 4096 || max_pages < 1 || max_pages > 64) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    int32_t ok = 0;
    if (domain.monoPages.count == 0 && domain.colorPages.count == 0) {
      domain.atlasDim = atlas_dim;
      domain.atlasMaxPages = max_pages;
      ok = 1;
    }
    os_unfair_lock_unlock(&domain->_lock);
    return ok;
  }
}

uint32_t nb_host_app_atlas_evictions(int64_t app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    uint32_t ev = domain.atlasEvictions;
    os_unfair_lock_unlock(&domain->_lock);
    return ev;
  }
}

int32_t nb_host_domain_shape_stats(int64_t domain_or_app_handle, uint64_t *out4) {
  if (out4 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    out4[0] = domain.shapeCalls;
    out4[1] = domain.shapeTotalNs;
    out4[2] = domain.glyphCacheHits;
    out4[3] = domain.glyphCacheMisses;
    os_unfair_lock_unlock(&domain->_lock);
    return 1;
  }
}

uint64_t nb_host_domain_shape_wall_ns(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0ULL;
    }
    os_unfair_lock_lock(&domain->_lock);
    uint64_t w = domain.shapeWallNs;
    os_unfair_lock_unlock(&domain->_lock);
    return w;
  }
}

void nb_host_domain_shape_stats_reset(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return;
    }
    os_unfair_lock_lock(&domain->_lock);
    domain.shapeCalls = 0ULL;
    domain.shapeTotalNs = 0ULL;
    domain.shapeWallNs = 0ULL;
    domain.glyphCacheHits = 0ULL;
    domain.glyphCacheMisses = 0ULL;
    os_unfair_lock_unlock(&domain->_lock);
  }
}

int32_t nb_host_domain_gpu_stats(int64_t domain_or_app_handle, uint64_t *out7) {
  if (out7 == NULL) {
    return 0;
  }
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return 0;
    }
    os_unfair_lock_lock(&domain->_lock);
    out7[0] = domain.gpuSampleCount;
    out7[1] = domain.gpuLastNs;
    out7[2] = domain.gpuTotalNs;
    out7[3] = domain.commitLastNs;
    out7[4] = domain.commitTotalNs;
    out7[5] = domain.firstPresentNs;
    out7[6] = domain.presentCount;
    os_unfair_lock_unlock(&domain->_lock);
    return 1;
  }
}

void nb_host_domain_gpu_stats_reset(int64_t domain_or_app_handle) {
  @autoreleasepool {
    NbResourceDomain *domain = nb_resolve_domain(domain_or_app_handle);
    if (domain == nil) {
      return;
    }
    os_unfair_lock_lock(&domain->_lock);
    domain.gpuSampleCount = 0ULL;
    domain.gpuLastNs = 0ULL;
    domain.gpuTotalNs = 0ULL;
    domain.commitLastNs = 0ULL;
    domain.commitTotalNs = 0ULL;
    domain.firstPresentNs = 0ULL;
    domain.presentCount = 0ULL;
    os_unfair_lock_unlock(&domain->_lock);
  }
}

void nb_host_flush_stdout(void) {
  fflush(stdout);
}

int32_t nb_host_protocol_versions(uint32_t *out6) {
  if (out6 == NULL) {
    return 0;
  }
  out6[0] = NB_FRAME_VERSION;
  out6[1] = NB_SIDECAR_VERSION;
  out6[2] = NB_EVENT_RING_VERSION;
  out6[3] = NB_DISPATCH_LEDGER_VERSION;
  out6[4] = NB_AX_VERSION;
  out6[5] = NB_WIRE_ABI_VERSION;
  return 1;
}

uint64_t nb_host_now_ns(void) {
  return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

uint64_t nb_host_thread_cpu_ns(void) {
  return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
}
