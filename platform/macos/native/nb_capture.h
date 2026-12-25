#import "nb_internal.h"
@import CoreMedia;
@import CoreVideo;
#include "../../common/nb_frames.h"

// All frame callbacks and writer changes run on the main queue.
@interface NbCapture : NSObject
@property(nonatomic,weak) NbAppContext *app;
@property(nonatomic) BOOL changed;
@property(nonatomic) int status, width, height, fps;
@property(nonatomic) uint64_t seq;
@property(nonatomic) int64_t writer;
@property(nonatomic) id pending;
- (void)report:(int)status;
- (void)end:(int)status;
- (void)accept:(CVPixelBufferRef)px;
- (void)attach:(int64_t)writer;
- (int)read:(int)index;
@end
