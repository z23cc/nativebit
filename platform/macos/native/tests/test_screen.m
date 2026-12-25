#import "../nb_screen.m"
#include <assert.h>

static int leases, offers;
void nb_apple_notify_surface_changed(NbAppContext *app) { (void)app; }
void nb_frames_retain(int64_t f) { assert(f); ++leases; }
void nb_frames_release(int64_t f) { assert(f); --leases; }
int32_t nb_frames_offer(int64_t f, uint64_t seq, int32_t kind, void *obj, NbFrameDone done, void *ctx) {
  assert(f && seq && kind == NB_FRAME_CV && obj);
  ++offers;
  done(ctx, 0);
  return NB_FRAME_OK;
}

@interface FakeStream : NSObject
@property(nonatomic) BOOL stopped;
@end
@implementation FakeStream
- (void)stopCaptureWithCompletionHandler:(void (^)(NSError *))completion {
  assert(!completion);
  self.stopped = YES;
}
@end

static void frame(NbCapture *c, int w) {
  CVPixelBufferRef px = NULL;
  NSDictionary *attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
  assert(!CVPixelBufferCreate(NULL, w, 4, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)attrs, &px));
  [c accept:px];
  CVPixelBufferRelease(px);
}
int main(void) {
  @autoreleasepool {
    if (@available(macOS 14.0, *)) {
      assert(CGSizeEqualToSize(fit(CGSizeMake(20, 40), 2, 32), CGSizeMake(16, 32)));
      NbScreen *c = [NbScreen new];
      FakeStream *stream = [FakeStream new];
      c.stream = (id)stream;
      [c report:2];
      frame(c, 8);
      assert([c read:-1] && [c read:0] == 3 && [c read:1] == 8 && !offers);
      [c attach:1];
      assert(leases == 1 && offers == 1);
      frame(c, 6);
      assert(!leases && [c read:1] == 6);
      [c attach:2];
      assert(offers == 2);
      [c fail:[NSError errorWithDomain:@"fake" code:SCStreamErrorUserStopped userInfo:nil]];
      assert(stream.stopped && !leases && [c read:0] == 4);
      [c fail:[NSError errorWithDomain:@"fake" code:SCStreamErrorUserDeclined userInfo:nil]];
      assert([c read:0] == 6);
    }
  }
  puts("SCREEN_FAKE_PASS");
}
