#import "../nb_internal.h"
#include "../../../common/tests/video_pixels.h"
#include <assert.h>
#include <stdio.h>

int64_t nb_video_open(int64_t, const unichar *, int32_t);
void nb_video_control(int64_t, int32_t, double, double);
void nb_video_seek(int64_t, int32_t, double);
int32_t nb_video_sample(int64_t, double *);
int32_t nb_video_place(int64_t, uint32_t, uint32_t);
int32_t nb_video_changed(int64_t, int32_t);
void nb_video_close(int64_t);

int main(void) {
  @autoreleasepool {
    int64_t app = nb_host_app_create();
    assert(app);
    NSString *path = @"apps/catalog/sunrise.mp4";
    unichar raw[256];
    [path getCharacters:raw range:NSMakeRange(0, path.length)];
    int64_t h = nb_video_open(app, raw, (int32_t)path.length);
    assert(h);
    uint32_t s[2];
    assert(nb_host_surface_create(app, 320, 180, NB_SURFACE_STORAGE_SHARED, s));
    nb_video_control(h, 1, 0.0, 1.0);
    double out[8] = {};
    for (int i = 0; i < 400 && !out[5]; i++) {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      assert(!nb_video_sample(h,out));
    }
    assert(out[0] == 320 && out[1] == 180 && out[5]);
    assert(nb_video_place(h,s[0],s[1]));
    nb_video_control(h, 0, 0.0, 1.0);
    nb_video_seek(h, 1, 1.0);
    nb_video_seek(h, 2, 2.0);
    for (int i = 0; i < 400; i++) {
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
      assert(!nb_video_sample(h,out));
      if (out[4] == 2 && out[5]) break;
    }
    assert(out[4] == 2 && out[5] && fabs(out[2] - 2.0) < 0.1);
    assert(nb_video_place(h,s[0],s[1]));
    nb_video_close(h);
    h = nb_video_open(app, raw, (int32_t)path.length);
    assert(h);
    nb_video_control(h, 0, 0.0, 1.0);
    for (int n = 1; n <= 3; n++) {
      nb_video_seek(h, n, n < 3 ? 1.0 : 4.0);
      for (int i = 0; i < 400; i++) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        if (!nb_video_changed(h, 10000)) continue;
        assert(!nb_video_sample(h,out));
        if (out[4] == n) break;
      }
      assert(out[4] == n && out[5] == 1 && out[7] == (n == 3));
      assert(nb_video_place(h,s[0],s[1]));
      if (n == 1) assert(video_pixels(app, s));
    }
    nb_video_close(h);
    nb_host_surface_destroy(app,s[0],s[1]);
    nb_host_app_destroy(app);
    puts("AVPlayer offscreen frame and latest paused seek passed");
  }
}
