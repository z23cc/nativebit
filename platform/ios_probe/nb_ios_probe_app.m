// Minimal UIKit + CAMetalLayer shell for the iOS-P1 probe (`docs/phase4-spec.md` §2.3 & §4.2).
// `--selftest` (or NB_IOS_PROBE_SELFTEST=1) runs the end-to-end chain before UIApplicationMain and
// exits, so `xcrun simctl spawn <udid> <exe> --selftest` is a deterministic CI check. Otherwise the
// real WorkbenchApp frame is submitted directly to CAMetalLayer by the shared Metal renderer.

#import "platform/ios_probe/nb_ios_probe.h"
#import "platform/apple/native/nb_host_apple.h"
#import "platform/ios_probe/nb_ios_admission.h"
#include <sys/utsname.h>
#include <stdio.h>
#import <QuartzCore/CAMetalLayer.h>
#import <UIKit/UIKit.h>

@interface NbProbeMetalView : UIView
@property(nonatomic, assign) int64_t appHandle;
@property(nonatomic, assign) float renderedScale;
@property(nonatomic, assign) CGSize renderedSize;
@end

@implementation NbProbeMetalView

+ (Class)layerClass {
  return [CAMetalLayer class];
}

- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize size = self.bounds.size;
  float scale = (float)self.traitCollection.displayScale;
  if (self.appHandle == 0 || size.width < 1.0 || size.height < 1.0 || scale <= 0 ||
      (CGSizeEqualToSize(size, self.renderedSize) && self.renderedScale == scale)) {
    return;
  }
  CAMetalLayer *layer = (CAMetalLayer *)self.layer;
  int32_t status = nb_ios_probe_present(
      self.appHandle, layer, (float)size.width, (float)size.height, scale);
  if (status == 0) {
    self.renderedSize = size;
    self.renderedScale = scale;
  }
  printf("IOS_PROBE_UI drawable=%.0fx%.0f status=%d\n",
         layer.drawableSize.width, layer.drawableSize.height, status);
  fflush(stdout);
}

@end

// §8 admission page: measures UIKit's own input and display cadence separately from Metal
// rendering. Each drag through deceleration end is one run; every run, completed or cut short, is
// appended to Documents/ios_admission/<session>.jsonl for `scripts/check_ios_admission.py`.
static NSString *thermal_name(NSProcessInfoThermalState state) {
  switch (state) {
    case NSProcessInfoThermalStateNominal: return @"nominal";
    case NSProcessInfoThermalStateFair: return @"fair";
    case NSProcessInfoThermalStateSerious: return @"serious";
    case NSProcessInfoThermalStateCritical: return @"critical";
  }
  return @"unknown";
}

static NSDictionary *admission_device(void) {
  struct utsname name;
  uname(&name);
  NSProcessInfo *info = NSProcessInfo.processInfo;
  BOOL simulator = TARGET_OS_SIMULATOR != 0;
  BOOL runningOnMac = info.iOSAppOnMac || info.macCatalystApp;
  return @{
    @"machine" : [NSString stringWithUTF8String:name.machine],
    @"system_version" : UIDevice.currentDevice.systemVersion,
    @"simulator" : @(simulator),
    @"ios_app_on_mac" : @(runningOnMac),
  };
}

static NSDictionary *admission_build(void) {
  NSDictionary *plist = NSBundle.mainBundle.infoDictionary;
  return @{
    @"bundle_version" : plist[@"CFBundleVersion"] ?: @"",
    @"commit" : plist[@"NBBuildCommit"] ?: @"",
    @"env_c_patched_sha256" : plist[@"NBEnvCPatchedSHA256"] ?: @"",
  };
}

@interface NbInputProbeController : UIViewController <UITextViewDelegate>
@end

@implementation NbInputProbeController {
  UITextView *_editor;
  UILabel *_result;
  CADisplayLink *_link;
  NbAdmissionRecorder *_recorder;
  NSString *_logName;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
  [close setTitle:@"Return to workbench" forState:UIControlStateNormal];
  [close addTarget:self action:@selector(closeProbe) forControlEvents:UIControlEventTouchUpInside];
  _result = [[UILabel alloc] init];
  _result.numberOfLines = 0;
  _result.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
  _editor = [[UITextView alloc] init];
  _editor.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
  _editor.keyboardDismissMode = UIScrollViewKeyboardDismissModeNone;
  NSMutableString *rows = [NSMutableString stringWithString:@"\n"];
  for (int i = 1; i <= 200; ++i) {
    [rows appendFormat:@"NativeBit · UIKit input probe · %d\n", i];
  }
  _editor.text = rows;
  _editor.selectedRange = NSMakeRange(0, 0);
  _editor.delegate = self;
  UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[close, _result, _editor]];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  [self.view addSubview:stack];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
    [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
    [stack.topAnchor constraintEqualToAnchor:safe.topAnchor],
    [stack.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
  ]];

  NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
                                                     inDomains:NSUserDomainMask].firstObject;
  NSURL *dir = [docs URLByAppendingPathComponent:@"ios_admission" isDirectory:YES];
  [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES
                                          attributes:nil error:nil];
  NSString *session = NSUUID.UUID.UUIDString;
  _logName = [session stringByAppendingPathExtension:@"jsonl"];
  _recorder = [[NbAdmissionRecorder alloc]
      initWithSession:session
               device:admission_device()
                build:admission_build()
                 path:[dir URLByAppendingPathComponent:_logName].path];
  _result.text = [NSString stringWithFormat:
      @"Type Pinyin, leave the candidates open, then flick the editor. Let each scroll stop "
      @"before the next. Gate: 3 consecutive runs, 120 Hz screen.\nLog: ios_admission/%@",
      _logName];

  NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
  [nc addObserver:self selector:@selector(resignActive:)
             name:UIApplicationWillResignActiveNotification object:nil];
  [nc addObserver:self selector:@selector(keyboardChanged:)
             name:UIKeyboardWillChangeFrameNotification object:nil];
  [nc addObserver:self selector:@selector(keyboardChanged:)
             name:UIKeyboardWillHideNotification object:nil];
}

- (BOOL)marked {
  return _editor.isFirstResponder && _editor.markedTextRange != nil;
}

- (NSDictionary *)conditions {
  UIScreen *screen = self.view.window.windowScene.screen;
  NSProcessInfo *info = NSProcessInfo.processInfo;
  return @{
    @"maximum_fps" : @(screen ? screen.maximumFramesPerSecond : 0),
    @"low_power" : @(info.lowPowerModeEnabled),
    @"thermal" : thermal_name(info.thermalState),
  };
}

- (void)closeProbe {
  [self dismissViewControllerAnimated:YES completion:nil];
}

// Ends the active run; runs cut short are still exported so the validator sees broken streaks.
- (void)endRun:(NSString *)reason completed:(BOOL)completed {
  [_link invalidate];
  _link = nil;
  NSDictionary *run = [_recorder endRunAt:CACurrentMediaTime()
                                   reason:reason
                                completed:completed
                                   marked:[self marked]
                               conditions:[self conditions]];
  if (run == nil) return;
  NSDictionary *comp = run[@"composition"];
  NSArray<NSNumber *> *ticks = run[@"ticks"][@"timestamp"];
  NSInteger fast = 0;
  for (NSUInteger i = 1; i < ticks.count; ++i) {
    if (ticks[i].doubleValue - ticks[i - 1].doubleValue <= 1.0 / 110.0) ++fast;
  }
  NSDictionary *end = run[@"end"][@"conditions"];
  _result.text = [NSString stringWithFormat:
      @"Run %@ %@ (%@) · scroll %.0f pt · marked %@/%@ checks\n"
      @"DisplayLink ≤1/110 s %ld/%lu intervals · screen %@ Hz · low power %@ · thermal %@\n"
      @"Log: ios_admission/%@",
      run[@"run_index"], run[@"status"], reason,
      [run[@"scroll"][@"max_displacement_pt"] doubleValue], comp[@"present"], comp[@"checks"],
      (long)fast, (unsigned long)(ticks.count ? ticks.count - 1 : 0), end[@"maximum_fps"],
      [end[@"low_power"] boolValue] ? @"on" : @"off", end[@"thermal"], _logName];
}

- (void)resignActive:(NSNotification *)notification {
  (void)notification;
  [self endRun:@"resign_active" completed:NO];
}

- (void)keyboardChanged:(NSNotification *)notification {
  (void)notification;
  [_recorder observe:NbAdmissionSourceKeyboard marked:[self marked]];
}

- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [self endRun:@"dismissed" completed:NO];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll {
  [self endRun:@"new_drag" completed:NO];
  NSInteger maximum = self.view.window.windowScene.screen.maximumFramesPerSecond;
  float rate = (float)MIN(120, maximum);
  CAFrameRateRange range = CAFrameRateRangeMake(MIN(60.0f, rate), rate, rate);
  [_recorder beginRunAt:CACurrentMediaTime()
                offsetY:scroll.contentOffset.y
                 marked:[self marked]
             conditions:[self conditions]
           requestedFps:@{@"min" : @(range.minimum), @"max" : @(range.maximum),
                          @"preferred" : @(range.preferred)}];
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
  _link.preferredFrameRateRange = range;
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)textViewDidChange:(UITextView *)textView {
  (void)textView;
  [_recorder observe:NbAdmissionSourceText marked:[self marked]];
}

- (void)textViewDidChangeSelection:(UITextView *)textView {
  (void)textView;
  [_recorder observe:NbAdmissionSourceSelection marked:[self marked]];
}

- (void)scrollViewDidScroll:(UIScrollView *)scroll {
  [_recorder scrolledTo:scroll.contentOffset.y marked:[self marked]];
}

- (void)tick:(CADisplayLink *)link {
  [_recorder tickAt:link.timestamp target:link.targetTimestamp marked:[self marked]];
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
  (void)scroll;
  if (!decelerate) [self endRun:@"drag_end" completed:YES];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
  (void)scroll;
  [self endRun:@"decelerated" completed:YES];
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
  UIButton *probe = [UIButton buttonWithConfiguration:UIButtonConfiguration.filledButtonConfiguration
                                        primaryAction:nil];
  [probe setTitle:@"IME / Hz" forState:UIControlStateNormal];
  [probe addTarget:self action:@selector(showInputProbe) forControlEvents:UIControlEventTouchUpInside];
  probe.translatesAutoresizingMaskIntoConstraints = NO;
  [view addSubview:probe];
  [NSLayoutConstraint activateConstraints:@[
    [probe.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:8],
    [probe.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-8],
  ]];
}

- (void)showInputProbe {
  NbInputProbeController *probe = [[NbInputProbeController alloc] init];
  probe.modalPresentationStyle = UIModalPresentationFullScreen;
  [self presentViewController:probe animated:YES completion:nil];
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
    NbProbeMetalView *view = (NbProbeMetalView *)self.window.rootViewController.viewIfLoaded;
    view.appHandle = 0;
    self.window = nil;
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
  NbProbeMetalView *view = (NbProbeMetalView *)self.window.rootViewController.viewIfLoaded;
  view.renderedSize = CGSizeZero;
  [view setNeedsLayout];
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
