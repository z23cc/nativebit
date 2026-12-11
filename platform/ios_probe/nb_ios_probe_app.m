// Minimal UIKit + CAMetalLayer shell for the iOS-P1 probe (`docs/phase4-spec.md` §2.3 & §4.2).
// `--selftest` (or NB_IOS_PROBE_SELFTEST=1) runs the end-to-end chain before UIApplicationMain and
// exits, so `xcrun simctl spawn <udid> <exe> --selftest` is a deterministic CI check. Otherwise the
// real WorkbenchApp frame is rendered offscreen by the shared Metal renderer and presented.

#import "platform/ios_probe/nb_ios_probe.h"
#import "platform/apple/native/nb_host_apple.h"
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>

@interface NbProbeMetalView : UIView
@property(nonatomic, assign) int64_t appHandle;
@property(nonatomic, strong) id<MTLCommandQueue> queue;
@property(nonatomic, assign) CGSize renderedSize;
@end

@implementation NbProbeMetalView

+ (Class)layerClass {
  return [CAMetalLayer class];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  if (self.appHandle == 0 || size.width < 1.0 || size.height < 1.0 ||
      CGSizeEqualToSize(size, self.renderedSize)) {
    return;
  }
  self.renderedSize = size;
  CAMetalLayer *layer = (CAMetalLayer *)self.layer;
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (device == nil) {
    NSLog(@"IOS_PROBE_UI METAL_DEVICE=nil");
    return;
  }
  float scale = (float)self.traitCollection.displayScale;
  if (scale <= 0.0f) {
    scale = 2.0f;
  }
  int32_t w_px = (int32_t)((float)size.width * scale);
  int32_t h_px = (int32_t)((float)size.height * scale);
  int32_t cap = w_px * h_px * 4;
  NSMutableData *rgba = [NSMutableData dataWithLength:(NSUInteger)cap];
  int32_t got = nb_ios_probe_render_rgba(
      self.appHandle, (float)size.width, (float)size.height, scale, rgba.mutableBytes, cap);
  if (got != cap) {
    NSLog(@"IOS_PROBE_UI render failed (%d)", got);
    return;
  }
  // Offscreen readback is sRGB-encoded RGBA8; the drawable is BGRA8Unorm, so swizzle and copy.
  uint8_t *p = rgba.mutableBytes;
  for (int32_t i = 0; i < w_px * h_px; i++) {
    uint8_t r = p[i * 4];
    p[i * 4] = p[i * 4 + 2];
    p[i * 4 + 2] = r;
  }
  layer.device = device;
  layer.pixelFormat = MTLPixelFormatBGRA8Unorm;
  layer.framebufferOnly = NO;
  layer.contentsScale = scale;
  layer.drawableSize = CGSizeMake(w_px, h_px);
  if (self.queue == nil) {
    self.queue = [device newCommandQueue];
  }
  id<CAMetalDrawable> drawable = [layer nextDrawable];
  if (drawable == nil) {
    return;
  }
  [drawable.texture replaceRegion:MTLRegionMake2D(0, 0, (NSUInteger)w_px, (NSUInteger)h_px)
                      mipmapLevel:0
                        withBytes:p
                      bytesPerRow:(NSUInteger)w_px * 4U];
  id<MTLCommandBuffer> cb = [self.queue commandBuffer];
  [cb presentDrawable:drawable];
  [cb commit];
  NSLog(@"IOS_PROBE_UI presented %dx%d", w_px, h_px);
}

@end

@interface NbProbeViewController : UIViewController
@property(nonatomic, assign) int64_t appHandle;
@end

@implementation NbProbeViewController

- (void)loadView {
  NbProbeMetalView *view = [[NbProbeMetalView alloc] initWithFrame:CGRectZero];
  view.appHandle = self.appHandle;
  view.backgroundColor = UIColor.blackColor;
  self.view = view;
}

@end

@interface NbProbeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@property(nonatomic, assign) int64_t appHandle;
@end

@implementation NbProbeSceneDelegate

- (void)scene:(UIScene *)scene
    willConnectToSession:(UISceneSession *)session
                 options:(UISceneConnectionOptions *)connectionOptions {
  (void)session;
  (void)connectionOptions;
  if (![scene isKindOfClass:[UIWindowScene class]]) {
    return;
  }
  self.appHandle = nb_host_app_create();
  NbProbeViewController *vc = [[NbProbeViewController alloc] init];
  vc.appHandle = self.appHandle;
  self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
  self.window.rootViewController = vc;
  [self.window makeKeyAndVisible];
}

- (void)sceneDidDisconnect:(UIScene *)scene {
  (void)scene;
  if (self.appHandle != 0) {
    nb_host_app_destroy(self.appHandle);
    self.appHandle = 0;
  }
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
  (void)scene;
  nb_apple_app_set_gpu_submission_allowed(self.appHandle, 0);
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
  (void)scene;
  nb_apple_app_set_gpu_submission_allowed(self.appHandle, 1);
}

@end

@interface NbProbeAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation NbProbeAppDelegate

- (UISceneConfiguration *)application:(UIApplication *)application
    configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession
                                   options:(UISceneConnectionOptions *)options {
  (void)application;
  (void)options;
  UISceneConfiguration *cfg =
      [[UISceneConfiguration alloc] initWithName:@"Default"
                                     sessionRole:connectingSceneSession.role];
  cfg.delegateClass = [NbProbeSceneDelegate class];
  return cfg;
}

@end

int main(int argc, char *argv[]) {
  if (nb_ios_probe_selftest_requested(argc, argv)) {
    return nb_ios_probe_selftest_main();
  }
  @autoreleasepool {
    return UIApplicationMain(argc, argv, nil, NSStringFromClass([NbProbeAppDelegate class]));
  }
}
