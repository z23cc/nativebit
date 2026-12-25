#import "../nb_internal.h"
#include "../../../common/tests/video_pixels.h"
#include "../../../common/nb_frames.h"
#import "../nb_camera.m"
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>

int64_t nb_video_open(int64_t, const unichar *, int32_t);
void nb_video_control(int64_t, int32_t, double, double);
void nb_video_seek(int64_t, int32_t, double);
int32_t nb_video_sample(int64_t, double *);
int32_t nb_video_place(int64_t, uint32_t, uint32_t);
int32_t nb_video_changed(int64_t, int32_t);
void nb_video_close(int64_t);

static double out[8];
#define CHECK(expr) do { if (!(expr)) { \
  fprintf(stderr, "AVPLAYER_FAIL line=%d %s out=[", __LINE__, #expr); \
  for (int k = 0; k < 8; ++k) fprintf(stderr, "%s%.8g", k ? ", " : "", out[k]); \
  fprintf(stderr, "]\n"); abort(); \
} } while (0)

// The video service of a virtual Mac can hang: a seek has gone without an answer for 30 s. Such a
// wait ends with a status of its own, and build_macos_host.sh tries once more in a new process. A
// wrong answer fails at once.
static void wait_for(int line, BOOL (^done)(void)) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:30];
  while (!done()) {
    if (end.timeIntervalSinceNow < 0) {
      fprintf(stderr, "AVPLAYER_NO_ANSWER line=%d\n", line);
      exit(75);
    }
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  }
}
#define WAIT_FOR(expr) wait_for(__LINE__, ^BOOL { return (expr); })

static BOOL sampled(int64_t h) {
  if (!nb_video_changed(h, 10000)) return NO;
  CHECK(!nb_video_sample(h, out));
  return YES;
}

// Simulate the VM decoder returning no pixels after the time jump. Nothing in
// the production player knows about the test or changes its scheduling for it.
@interface DelayedOutput : NSObject
@property(nonatomic, strong) AVPlayerItemVideoOutput *real;
@property(nonatomic) int remaining;
@end
@implementation DelayedOutput
- (BOOL)hasNewPixelBufferForItemTime:(CMTime)t {
  return [self.real hasNewPixelBufferForItemTime:t];
}
- (CVPixelBufferRef)copyPixelBufferForItemTime:(CMTime)t itemTimeForDisplay:(CMTime *)display {
  if (self.remaining) { self.remaining--; return NULL; }
  return [self.real copyPixelBufferForItemTime:t itemTimeForDisplay:display];
}
@end

static void fixture(int64_t app, NSString *path, double t, int w, int height, const int samples[][5]) {
  unichar raw[1024];
  CHECK(path.length <= 1024);
  [path getCharacters:raw range:NSMakeRange(0, path.length)];
  int64_t h = nb_video_open(app, raw, (int32_t)path.length);
  CHECK(h);
  nb_video_control(h, 0, 0, 1);
  nb_video_seek(h, 1, t);
  memset(out, 0, sizeof(out));
  WAIT_FOR(sampled(h) && out[4]);
  fprintf(stderr, "%s: %.0fx%.0f picture=%.0f\n", path.lastPathComponent.UTF8String, out[0], out[1], out[5]);
  CHECK(out[4] == 1);
  if (w) {
    CHECK(out[5] == 1 && out[0] == w && out[1] == height);
    uint32_t s[2];
    CHECK(nb_host_surface_create(app, w, height, NB_SURFACE_STORAGE_SHARED, s));
    CHECK(nb_video_place(h, s[0], s[1]));
    CHECK(check_video_pixels(app, s, samples, 2));
    nb_host_surface_destroy(app, s[0], s[1]);
  } else CHECK(!out[5]);
  nb_video_close(h);
}

int64_t nb_stills_open(int64_t, const unichar *, int32_t, int32_t, int32_t);
void nb_stills_ask(int64_t, double);
int32_t nb_stills_poll(int64_t, double *);
void nb_stills_copy(int64_t, uint8_t *);
void nb_stills_close(int64_t);

static int still(int64_t h, double t) {
  __block int error = -1;
  nb_stills_ask(h, t);
  WAIT_FOR((error = nb_stills_poll(h, out)) >= 0);
  return error;
}

static int64_t openStills(NSString *name, int32_t side, int32_t exact) {
  unichar raw[1024];
  NSString *path = [NSURL fileURLWithPath:name].path;
  CHECK(path.length <= 1000);
  [path getCharacters:raw range:NSMakeRange(0, path.length)];
  const int64_t h = nb_stills_open(0, raw, (int32_t)path.length, side, exact);
  CHECK(h);
  return h;
}

// Stands in for the asset and the generator of a reader.
@interface LateVideo : NSObject
@property(nonatomic, copy) void (^loaded)(void);
@property(nonatomic) int generated;
@end
@implementation LateVideo
- (void)loadValuesAsynchronouslyForKeys:(NSArray *)keys completionHandler:(void (^)(void))done {
  (void)keys;
  self.loaded = done;
}
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)error {
  (void)key; (void)error;
  return AVKeyValueStatusLoaded;
}
- (NSArray *)tracks { return @[self]; }
- (NSString *)mediaType { return @"vide"; }
- (CMTimeRange)timeRange { return CMTimeRangeMake(kCMTimeZero, CMTimeMake(1, 1)); }
- (CMTime)duration { return CMTimeMake(1, 1); }
- (CGSize)naturalSize { return CGSizeMake(8, 8); }
- (CGAffineTransform)preferredTransform { return CGAffineTransformIdentity; }
- (void)cancelLoading {}
- (void)cancelAllCGImageGeneration {}
- (void)setMaximumSize:(CGSize)size { (void)size; }
- (void)setRequestedTimeToleranceBefore:(CMTime)t { (void)t; }
- (void)setRequestedTimeToleranceAfter:(CMTime)t { (void)t; }
- (void)generateCGImagesAsynchronouslyForTimes:(NSArray *)times completionHandler:(id)done {
  (void)times; (void)done;
  self.generated++;
}
@end

// The clip is on its side, has pixels twice as wide as high and only its last picture is red. Its
// sound is a second longer.
static void stillEdges(void) {
  uint8_t dot[4 * 4 * 4];
  for (int32_t exact = 0; exact < 2; exact++) {
    for (int32_t side = 1; side < 3; side++) {
      int64_t h = openStills(@"tests/video/end.mp4", side, exact);
      for (int i = 0; i < 4; i++) {
        CHECK(!still(h, (double[]){1, 1.5, 99, 0}[i]) && out[0] == 1 && out[1] == side && out[3] > 1.9);
        nb_stills_copy(h, dot);
        CHECK(dot[i < 3 ? 2 : 0] > 200 && dot[i < 3 ? 0 : 2] < 60 && dot[3] == 255);
      }
      nb_stills_close(h);
      h = openStills(@"tests/video/end.mp4", 8192, exact);
      CHECK(!still(h, 1.5) && out[0] == 36 && out[1] == 128);
      nb_stills_close(h);
      h = openStills(@"apps/catalog/sunrise.mp4", side, exact);
      CHECK(!still(h, 99) && out[0] == side && out[1] == 1 && out[2] > 3.9);
      nb_stills_close(h);
    }
  }
  // Half of a red on black.
  int64_t h = openStills(@"tests/video/clear.mov", 2, 1);
  CHECK(!still(h, 0));
  nb_stills_copy(h, dot);
  CHECK(dot[2] > 80 && dot[2] < 200 && dot[0] < 40 && dot[3] == 255);
  nb_stills_close(h);
  for (int closed = 0; closed < 2; closed++) {
    h = openStills(@"tests/video/end.mp4", 2, 1);
    LateVideo *late = [LateVideo new];
    [(__bridge id)(void *)(uintptr_t)h setValue:late forKey:@"asset"];
    [(__bridge id)(void *)(uintptr_t)h setValue:late forKey:@"maker"];
    nb_stills_ask(h, 0);
    if (closed) nb_stills_close(h);
    late.loaded();
    CHECK(late.generated == !closed);
    if (!closed) nb_stills_close(h);
  }
}

static void stills(NSString *path) {
  stillEdges();
  unichar raw[1024];
  CHECK(path.length <= 1000);
  [path getCharacters:raw range:NSMakeRange(0, path.length)];
  static uint8_t bgra[320 * 180 * 4];
  int64_t h = nb_stills_open(0, raw, (int32_t)path.length, 8192, 1);
  CHECK(h && !still(h, 3.25) && fabs(out[2] - 3.25) < 0.05);
  CHECK(!still(h, 1) && out[0] == 320 && out[1] == 180 && fabs(out[2] - 1) < 0.05 && out[3] == 4);
  nb_stills_copy(h, bgra);
  const uint8_t *sun = bgra + (94 * 320 + 130) * 4;
  CHECK(sun[0] > 180 && sun[1] > 230 && sun[2] > 240 && sun[3] == 255);
  CHECK(!still(h, 99) && out[2] > 3.9);
  nb_stills_ask(h, 0);
  nb_stills_close(h);
  h = nb_stills_open(0, raw, (int32_t)path.length, 100, 0);
  CHECK(!still(h, 2) && out[0] == 100 && out[1] == 56);
  nb_stills_close(h);
  h = nb_stills_open(0, raw, (int32_t)path.length - 1, 100, 0);
  CHECK(still(h, 0) == 5);
  nb_stills_close(h);
}

@interface CameraWindow : NSObject
@property BOOL visible, miniaturized;
@property(nonatomic, weak) id selectedWindow;
@end
@implementation CameraWindow
- (id)tabGroup { return self; }
- (BOOL)isVisible { return _visible; }
- (BOOL)isMiniaturized { return _miniaturized; }
@end

typedef struct {
  dispatch_semaphore_t sem;
  int status;
} Completion;
static void returned(void *ctx, int status) {
  Completion *c = ctx;
  c->status = status;
  dispatch_semaphore_signal(c->sem);
}

static void external_frames(int64_t app) {
  CHECK(camera_error([NSError errorWithDomain:AVFoundationErrorDomain
      code:AVErrorDeviceInUseByAnotherApplication userInfo:nil]) == 8);
  CHECK(camera_error([NSError errorWithDomain:AVFoundationErrorDomain
      code:AVErrorDeviceWasDisconnected userInfo:nil]) == 7);
  CHECK(camera_error([NSError errorWithDomain:AVFoundationErrorDomain
      code:AVErrorUnknown userInfo:nil]) == 12);
  CHECK(camera_error([NSError errorWithDomain:NSCocoaErrorDomain
      code:AVErrorDeviceWasDisconnected userInfo:nil]) == 12);
  CHECK(camera_error(nil) == 12);
  CVPixelBufferRef px = NULL;
  NSDictionary *opts = @{(id)kCVPixelBufferIOSurfacePropertiesKey:@{},
                         (id)kCVPixelBufferMetalCompatibilityKey:@YES};
  CHECK(!CVPixelBufferCreate(NULL, 320, 180, kCVPixelFormatType_32BGRA,
                             (__bridge CFDictionaryRef)opts, &px));
  CHECK(!CVPixelBufferLockBaseAddress(px,0));
  for (int y=0;y<180;++y) {
    uint32_t *row = (uint32_t *)((uint8_t *)CVPixelBufferGetBaseAddress(px) +
                                 y * CVPixelBufferGetBytesPerRow(px));
    for (int x=0;x<320;++x) row[x] = y < 90 ? 0xffff0000 : 0xff0000ff;
  }
  CHECK(!CVPixelBufferUnlockBaseAddress(px,0));
  Completion c = { dispatch_semaphore_create(0), -1 };
  int64_t f = nb_frames_new(app, 321, 180);
  CHECK(nb_frames_offer(f, 1, NB_FRAME_CV, px, returned, &c) == NB_FRAME_SIZE);
  nb_frames_close(f);
  f = nb_frames_new(app, 320, 180);
  CHECK(!nb_frames_offer(f, 1, NB_FRAME_IO, CVPixelBufferGetIOSurface(px), returned, &c));
  CHECK(nb_frames_offer(f, 1, NB_FRAME_CV, px, returned, &c) == NB_FRAME_LATE);
  CHECK(!nb_frames_offer(f, 2, NB_FRAME_CV, px, returned, &c));
  CHECK(!dispatch_semaphore_wait(c.sem,DISPATCH_TIME_NOW) && c.status == NB_FRAME_DROPPED);
  uint32_t s[2];
  CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, s));
  CHECK(nb_frames_poll(f) && nb_frames_place(f,s[0],s[1]) && !nb_frames_poll(f));
  nb_frames_retain(f);
  nb_frames_close(f);
  CHECK(nb_frames_offer(f, 3, NB_FRAME_CV, px, returned, &c) == NB_FRAME_CLOSED);
  nb_frames_release(f);
  CHECK(!dispatch_semaphore_wait(c.sem,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC)));
  CHECK(c.status == NB_FRAME_OK && dispatch_semaphore_wait(c.sem,DISPATCH_TIME_NOW));
  const int samples[][5] = {{10,10,255,0,0},{300,150,0,0,255}};
  CHECK(check_video_pixels(app,s,samples,2));
  // Feed the delegate a real sample without creating a capture session or enumerating devices.
  NbCamera *cam = [NbCamera new];
  CameraWindow *win = [CameraWindow new];
  cam.window = (id)win;
  cam.hide = YES;
  CHECK(cam.isHidden);
  win.visible = YES;
  CHECK(!cam.isHidden);
  win.selectedWindow = cam;
  CHECK(cam.isHidden);
  win.selectedWindow = win;
  CHECK(!cam.isHidden);
  win.miniaturized = YES;
  CHECK(cam.isHidden);
  cam.hide = NO;
  CHECK(!cam.isHidden);
  cam.app = (__bridge NbAppContext *)(void *)(uintptr_t)app;
  cam.output = [AVCaptureVideoDataOutput new];
  CMVideoFormatDescriptionRef fmt = NULL;
  CHECK(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,px,&fmt));
  CMSampleBufferRef sample = NULL;
  CMSampleTimingInfo t = {CMTimeMake(1,30),kCMTimeZero,kCMTimeInvalid};
  CHECK(!CMSampleBufferCreateReadyWithImageBuffer(NULL,px,fmt,&t,&sample));
  [cam captureOutput:cam.output didOutputSampleBuffer:sample fromConnection:(id)cam];
  CHECK(cam.width == 320 && cam.height == 180 && cam.status == 3);
  int64_t ch = (int64_t)(uintptr_t)(__bridge void *)cam;
  f = nb_frames_new(app,320,180);
  nb_camera_attach(ch,f);
  [cam captureOutput:cam.output didOutputSampleBuffer:sample fromConnection:(id)cam];
  CFRelease(fmt);
  CFRelease(sample);
  CFRelease(px);
  nb_camera_stop(ch);
  CHECK(!cam.writer && nb_frames_place(f,s[0],s[1]));
  nb_frames_close(f);
  CHECK(check_video_pixels(app,s,samples,2));
  puts("MAC_FAKE_CAMERA_PASS");
  nb_host_surface_destroy(app,s[0],s[1]);
  puts("METAL_FRAMES_OK");
}

int main(void) {
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    CHECK(app);
    external_frames(app);
    NSString *path = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"apps/catalog/sunrise.mp4"];
    unichar raw[4096];
    CHECK(path.length + 10 <= 4096);
    [path getCharacters:raw range:NSMakeRange(0, path.length)];
    int64_t h = nb_video_open(app, raw, (int32_t)path.length);
    CHECK(h);
    uint32_t s[2];
    CHECK(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, s));
    nb_video_control(h, 1, 0.0, 1.0);
    memset(out, 0, sizeof(out));
    wait_for(__LINE__, ^BOOL { CHECK(!nb_video_sample(h, out)); return out[5] != 0; });
    CHECK(out[0] == 320 && out[1] == 180);
    CHECK(nb_video_place(h,s[0],s[1]));
    nb_video_control(h, 0, 0.0, 1.0);
    NSObject *ticket = (__bridge NSObject *)(void *)(uintptr_t)h;
    DelayedOutput *slow = [DelayedOutput new];
    slow.real = [ticket valueForKey:@"output"];
    slow.remaining = 3;
    [ticket setValue:slow forKey:@"output"];
    nb_video_seek(h, 1, 1.0);
    nb_video_seek(h, 2, 2.0);
    WAIT_FOR(sampled(h) && out[4]);
    CHECK(out[4] == 2 && out[5] == 1 && fabs(out[2] - 2.0) < 0.1);
    CHECK(slow.remaining == 0);
    CHECK(nb_video_place(h,s[0],s[1]));
    nb_video_close(h);
    h = nb_video_open(app, raw, (int32_t)path.length);
    CHECK(h);
    nb_video_control(h, 0, 0.0, 1.0);
    for (int n = 1; n <= 3; n++) {
      nb_video_seek(h, n, n < 3 ? 1.0 : 4.0);
      WAIT_FOR(sampled(h) && out[4] == n);
      CHECK(out[5] == 1 && out[7] == (n == 3));
      CHECK(nb_video_place(h,s[0],s[1]));
      if (n == 1) CHECK(video_pixels(app, s));
    }
    nb_video_close(h);
    nb_host_surface_destroy(app,s[0],s[1]);
    NSString *dir = NSProcessInfo.processInfo.environment[@"NB_VIDEO_FIXTURES"];
    if (dir) {
      const int portrait[][5] = {{30,30,249,2,251}, {290,150,252,1,0}};
      const int wide[][5] = {{30,150,254,0,0}, {290,30,0,255,255}};
      const int hdr[][5] = {{30,30,189,47,36}, {290,150,189,47,36}};
      fixture(app, [dir stringByAppendingPathComponent:@"audioonly.m4a"], 1, 0, 0, NULL);
      fixture(app, [dir stringByAppendingPathComponent:@"latevideo.mp4"], 0.5, 0, 0, NULL);
      fixture(app, [dir stringByAppendingPathComponent:@"shortvideo.mp4"], 4, 0, 0, NULL);
      fixture(app, [dir stringByAppendingPathComponent:@"rotated.mp4"], 0.5, 180, 320, portrait);
      fixture(app, [dir stringByAppendingPathComponent:@"anamorphic.mp4"], 0.5, 640, 180, wide);
      fixture(app, [dir stringByAppendingPathComponent:@"hlgc.mp4"], 0.5, 320, 180, hdr);
    }
    stills(path);
    NSString *missing = [path stringByAppendingPathExtension:@"missing"];
    [missing getCharacters:raw range:NSMakeRange(0, missing.length)];
    h = nb_video_open(app, raw, (int32_t)missing.length);
    CHECK(h);
    nb_video_seek(h, 1, 0.5);
    __block int error = nb_video_sample(h, out);
    WAIT_FOR(error || (nb_video_changed(h, 10000) && (error = nb_video_sample(h, out))));
    CHECK(error == 5);
    nb_video_close(h);
    nb_host_app_destroy(app);
    puts("AVPlayer offscreen frame and latest paused seek passed");
  }
}
