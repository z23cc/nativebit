#import "nb_capture.h"
@import AppKit;
@import ScreenCaptureKit;

static CGSize fit(CGSize size, CGFloat scale, int side) {
  if (!(size.width > 0 && size.height > 0 && scale > 0)) return CGSizeZero;
  scale = MIN(scale, side/MAX(size.width, size.height));
  return CGSizeMake(MAX(1, round(size.width*scale)), MAX(1, round(size.height*scale)));
}

API_AVAILABLE(macos(14.0))
@interface NbScreen : NbCapture <SCContentSharingPickerObserver, SCStreamDelegate, SCStreamOutput>
@property(nonatomic) SCContentSharingPicker *picker;
@property(nonatomic) SCStream *stream;
@property(nonatomic) SCStreamConfiguration *config;
@property(nonatomic) int side;
@property(nonatomic) BOOL cursor;
@property(nonatomic) NSSet *excluded;
- (void)pick;
@end

// New-stream callbacks have no identifier. Own the picker until stop, with
// a fresh observer for each selection so old completions cannot reopen it.
static __weak NbScreen *owner API_AVAILABLE(macos(14.0));

@implementation NbScreen
- (NSSet *)protectedWindows {
  NSMutableSet *ids = [NSMutableSet set];
  for (NSWindow *w in NSApp.windows)
    if (w.sharingType == NSWindowSharingNone) [ids addObject:@(w.windowNumber)];
  return ids;
}
- (void)end:(int)status {
  if (_picker) {
    [_picker removeObserver:self];
    _picker.active = NO;
    _picker = nil;
  }
  if (owner == self) owner = nil;
  SCStream *s = _stream;
  _stream = nil;
  [s stopCaptureWithCompletionHandler:nil];
  [super end:status];
}
- (void)pick {
  if (owner) { [self end:8]; return; }
  owner = self;
  [self report:1];
  self.excluded = [self protectedWindows];
  SCContentSharingPickerConfiguration *options = [SCContentSharingPickerConfiguration new];
  options.excludedWindowIDs = _excluded.allObjects;
  // The picker cannot mask individual windows inside a display stream.
  options.allowedPickerModes = SCContentSharingPickerModeSingleWindow |
      (_excluded.count ? 0 : SCContentSharingPickerModeSingleDisplay);
  options.allowsChangingSelectedContent = NO;
  self.picker = SCContentSharingPicker.sharedPicker;
  _picker.defaultConfiguration = options;
  [_picker addObserver:self];
  _picker.active = YES;
  [_picker present];
}
- (void)fail:(NSError *)error {
  int code = error.code == SCStreamErrorUserDeclined ? 6 :
      error.code == SCStreamErrorUserStopped || error.code == -3821 ? 4 :
      self.status == 3 ? 10 : 12;
  [self end:code];
}
- (void)contentSharingPickerStartDidFailWithError:(NSError *)error {
  dispatch_async(dispatch_get_main_queue(), ^{ if (self.picker && !self.stream) [self fail:error]; });
}
- (void)contentSharingPicker:(SCContentSharingPicker *)picker didCancelForStream:(SCStream *)stream {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self.picker == picker && !stream && !self.stream) [self end:6];
  });
}
- (void)contentSharingPicker:(SCContentSharingPicker *)picker didUpdateWithFilter:(SCContentFilter *)filter
                   forStream:(SCStream *)stream {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (self.picker != picker || stream || self.stream) return;
    [self begin:filter];
  });
}
- (void)begin:(SCContentFilter *)filter {
  if (![[self protectedWindows] isSubsetOfSet:_excluded] ||
      (_excluded.count && filter.style != SCShareableContentStyleWindow)) { [self end:6]; return; }
  CGSize size = fit(filter.contentRect.size, filter.pointPixelScale, self.side);
  if (!size.width) { [self end:7]; return; }
  [self report:2];
  SCStreamConfiguration *cfg = self.config = [SCStreamConfiguration new];
  cfg.width = size.width;
  cfg.height = size.height;
  cfg.minimumFrameInterval = CMTimeMake(1, self.fps);
  cfg.showsCursor = self.cursor;
  cfg.pixelFormat = kCVPixelFormatType_32BGRA;
  cfg.colorSpaceName = kCGColorSpaceSRGB;
  cfg.ignoreShadowsSingleWindow = YES;
  cfg.shouldBeOpaque = YES;
  SCStream *s = self.stream = [[SCStream alloc] initWithFilter:filter configuration:cfg delegate:self];
  NSError *error = nil;
  if (![s addStreamOutput:self type:SCStreamOutputTypeScreen sampleHandlerQueue:dispatch_get_main_queue() error:&error]) {
    [self fail:error]; return;
  }
  [s startCaptureWithCompletionHandler:^(NSError *err) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (s != self.stream) { if (!err) [s stopCaptureWithCompletionHandler:nil]; }
      else if (err) [self fail:err];
    });
  }];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (self.stream == s && self.status == 2) [self end:11];
  });
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (stream == self.stream) { self.stream = nil; [self fail:error]; }
  });
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
  if (stream != _stream || type != SCStreamOutputTypeScreen) return;
  if (![[self protectedWindows] isSubsetOfSet:_excluded]) { [self end:6]; return; }
  NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, false);
  NSDictionary *info = attachments.firstObject;
  SCFrameStatus status = [info[SCStreamFrameInfoStatus] integerValue];
  if (status == SCFrameStatusStopped) { [self end:4]; return; }
  if (status != SCFrameStatusComplete && status != SCFrameStatusStarted) return;
  CGRect rect;
  NSDictionary *bounds = info[SCStreamFrameInfoScreenRect];
  if (bounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &rect)) {
    CGSize next = fit(rect.size, [info[SCStreamFrameInfoScaleFactor] doubleValue], _side);
    if (next.width && (next.width != _config.width || next.height != _config.height)) {
      _config.width = next.width;
      _config.height = next.height;
      [stream updateConfiguration:_config completionHandler:^(NSError *error) {
        if (error) dispatch_async(dispatch_get_main_queue(), ^{ if (self.stream == stream) [self fail:error]; });
      }];
    }
  }
  if (CMSampleBufferGetImageBuffer(sample)) [self accept:CMSampleBufferGetImageBuffer(sample)];
}
@end

@interface NbScreenSlot : NSObject
@property(nonatomic) NbCapture *current;
@end
@implementation NbScreenSlot
@end

static NbScreenSlot *slot(int64_t handle) { return (__bridge NbScreenSlot *)(void *)(uintptr_t)handle; }
int64_t nb_screen_watch(int64_t app, uint32_t win) {
  (void)win;
  if (@available(macOS 14.0, *)) {
    NbScreenSlot *s = [NbScreenSlot new];
    s.current = [NbCapture new];
    s.current.app = (__bridge NbAppContext *)(void *)(uintptr_t)app;
    return (int64_t)(uintptr_t)CFBridgingRetain(s);
  }
  return 0;
}
void nb_screen_pick(int64_t handle, int side, int rate, int cursor) {
  if (@available(macOS 14.0, *)) {
    NbScreenSlot *s = slot(handle);
    [s.current end:4];
    NbScreen *next = [NbScreen new];
    next.app = s.current.app;
    next.side = side; next.fps = rate; next.cursor = cursor != 0;
    s.current = next;
    [next pick];
  }
}
int nb_screen_read(int64_t h, int i) { return [slot(h).current read:i]; }
void nb_screen_attach(int64_t h, int64_t f) { [slot(h).current attach:f]; }
void nb_screen_stop(int64_t h) { [slot(h).current end:4]; }
void nb_screen_close(int64_t h) {
  NbScreenSlot *s = CFBridgingRelease((void *)(uintptr_t)h);
  [s.current end:4];
  s.current.app = nil;
}
