#import "../nb_internal.h"
#include "../../../common/tests/video_pixels.h"
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>

int64_t nb_video_open(int64_t, const unichar *, int32_t);
void nb_video_control(int64_t, int32_t, double, double);
void nb_video_seek(int64_t, int32_t, double);
int32_t nb_video_sample(int64_t, double *);
int32_t nb_video_place(int64_t, uint32_t, uint32_t);
int32_t nb_video_changed(int64_t, int32_t);
void nb_video_close(int64_t);

// Ticks of 10 ms. A loaded virtual Mac has taken more than 4 s for one seek.
enum { kTicks = 3000 };

static double out[8];
#define CHECK(expr) do { if (!(expr)) { \
  fprintf(stderr, "AVPLAYER_FAIL line=%d %s out=[", __LINE__, #expr); \
  for (int k = 0; k < 8; ++k) fprintf(stderr, "%s%.8g", k ? ", " : "", out[k]); \
  fprintf(stderr, "]\n"); abort(); \
} } while (0)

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
  for (int i = 0; i < kTicks && !out[4]; ++i) {
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    if (nb_video_changed(h, 10000)) CHECK(!nb_video_sample(h, out));
  }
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

int main(void) {
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    CHECK(app);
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
    for (int i = 0; i < kTicks && !out[5]; i++) {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      CHECK(!nb_video_sample(h,out));
    }
    CHECK(out[0] == 320 && out[1] == 180 && out[5]);
    CHECK(nb_video_place(h,s[0],s[1]));
    nb_video_control(h, 0, 0.0, 1.0);
    NSObject *ticket = (__bridge NSObject *)(void *)(uintptr_t)h;
    DelayedOutput *slow = [DelayedOutput new];
    slow.real = [ticket valueForKey:@"output"];
    slow.remaining = 3;
    [ticket setValue:slow forKey:@"output"];
    nb_video_seek(h, 1, 1.0);
    nb_video_seek(h, 2, 2.0);
    for (int i = 0; i < kTicks; i++) {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      if (!nb_video_changed(h, 10000)) continue;
      CHECK(!nb_video_sample(h,out));
      if (out[4] == 2) break;
    }
    CHECK(out[4] == 2 && out[5] == 1 && fabs(out[2] - 2.0) < 0.1);
    CHECK(slow.remaining == 0);
    CHECK(nb_video_place(h,s[0],s[1]));
    nb_video_close(h);
    h = nb_video_open(app, raw, (int32_t)path.length);
    CHECK(h);
    nb_video_control(h, 0, 0.0, 1.0);
    for (int n = 1; n <= 3; n++) {
      nb_video_seek(h, n, n < 3 ? 1.0 : 4.0);
      for (int i = 0; i < kTicks; i++) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if (!nb_video_changed(h, 10000)) continue;
        CHECK(!nb_video_sample(h,out));
        if (out[4] == n) break;
      }
      CHECK(out[4] == n && out[5] == 1 && out[7] == (n == 3));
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
    NSString *missing = [path stringByAppendingPathExtension:@"missing"];
    [missing getCharacters:raw range:NSMakeRange(0, missing.length)];
    h = nb_video_open(app, raw, (int32_t)missing.length);
    CHECK(h);
    nb_video_seek(h, 1, 0.5);
    int error = nb_video_sample(h, out);
    for (int i = 0; i < kTicks && !error; i++) {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      if (nb_video_changed(h, 10000)) error = nb_video_sample(h, out);
    }
    CHECK(error == 5);
    nb_video_close(h);
    nb_host_app_destroy(app);
    puts("AVPlayer offscreen frame and latest paused seek passed");
  }
}
