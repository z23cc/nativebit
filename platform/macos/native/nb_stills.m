#import "nb_internal.h"
#import <AVFoundation/AVFoundation.h>
#include <dlfcn.h>

// One time is asked for after another. The generator answers on a queue of its own, and `done` is
// written last, so everything the answer holds belongs to the reader from then on.
@interface NbStills : NSObject {
 @public
  uint8_t *_rows;
  int32_t _error;
  double _out[4];
  int32_t _side;
  BOOL _exact, _closed;
}
@property(nonatomic, strong) AVURLAsset *asset;
@property(nonatomic, strong) AVAssetImageGenerator *maker;
@property(atomic) BOOL done;
@end
@implementation NbStills
- (void)dealloc {
  free(_rows);
}
@end

static NbStills *stills(int64_t h) {
  return (__bridge NbStills *)(void *)(uintptr_t)h;
}

static double stillSeconds(CMTime t) {
  return CMTIME_IS_NUMERIC(t) && t.timescale > 0 ? (double)t.value / t.timescale : 0;
}

static int32_t stillError(NSError *error) {
  if ([error.domain isEqual:NSURLErrorDomain]) return error.code == NSURLErrorFileDoesNotExist ? 5 : 2;
  if (error.code == AVErrorDecoderNotFound || error.code == AVErrorDecoderTemporarilyUnavailable) return 3;
  return error.code == AVErrorFileFormatNotRecognized ? 1 : 5;
}

int64_t nb_stills_open(int64_t app, const unichar *src, int32_t length, int32_t side, int32_t exact) {
  (void)app;
  @autoreleasepool {
    // Loaded late, as the player is, so that an app without it links no media framework.
    if (length <= 0 ||
        !dlopen("/System/Library/Frameworks/AVFoundation.framework/AVFoundation", RTLD_NOW)) return 0;
    NSString *s = [[NSString alloc] initWithCharacters:src length:(NSUInteger)length];
    NSURL *url = [s hasPrefix:@"/"] ? [NSURL fileURLWithPath:s] : [NSURL URLWithString:s];
    if (!url || !(url.fileURL || [url.scheme.lowercaseString isEqual:@"https"])) return 0;
    NbStills *v = [NbStills new];
    v.asset = [NSClassFromString(@"AVURLAsset") URLAssetWithURL:url options:nil];
    v.maker = [[NSClassFromString(@"AVAssetImageGenerator") alloc] initWithAsset:v.asset];
    if (!v.maker) return 0;
    v.maker.appliesPreferredTrackTransform = YES;
    v->_side = side;
    v->_exact = exact != 0;
    return (int64_t)(uintptr_t)(__bridge_retained void *)v;
  }
}

static void answer(NbStills *v, CGImageRef image, CMTime at, NSError *error) {
  v->_rows = image ? nb_apple_image_rows(image, (size_t)v->_out[0], (size_t)v->_out[1], YES) : NULL;
  v->_error = v->_rows ? 0 : stillError(error);
  v->_out[2] = stillSeconds(at);
  v.done = YES;
}

// The system's own limit for the size does not hold for a very small one.
static CGSize fitted(AVAssetTrack *track, int32_t side) {
  const CGSize full = CGSizeApplyAffineTransform(track.naturalSize, track.preferredTransform);
  const double w = fabs(full.width), h = fabs(full.height), scale = MIN(1, side / MAX(1, MAX(w, h)));
  return CGSizeMake(MAX(1, round(w * scale)), MAX(1, round(h * scale)));
}

void nb_stills_ask(int64_t h, double t) {
  NbStills *v = stills(h);
  free(v->_rows);
  v->_rows = NULL;
  v.done = NO;
  [v.asset loadValuesAsynchronouslyForKeys:@[@"duration", @"tracks"] completionHandler:^{
    NSError *error = nil;
    const BOOL loaded = [v.asset statusOfValueForKey:@"tracks" error:&error] == AVKeyValueStatusLoaded;
    AVAssetTrack *track = nil;
    for (AVAssetTrack *part in loaded ? v.asset.tracks : @[]) {
      if ([part.mediaType isEqual:@"vide"]) track = part;
    }
    if (!track) {
      v->_error = loaded ? 1 : stillError(error);
      v.done = YES;
      return;
    }
    v->_out[3] = stillSeconds(v.asset.duration);
    // The sound can go on after the last picture.
    const CMTimeRange shown = track.timeRange;
    const double end = stillSeconds(shown.start) + stillSeconds(shown.duration);
    CMTime at = {(int64_t)(MIN(t, end) * 60000), 60000, kCMTimeFlags_Valid, 0};
    const CMTime zero = {0, 1, kCMTimeFlags_Valid, 0};
    const CMTime any = {0, 0, kCMTimeFlags_Valid | kCMTimeFlags_PositiveInfinity, 0};
    const CGSize size = fitted(track, v->_side);
    v->_out[0] = size.width;
    v->_out[1] = size.height;
    @synchronized(v) {
      if (v->_closed) return;
      v.maker.maximumSize = size;
      v.maker.requestedTimeToleranceBefore = v.maker.requestedTimeToleranceAfter =
          v->_exact || t >= end ? zero : any;
      [v.maker generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:at]]
          completionHandler:^(CMTime asked, CGImageRef image, CMTime actual,
                              AVAssetImageGeneratorResult result, NSError *failure) {
            (void)asked; (void)result;
            answer(v, image, actual, failure);
          }];
    }
  }];
}

int32_t nb_stills_poll(int64_t h, double *out) {
  NbStills *v = stills(h);
  if (!v.done) return -1;
  memcpy(out, v->_out, sizeof(v->_out));
  return v->_error;
}

void nb_stills_copy(int64_t h, uint8_t *out) {
  NbStills *v = stills(h);
  memcpy(out, v->_rows, (size_t)(v->_out[0] * v->_out[1]) * 4);
}

void nb_stills_close(int64_t h) {
  NbStills *v = CFBridgingRelease((void *)(uintptr_t)h);
  [v.asset cancelLoading];
  @synchronized(v) {
    v->_closed = YES;
    [v.maker cancelAllCGImageGeneration];
  }
}
