#import "nb_internal.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#include <dlfcn.h>

// Resolve even the CoreVideo keys lazily. Linking the host archive without the
// player must require neither the decoder nor its dependent frameworks.
static Class playerClass, itemClass, outputClass;
static NSDictionary *settings;
static IOSurfaceRef (*surfaceOf)(CVPixelBufferRef);
static size_t (*widthOf)(CVPixelBufferRef), (*heightOf)(CVPixelBufferRef);

static NSString *videoKey(void *library, const char *symbol) {
  CFStringRef *key = dlsym(library, symbol);
  return key ? (__bridge NSString *)*key : nil;
}

static BOOL loadVideo(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    void *av = dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW);
    if (!av) return;
    void *cv = dlopen("/System/Library/Frameworks/CoreVideo.framework/CoreVideo", RTLD_NOW);
    if (!cv) return;
    CFStringRef *format = dlsym(cv, "kCVPixelBufferPixelFormatTypeKey");
    CFStringRef *metal = dlsym(cv, "kCVPixelBufferMetalCompatibilityKey");
    CFStringRef *io = dlsym(cv, "kCVPixelBufferIOSurfacePropertiesKey");
    if (!format || !metal || !io) return;
    NSString *color = videoKey(av, "AVVideoColorPropertiesKey");
    NSString *primaries = videoKey(av, "AVVideoColorPrimariesKey");
    NSString *transfer = videoKey(av, "AVVideoTransferFunctionKey");
    NSString *matrix = videoKey(av, "AVVideoYCbCrMatrixKey");
    if (!color || !primaries || !transfer || !matrix) return;
    settings = @{
      (__bridge NSString *)*format: @(kCVPixelFormatType_32BGRA),
      (__bridge NSString *)*metal: @YES, (__bridge NSString *)*io: @{},
      color: @{primaries: @"ITU_R_709_2", transfer: @"ITU_R_709_2", matrix: @"ITU_R_709_2"}
    };
    surfaceOf = dlsym(cv, "CVPixelBufferGetIOSurface");
    widthOf = dlsym(cv, "CVPixelBufferGetWidth");
    heightOf = dlsym(cv, "CVPixelBufferGetHeight");
    playerClass = NSClassFromString(@"AVPlayer");
    itemClass = NSClassFromString(@"AVPlayerItem");
    outputClass = NSClassFromString(@"AVPlayerItemVideoOutput");
  });
  return playerClass && itemClass && outputClass && surfaceOf && widthOf && heightOf;
}

@interface NbVideo : NSObject
@property(nonatomic, weak) NbAppContext *app;
@property(nonatomic, strong) AVPlayer *player;
@property(nonatomic, strong) AVPlayerItemVideoOutput *output;
@property(nonatomic, strong) id buffer;
@property(nonatomic, strong) id observer;
@property(nonatomic) int32_t request;
@property(nonatomic) int32_t completed;
@property(nonatomic) BOOL ended;
@property(nonatomic) BOOL failed;
@property(nonatomic) BOOL playing;
@property(nonatomic) BOOL remote;
@property(nonatomic) BOOL changed;
@property(nonatomic) BOOL shown;
@property(nonatomic) BOOL sought;
@property(nonatomic) BOOL retry;
@property(nonatomic) BOOL armed;
@property(nonatomic) BOOL deferred;
@property(nonatomic) double target;
@property(nonatomic) CGAffineTransform transform;
@property(nonatomic, strong) CIContext *context;
@property(nonatomic, strong) id<MTLTexture> oriented;
@end
@implementation NbVideo
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)item
                        change:(NSDictionary *)change context:(void *)context {
  (void)key; (void)item; (void)change; (void)context;
  __weak NbVideo *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    NbVideo *v = weak;
    if (!v || !v.deferred) return;
    v.changed = YES;
    nb_apple_notify_surface_changed(v.app);
  });
}
@end

static NbVideo *video(int64_t h) {
  return (__bridge NbVideo *)(void *)(uintptr_t)h;
}

static double seconds(CMTime t) {
  return CMTIME_IS_NUMERIC(t) && t.timescale > 0 ? (double)t.value / t.timescale : 0;
}

static void observe(NbVideo *v) {
  if (v.observer) [NSNotificationCenter.defaultCenter removeObserver:v.observer];
  int32_t request = v.request;
  AVPlayerItem *item = v.player.currentItem;
  __weak NbVideo *weak = v;
  v.observer = [NSNotificationCenter.defaultCenter
      addObserverForName:nil object:item queue:NSOperationQueue.mainQueue
      usingBlock:^(NSNotification *note) {
        NbVideo *live = weak;
        if (!live || live.request != request) return;
        if ([note.name isEqual:@"AVPlayerItemDidPlayToEndTimeNotification"]) live.ended = YES;
        if ([note.name isEqual:@"AVPlayerItemFailedToPlayToEndTimeNotification"]) live.failed = YES;
        if (live.failed || live.ended) { live.changed = YES; nb_apple_notify_surface_changed(live.app); }
      }];
}

int32_t nb_video_changed(int64_t h, int32_t delay) {
  NbVideo *v = video(h);
  if (delay < 0) v.retry = NO;
  if (!v.output && delay > 0 && !v.armed) {
    v.armed = YES;
    __weak NbVideo *weak = v;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, delay * NSEC_PER_MSEC),
                   dispatch_get_main_queue(), ^{
      NbVideo *live = weak;
      if (!live.app) return;
      live.armed = NO;
      live.changed = YES;
      nb_apple_notify_surface_changed(live.app);
    });
  }
  return v.changed;
}

static int64_t openMedia(int64_t app, const unichar *src, int32_t length, BOOL picture) {
  @autoreleasepool {
    if (!app || length <= 0 || !loadVideo()) return 0;
    NSString *s = [[NSString alloc] initWithCharacters:src length:(NSUInteger)length];
    NSURL *url = [s hasPrefix:@"/"] ? [NSURL fileURLWithPath:s] : [NSURL URLWithString:s];
    if (!url || !(url.fileURL || [url.scheme.lowercaseString isEqual:@"https"])) return 0;
    NbVideo *v = [NbVideo new];
    v.app = (__bridge NbAppContext *)(void *)(uintptr_t)app;
    v.remote = !url.fileURL;
    AVPlayerItem *item = [itemClass playerItemWithURL:url];
    if (!item) return 0;
    if (picture) {
      v.output = [[outputClass alloc] initWithOutputSettings:settings];
      if (!v.output) return 0;
      [item addOutput:v.output];
    }
    v.player = [playerClass playerWithPlayerItem:item];
    if (!v.player) return 0;
    [item addObserver:v forKeyPath:@"status" options:0 context:NULL];
    observe(v);
    return (int64_t)(uintptr_t)(__bridge_retained void *)v;
  }
}

int64_t nb_video_open(int64_t app, const unichar *src, int32_t length) {
  return openMedia(app, src, length, YES);
}

int64_t nb_track_open(int64_t app, const unichar *src, int32_t length) {
  return openMedia(app, src, length, NO);
}

void nb_video_control(int64_t h, int32_t play, double volume, double rate) {
  NbVideo *v = video(h);
  v.player.volume = (float)volume;
  v.playing = play != 0;
  if (play) v.player.rate = (float)rate;
  else [v.player pause];
}

void nb_video_seek(int64_t h, int32_t n, double t) {
  NbVideo *v = video(h);
  v.request = n;
  v.sought = v.retry = NO;
  observe(v);
  v.ended = NO;
  v.buffer = nil;
  // AVPlayer accepts a seek before opening the item and immediately reports
  // completion, although there is no decoded media at that time.
  v.deferred = v.player.currentItem.status != AVPlayerItemStatusReadyToPlay;
  v.target = t;
  if (v.deferred) return;
  CMTime target = {(int64_t)(MIN(t, 1e10) * 60000), 60000, kCMTimeFlags_Valid, 0};
  CMTime zero = {0, 1, kCMTimeFlags_Valid, 0};
  __weak NbVideo *weak = v;
  [v.player seekToTime:target toleranceBefore:zero toleranceAfter:zero completionHandler:^(BOOL ok) {
    dispatch_async(dispatch_get_main_queue(), ^{
      NbVideo *live = weak;
      if (!live || live.request != n) return;
      if (ok) live.sought = YES;
      else live.failed = YES;
      live.changed = YES;
      nb_apple_notify_surface_changed(live.app);
    });
  }];
}

// A null buffer can be decoder latency. Only a missing video track or an
// empty edit at this time proves that the seek has no picture to deliver.
static BOOL expectsPicture(AVPlayerItem *item, CMTime time) {
  double t = seconds(time);
  BOOL video = NO;
  for (AVPlayerItemTrack *part in item.tracks) {
    AVAssetTrack *track = part.assetTrack;
    if (!part.enabled || ![track.mediaType isEqual:@"vide"]) continue;
    video = YES;
    CMTimeRange r = track.timeRange;
    double start = seconds(r.start);
    if (CMTIME_IS_NUMERIC(r.duration) &&
        (t < start || t >= start + seconds(r.duration))) continue;
    BOOL gap = NO;
    for (AVAssetTrackSegment *segment in track.segments) {
      if (!segment.empty) continue;
      CMTimeRange target = segment.timeMapping.target;
      double begin = seconds(target.start);
      if (t >= begin && t < begin + seconds(target.duration)) { gap = YES; break; }
    }
    if (!gap) return YES;
  }
  // Some streaming assets expose the display size before the track metadata.
  return !video && item.presentationSize.width > 0;
}

static void retryPicture(NbVideo *v) {
  if (v.retry) return;
  v.retry = YES;
  int32_t n = v.request;
  __weak NbVideo *weak = v;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    NbVideo *live = weak;
    if (!live || live.request != n || !live.retry || !live.sought) return;
    live.retry = NO;
    live.changed = YES;
    nb_apple_notify_surface_changed(live.app);
  });
}

int32_t nb_video_sample(int64_t h, double *out) {
  @autoreleasepool {
    NbVideo *v = video(h);
    v.changed = NO;
    AVPlayerItem *item = v.player.currentItem;
    if (v.failed || item.status == AVPlayerItemStatusFailed || v.player.status == AVPlayerStatusFailed) {
      NSError *error = item.error ?: v.player.error;
      NSURL *url = [(AVURLAsset *)item.asset URL];
      if (!v.remote && ![NSFileManager.defaultManager fileExistsAtPath:url.path]) return 5;
      if (error.code == AVErrorDecoderNotFound) return 3;
      if (error.code == AVErrorFileFormatNotRecognized || error.code == AVErrorFileFailedToParse) return 1;
      return v.remote ? 2 : 1;
    }
    if (v.deferred && item.status == AVPlayerItemStatusReadyToPlay) nb_video_seek(h, v.request, v.target);
    CMTime time = item.currentTime;
    double duration = seconds(item.duration);
    out[2] = seconds(time);
    out[3] = duration;
    out[4] = v.completed;
    out[6] = v.playing && (item.status != AVPlayerItemStatusReadyToPlay ||
                          v.player.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
    if (v.remote && (out[6] || item.status == AVPlayerItemStatusUnknown ||
                     item.playbackBufferEmpty)) out[6] = 2;
    out[7] = v.ended || (duration > 0 && out[2] >= duration);
    out[0] = out[1] = out[5] = 0;
    if ((!v.sought && v.request != v.completed) || item.status != AVPlayerItemStatusReadyToPlay) return 0;
    if (!v.output) {
      if (v.sought) {
        v.sought = NO;
        out[4] = v.completed = v.request;
      }
      return 0;
    }
    // The duration itself may already be beyond the last sample.
    if (out[7] && time.value > 0) time.value--;
    BOOL sought = v.sought;
    if (sought || [v.output hasNewPixelBufferForItemTime:time]) {
      CVPixelBufferRef px = [v.output copyPixelBufferForItemTime:time itemTimeForDisplay:NULL];
      if (px) v.buffer = CFBridgingRelease(px);
    }
    if (sought) {
      if (!v.buffer && expectsPicture(item, time)) {
        retryPicture(v);
        return 0;
      }
      v.sought = v.retry = NO;
      out[4] = v.completed = v.request;
    }
    if (v.buffer) {
      CVPixelBufferRef px = (__bridge CVPixelBufferRef)v.buffer;
      CGSize size = item.presentationSize;
      out[0] = size.width > 0 ? round(size.width) : widthOf(px);
      out[1] = size.height > 0 ? round(size.height) : heightOf(px);
      v.transform = CGAffineTransformIdentity;
      for (AVPlayerItemTrack *track in item.tracks) {
        if (track.enabled && [track.assetTrack.mediaType isEqual:@"vide"]) {
          v.transform = track.assetTrack.preferredTransform;
          break;
        }
      }
      out[5] = 1;
    } else if (item.presentationSize.width > 0) {
      out[0] = item.presentationSize.width;
      out[1] = item.presentationSize.height;
      if (sought) v.shown = NO;
      if (v.shown) out[5] = 2;
    }
    return 0;
  }
}

// Render only non-square pixels and transformed tracks through Core Image.
// Shared surface slots are blit destinations, not render targets.
static id<MTLTexture> displayTexture(NbVideo *v, id<MTLTexture> src, id<MTLTexture> dst,
                                     id<MTLCommandBuffer> cb) {
  CGAffineTransform t = v.transform;
  if (src.width == dst.width && src.height == dst.height && CGAffineTransformIsIdentity(t)) return src;
  if (!v.context) {
    void *ci = dlopen("/System/Library/Frameworks/CoreImage.framework/CoreImage", RTLD_NOW);
    NSString *working = ci ? videoKey(ci, "kCIContextWorkingColorSpace") : nil;
    if (!working) return nil;
    // AVFoundation has already converted into display RGB. Transform only the geometry.
    v.context = [NSClassFromString(@"CIContext") contextWithMTLDevice:dst.device
                                                            options:@{working: NSNull.null}];
  }
  if (!v.oriented || v.oriented.width != dst.width || v.oriented.height != dst.height) {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:dst.width height:dst.height mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
    v.oriented = [dst.device newTextureWithDescriptor:desc];
  }
  id<MTLTexture> raw = [src newTextureViewWithPixelFormat:MTLPixelFormatBGRA8Unorm];
  if (!raw) return nil;
  CIImage *image = [NSClassFromString(@"CIImage") imageWithMTLTexture:raw options:nil];
  if (!image || !v.context || !v.oriented) return nil;
  image = [image imageByApplyingTransform:t];
  CGRect rect = image.extent;
  if (CGRectIsEmpty(rect)) return nil;
  image = [image imageByApplyingTransform:CGAffineTransformMakeTranslation(-rect.origin.x, -rect.origin.y)];
  image = [image imageByApplyingTransform:CGAffineTransformMakeScale(dst.width / rect.size.width,
                                                                     dst.height / rect.size.height)];
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  [v.context render:image toMTLTexture:v.oriented commandBuffer:cb bounds:image.extent colorSpace:rgb];
  CGColorSpaceRelease(rgb);
  return [v.oriented newTextureViewWithPixelFormat:dst.pixelFormat];
}

#include "../../common/nb_frames.inc"

static void wake_frames(NbFrames *f) {
  nb_apple_notify_surface_changed((__bridge NbAppContext *)(void *)(uintptr_t)f->app);
}

static void finish_frame(NbLease lease, int status) {
  CFRelease(lease.object);
  lease.done(lease.ctx, status);
}

static int import_frame(NbFrames *f, int kind, void *object, void **out) {
  if (!loadVideo()) return NB_FRAME_FORMAT;
  CFTypeID (*type)(void) = dlsym(RTLD_DEFAULT, kind == NB_FRAME_CV ?
      "CVPixelBufferGetTypeID" : "IOSurfaceGetTypeID");
  if (!type || CFGetTypeID(object) != type()) return NB_FRAME_FORMAT;
  IOSurfaceRef io = kind == NB_FRAME_CV ? surfaceOf(object) : kind == NB_FRAME_IO ? object : NULL;
  if (!io) return NB_FRAME_FORMAT;
  size_t (*width)(IOSurfaceRef) = dlsym(RTLD_DEFAULT, "IOSurfaceGetWidth");
  size_t (*height)(IOSurfaceRef) = dlsym(RTLD_DEFAULT, "IOSurfaceGetHeight");
  uint32_t (*format)(IOSurfaceRef) = dlsym(RTLD_DEFAULT, "IOSurfaceGetPixelFormat");
  if (!format || !width || !height || format(io) != kCVPixelFormatType_32BGRA) return NB_FRAME_FORMAT;
  if (width(io) != (size_t)f->w || height(io) != (size_t)f->h) return NB_FRAME_SIZE;
  *out = (void *)CFRetain(object);
  return NB_FRAME_OK;
}

static int blit_frame(NbAppContext *app, NbVideo *v, id held, IOSurfaceRef io,
                      size_t width, size_t height, uint32_t sid, uint32_t gen, NbLease *lease) {
  @autoreleasepool {
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
        width:width height:height mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    id<MTLTexture> src = io ? [app.device newTextureWithDescriptor:desc iosurface:io plane:0] : nil;
    if (!src) {
      v.failed = YES;
      return -1;
    }
    int32_t ok = nb_apple_write_gpu((int64_t)(uintptr_t)(__bridge void *)app,
        sid, gen, NB_SURFACE_STORAGE_SHARED, ^BOOL(id<MTLCommandBuffer> cb, id<MTLTexture> dst) {
          id<MTLTexture> display = v ? displayTexture(v, src, dst, cb) : src;
          if (!display) { v.failed = YES; return NO; }
          id<MTLBlitCommandEncoder> enc = [cb blitCommandEncoder];
          if (!enc) return NO;
          [enc copyFromTexture:display toTexture:dst];
          [enc endEncoding];
          if (lease) {
            NbLease taken = *lease;
            lease->object = NULL;
            [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
              finish_frame(taken, done.error ? NB_FRAME_LOST : NB_FRAME_OK);
            }];
          } else {
            [cb addCompletedHandler:^(__unused id<MTLCommandBuffer> done) { (void)held; }];
          }
          return YES;
        });
    return ok;
  }
}

static int place_frame(NbFrames *f, NbLease *lease, uint32_t sid, uint32_t gen) {
  return blit_frame((__bridge NbAppContext *)(void *)(uintptr_t)f->app, nil, nil,
                    lease->kind == NB_FRAME_CV ? surfaceOf(lease->object) : lease->object,
                    f->w, f->h, sid, gen, lease);
}

int32_t nb_video_place(int64_t h, uint32_t sid, uint32_t gen) {
  NbVideo *v = video(h);
  id held = v.buffer;
  CVPixelBufferRef px = (__bridge CVPixelBufferRef)held;
  if (!held || !v.app || blit_frame(v.app, v, held, surfaceOf(px), widthOf(px), heightOf(px),
                                     sid, gen, NULL) != 1) return 0;
  v.buffer = nil;
  v.shown = YES;
  return 1;
}

void nb_video_close(int64_t h) {
  @autoreleasepool {
    NbVideo *v = CFBridgingRelease((void *)(uintptr_t)h);
    v.app = nil;
    [NSNotificationCenter.defaultCenter removeObserver:v.observer];
    [v.player pause];
    [v.player.currentItem removeObserver:v forKeyPath:@"status"];
    [v.player.currentItem cancelPendingSeeks];
    [v.player replaceCurrentItemWithPlayerItem:nil];
    v.buffer = nil;
  }
}
