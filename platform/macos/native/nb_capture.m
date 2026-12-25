#import "nb_capture.h"

static void unpin(void *ctx, int32_t status) { (void)ctx; (void)status; }

@implementation NbCapture
- (void)report:(int)status {
  self.status = status;
  self.changed = YES;
  nb_apple_notify_surface_changed(self.app);
}
- (void)end:(int)status {
  [self attach:0];
  [self report:status];
}
- (int)read:(int)i {
  if (i < 0) return _changed;
  if (!i) _changed = NO;
  int fields[] = {_status, _width, _height, _fps};
  return fields[i];
}
- (void)attach:(int64_t)writer {
  if (_writer) nb_frames_release(_writer);
  _writer = writer;
  if (writer) nb_frames_retain(writer);
  id first = _pending;
  _pending = nil;
  if (first && writer) [self accept:(__bridge CVPixelBufferRef)first];
}
- (void)accept:(CVPixelBufferRef)px {
  if (!px || !CVPixelBufferGetIOSurface(px) || CVPixelBufferGetPixelFormatType(px) != kCVPixelFormatType_32BGRA) {
    [self end:9]; return;
  }
  int w = (int)CVPixelBufferGetWidth(px), h = (int)CVPixelBufferGetHeight(px);
  if (_status != 3 || w != _width || h != _height) {
    [self attach:0];
    _width = w; _height = h;
    [self report:3];
  }
  if (_writer) {
    int result = nb_frames_offer(_writer, ++_seq, NB_FRAME_CV, px, unpin, NULL);
    if (result == NB_FRAME_FORMAT || result == NB_FRAME_SIZE) [self end:9];
  } else {
    // A static desktop may deliver no further frames after attachment.
    self.pending = (__bridge id)px;
  }
}
@end
