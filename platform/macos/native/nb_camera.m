#import "nb_internal.h"
@import AVFoundation;
@import AppKit;
#include <dlfcn.h>
#include "../../common/nb_frames.h"

// The packer checks this section before strip. Only camera users pull in this object.
__attribute__((used, section("__DATA,__nbcamera"))) static const char cameraUsage = 1;

@interface NbCamera : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate>
@property(nonatomic,weak) NbAppContext *app;
@property(nonatomic,weak) NSWindow *window;
@property(nonatomic) NSArray<AVCaptureDevice *> *devices;
@property(nonatomic) AVCaptureSession *session;
@property(nonatomic) AVCaptureVideoDataOutput *output;
@property(nonatomic) NSTimer *timer;
@property(nonatomic) dispatch_queue_t queue;
@property(nonatomic) BOOL changed, hide;
@property(nonatomic) int status, width, height, fps;
@property(atomic) uint64_t turn;
@property(nonatomic) uint64_t seq;
@property(nonatomic) int64_t writer;
@property(nonatomic) NSString *selected;
@end

static NbCamera *camera(int64_t c) { return (__bridge NbCamera *)(void *)(uintptr_t)c; }
static void unpin(void *ctx, int32_t status) { (void)ctx; (void)status; }
static int camera_error(NSError *error) {
  if (![error.domain isEqualToString:AVFoundationErrorDomain]) return 12;
  if (error.code == AVErrorDeviceInUseByAnotherApplication) return 8;
  return error.code == AVErrorDeviceWasDisconnected ? 7 : 12;
}

@implementation NbCamera
- (void)report:(int)status {
  self.status = status;
  self.changed = YES;
  nb_apple_notify_surface_changed(self.app);
}
- (void)end:(int)status {
  self.turn += 1;
  [_timer invalidate];
  _timer = nil;
  AVCaptureSession *session = _session;
  _session = nil;
  _output = nil;
  _selected = nil;
  if (_writer) { nb_frames_release(_writer); _writer = 0; }
  if (session) dispatch_async(_queue, ^{ [session stopRunning]; });
  [self report:status];
}
- (BOOL)isHidden {
  NSWindow *w = _window;
  NSWindow *selected = w.tabGroup.selectedWindow;
  return _hide && (!w.visible || w.miniaturized || NSApp.hidden || (selected && selected != w));
}
- (void)refresh {
  NSMutableArray *types = [NSMutableArray arrayWithObject:AVCaptureDeviceTypeBuiltInWideAngleCamera];
  if (@available(macOS 14.0,*)) [types addObject:AVCaptureDeviceTypeExternal];
  else {
    CFStringRef *legacy = dlsym(RTLD_DEFAULT,"AVCaptureDeviceTypeExternalUnknown");
    if (legacy) [types addObject:(__bridge NSString *)*legacy];
  }
  self.devices = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:types
      mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified].devices;
  if (_selected && ![[_devices valueForKey:@"uniqueID"] containsObject:_selected]) [self end:7];
  else [self report:_status];
}
- (void)changedDevice:(NSNotification *)note {
  (void)note;
  dispatch_async(dispatch_get_main_queue(), ^{ if (self.app) [self refresh]; });
}
- (void)failed:(NSNotification *)note {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (note.object == self.session) [self end:camera_error(note.userInfo[AVCaptureSessionErrorKey])];
  });
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
  (void)connection;
  if (output != _output) return;
  CVPixelBufferRef px = CMSampleBufferGetImageBuffer(sample);
  if (!px || !CVPixelBufferGetIOSurface(px) || CVPixelBufferGetPixelFormatType(px) != kCVPixelFormatType_32BGRA) {
    [self end:9]; return;
  }
  int w = (int)CVPixelBufferGetWidth(px), h = (int)CVPixelBufferGetHeight(px);
  if (_status != 3 || w != _width || h != _height) {
    if (_writer) { nb_frames_release(_writer); _writer = 0; }
    _width = w; _height = h;
    [self report:3];
  }
  if (_writer) {
    int result = nb_frames_offer(_writer, ++_seq, NB_FRAME_CV, px, unpin, NULL);
    if (result == NB_FRAME_FORMAT || result == NB_FRAME_SIZE) [self end:9];
  }
}
- (void)start:(NSString *)uid width:(int)w height:(int)h rate:(int)rate {
  [self refresh];
  AVCaptureDevice *d = nil;
  for (AVCaptureDevice *item in _devices) {
    if (!uid.length || [item.uniqueID isEqual:uid]) { d = item; break; }
  }
  if (!d) { [self end:7]; return; }
  if (self.isHidden) { [self end:5]; return; }
  [self report:2];
  _selected = d.uniqueID;
  uint64_t turn = _turn;
  AVCaptureSession *session = _session = [AVCaptureSession new];
  AVCaptureVideoDataOutput *output = _output = [AVCaptureVideoDataOutput new];
  output.alwaysDiscardsLateVideoFrames = YES;
  output.videoSettings = @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                           (id)kCVPixelBufferIOSurfacePropertiesKey:@{},
                           (id)kCVPixelBufferMetalCompatibilityKey:@YES};
  [output setSampleBufferDelegate:self queue:dispatch_get_main_queue()];
  dispatch_async(_queue, ^{
    if (turn != self.turn) return;
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:d error:&error];
    if (!input || ![session canAddInput:input]) {
      int status = camera_error(error);
      dispatch_async(dispatch_get_main_queue(), ^{ if (turn == self.turn) [self end:status]; });
      return;
    }
    [session addInput:input];
    if (![session canAddOutput:output]) {
      dispatch_async(dispatch_get_main_queue(), ^{ if (turn == self.turn) [self end:9]; });
      return;
    }
    [session addOutput:output];
    double best = DBL_MAX;
    AVCaptureDeviceFormat *choice = nil;
    CMTime duration = kCMTimeInvalid;
    for (AVCaptureDeviceFormat *fmt in d.formats) {
      CMVideoDimensions size = CMVideoFormatDescriptionGetDimensions(fmt.formatDescription);
      for (AVFrameRateRange *range in fmt.videoSupportedFrameRateRanges) {
        double r = fmin(range.maxFrameRate, fmax(rate, range.minFrameRate));
        double score = abs(size.width-w) + abs(size.height-h) + fabs(r-rate)*10;
        if (score < best && r > 0) {
          best = score; choice = fmt;
          duration = CMTimeMaximum(range.minFrameDuration,
              CMTimeMinimum(range.maxFrameDuration,CMTimeMakeWithSeconds(1/r, 1000000)));
        }
      }
    }
    BOOL locked = choice && [d lockForConfiguration:nil];
    @try {
      if (locked) {
        d.activeFormat = choice;
        d.activeVideoMinFrameDuration = duration;
      }
      double actual = CMTimeGetSeconds(d.activeVideoMinFrameDuration);
      dispatch_async(dispatch_get_main_queue(), ^{
        if (turn == self.turn) self.fps = actual > 0 ? (int)round(1/actual) : 0;
      });
      // On macOS the session may otherwise reapply its preset at startup.
      if (turn == self.turn) [session startRunning];
    } @finally {
      if (locked) [d unlockForConfiguration];
    }
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,8*NSEC_PER_SEC),dispatch_get_main_queue(), ^{
    if (self.turn == turn && self.status == 2) [self end:11];
  });
}
@end

int64_t nb_camera_watch(int64_t app, uint32_t win) {
  NbCamera *c = [NbCamera new];
  c.app = (__bridge NbAppContext *)(void *)(uintptr_t)app;
  c.window = [(id)c.app.windows[@(win)] valueForKey:@"nsWindow"];
  if (!c.window) return 0;
  c.queue = dispatch_queue_create("nativebit.camera", DISPATCH_QUEUE_SERIAL);
  NSNotificationCenter *n = NSNotificationCenter.defaultCenter;
  for (NSString *name in @[AVCaptureDeviceWasConnectedNotification,AVCaptureDeviceWasDisconnectedNotification])
    [n addObserver:c selector:@selector(changedDevice:) name:name object:nil];
  [n addObserver:c selector:@selector(failed:) name:AVCaptureSessionRuntimeErrorNotification object:nil];
  [c refresh];
  return (int64_t)(uintptr_t)CFBridgingRetain(c);
}

void nb_camera_open(int64_t handle, const unichar *id16, int len, int w, int h, int rate, int hide) {
  NbCamera *c = camera(handle);
  [c end:1];
  c.hide = hide != 0;
  if (c.isHidden) { [c end:5]; return; }
  NSString *usage = [NSBundle.mainBundle objectForInfoDictionaryKey:@"NSCameraUsageDescription"];
  if (![usage isKindOfClass:NSString.class] ||
      ![usage stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
    [c end:13]; return;
  }
  NSString *uid = [NSString stringWithCharacters:id16 length:len];
  uint64_t turn = c.turn;
  if (hide) {
    c.timer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
      if (c.turn != turn) [timer invalidate];
      else if (c.isHidden) [c end:5];
    }];
  }
  [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL allowed) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (turn != c.turn) return;
      if (allowed) [c start:uid width:w height:h rate:rate];
      else [c end:6];
    });
  }];
}

int nb_camera_read(int64_t h, int i) {
  NbCamera *c = camera(h);
  if (i < 0) return c.changed;
  if (!i) c.changed = NO;
  int fields[] = {c.status, c.width, c.height, c.fps, (int)c.devices.count};
  return fields[i];
}
int nb_camera_text(int64_t h, int i, void *buf, int cap) {
  AVCaptureDevice *d = camera(h).devices[i/2];
  NSData *data = [(i%2 ? d.localizedName : d.uniqueID) dataUsingEncoding:NSUTF8StringEncoding];
  if (buf && cap >= (int)data.length) [data getBytes:buf length:data.length];
  return (int)data.length;
}
void nb_camera_attach(int64_t h, int64_t f) {
  NbCamera *c = camera(h);
  if (c.writer) nb_frames_release(c.writer);
  nb_frames_retain(f);
  c.writer = f;
}
void nb_camera_stop(int64_t h) { [camera(h) end:4]; }
void nb_camera_close(int64_t h) {
  NbCamera *c = CFBridgingRelease((void *)(uintptr_t)h);
  [NSNotificationCenter.defaultCenter removeObserver:c];
  [c end:4];
  c.app = nil;
}
