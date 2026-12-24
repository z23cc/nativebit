#import "nb_internal.h"
#import <AVFoundation/AVFoundation.h>
#include <dlfcn.h>

// Resolve even the CoreVideo keys lazily. Linking the host archive without the
// player must require neither the decoder nor its dependent frameworks.
static Class playerClass, itemClass, outputClass;
static CFStringRef formatKey, metalKey, ioKey;
static IOSurfaceRef (*surfaceOf)(CVPixelBufferRef);
static size_t (*widthOf)(CVPixelBufferRef), (*heightOf)(CVPixelBufferRef);

static BOOL loadVideo(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    if (!dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW)) return;
    void *cv = dlopen("/System/Library/Frameworks/CoreVideo.framework/CoreVideo", RTLD_NOW);
    if (!cv) return;
    CFStringRef *format = dlsym(cv, "kCVPixelBufferPixelFormatTypeKey");
    CFStringRef *metal = dlsym(cv, "kCVPixelBufferMetalCompatibilityKey");
    CFStringRef *io = dlsym(cv, "kCVPixelBufferIOSurfacePropertiesKey");
    if (!format || !metal || !io) return;
    formatKey = *format;
    metalKey = *metal;
    ioKey = *io;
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
@property(nonatomic) BOOL deferred;
@property(nonatomic) double target;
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

int32_t nb_video_changed(int64_t h, int32_t delay) { (void)delay; return video(h).changed; }

int64_t nb_video_open(int64_t app, const unichar *src, int32_t length) {
  @autoreleasepool {
    if (!app || length <= 0 || !loadVideo()) return 0;
    NSString *s = [[NSString alloc] initWithCharacters:src length:(NSUInteger)length];
    NSURL *url = [s hasPrefix:@"/"] ? [NSURL fileURLWithPath:s] : [NSURL URLWithString:s];
    if (!url.scheme) url = [NSURL fileURLWithPath:s];
    if (!url || !(url.fileURL || [url.scheme.lowercaseString isEqual:@"https"])) return 0;
    NbVideo *v = [NbVideo new];
    v.app = (__bridge NbAppContext *)(void *)(uintptr_t)app;
    v.remote = !url.fileURL;
    AVPlayerItem *item = [itemClass playerItemWithURL:url];
    v.output = [[outputClass alloc] initWithPixelBufferAttributes:@{
      (__bridge NSString *)formatKey: @(kCVPixelFormatType_32BGRA),
      (__bridge NSString *)metalKey: @YES, (__bridge NSString *)ioKey: @{}
    }];
    if (!item || !v.output) return 0;
    [item addOutput:v.output];
    v.player = [playerClass playerWithPlayerItem:item];
    if (!v.player) return 0;
    [item addObserver:v forKeyPath:@"status" options:0 context:NULL];
    observe(v);
    return (int64_t)(uintptr_t)(__bridge_retained void *)v;
  }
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
      if (ok) { live.completed = n; live.sought = YES; }
      else live.failed = YES;
      live.changed = YES;
      nb_apple_notify_surface_changed(live.app);
    });
  }];
}

int32_t nb_video_sample(int64_t h, double *out) {
  @autoreleasepool {
    NbVideo *v = video(h);
    v.changed = NO;
    AVPlayerItem *item = v.player.currentItem;
    if (v.failed || item.status == AVPlayerItemStatusFailed || v.player.status == AVPlayerStatusFailed) {
      NSError *error = item.error ?: v.player.error;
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
    if (v.request != v.completed || item.status != AVPlayerItemStatusReadyToPlay) return 0;
    // The duration itself may already be beyond the last sample.
    if (out[7] && time.value > 0) time.value--;
    BOOL sought = v.sought;
    if (sought || [v.output hasNewPixelBufferForItemTime:time]) {
      v.sought = NO;
      CVPixelBufferRef px = [v.output copyPixelBufferForItemTime:time itemTimeForDisplay:NULL];
      if (px) v.buffer = CFBridgingRelease(px);
    }
    if (v.buffer) {
      CVPixelBufferRef px = (__bridge CVPixelBufferRef)v.buffer;
      out[0] = widthOf(px);
      out[1] = heightOf(px);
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

int32_t nb_video_place(int64_t h, uint32_t sid, uint32_t gen) {
  @autoreleasepool {
    NbVideo *v = video(h);
    NbAppContext *app = v.app;
    id held = v.buffer;
    if (!held || !app) return 0;
    CVPixelBufferRef px = (__bridge CVPixelBufferRef)held;
    IOSurfaceRef io = surfaceOf(px);
    MTLTextureDescriptor *desc = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
        width:widthOf(px) height:heightOf(px) mipmapped:NO];
    desc.storageMode = MTLStorageModeShared;
    id<MTLTexture> src = io ? [app.device newTextureWithDescriptor:desc iosurface:io plane:0] : nil;
    if (!src) {
      v.failed = YES;
      return 0;
    }
    int32_t ok = nb_apple_write_gpu((int64_t)(uintptr_t)(__bridge void *)app,
        sid, gen, NB_SURFACE_STORAGE_SHARED, ^BOOL(id<MTLCommandBuffer> cb, id<MTLTexture> dst) {
          if (src.width != dst.width || src.height != dst.height) return NO;
          id<MTLBlitCommandEncoder> enc = [cb blitCommandEncoder];
          if (!enc) return NO;
          [enc copyFromTexture:src toTexture:dst];
          [enc endEncoding];
          [cb addCompletedHandler:^(__unused id<MTLCommandBuffer> done) { (void)held; }];
          return YES;
        });
    if (ok) { v.buffer = nil; v.shown = YES; }
    return ok;
  }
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
