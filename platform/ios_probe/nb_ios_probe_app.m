// Minimal UIKit + CAMetalLayer shell for the iOS-P1 probe (`docs/phase4-spec.md` §2.3 & §4.2).
// `--selftest` (or NB_IOS_PROBE_SELFTEST=1) runs the end-to-end chain before UIApplicationMain and
// exits, so `xcrun simctl spawn <udid> <exe> --selftest` is a deterministic CI check. Otherwise the
// real WorkbenchApp frame is submitted directly to CAMetalLayer by the shared Metal renderer.

#import "platform/ios_probe/nb_ios_probe.h"
#import "platform/apple/native/nb_host_apple.h"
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

// Measure UIKit's own input and display cadence separately from Metal rendering.
@interface NbInputProbeController : UIViewController <UITextViewDelegate>
@end

@implementation NbInputProbeController {
  UITextView *_editor;
  UILabel *_result;
  CADisplayLink *_link;
  CGFloat _startY, _distance;
  BOOL _startedMarked, _lostMark;
  NSInteger _maximumHz, _intervals, _fastIntervals;
  CFTimeInterval _first, _last;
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
  _result.text = @"Type Pinyin, leave the candidates open, then flick up in the editor.";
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
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(cancelSample:)
      name:UIApplicationWillResignActiveNotification object:nil];
}

- (void)closeProbe {
  [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)cancelSample:(NSNotification *)notification {
  (void)notification;
  [_link invalidate];
  _link = nil;
}

- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  [self cancelSample:nil];
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)scroll {
  [self cancelSample:nil];
  _startedMarked = _editor.isFirstResponder && _editor.markedTextRange != nil;
  _lostMark = NO;
  _startY = scroll.contentOffset.y;
  _distance = 0;
  _first = _last = 0;
  _intervals = _fastIntervals = 0;
  _maximumHz = self.view.window.windowScene.screen.maximumFramesPerSecond;
  float rate = MIN(120, _maximumHz);
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
  _link.preferredFrameRateRange = CAFrameRateRangeMake(MIN(60.0f, rate), rate, rate);
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)observeInput {
  if (_link && _startedMarked && (!_editor.isFirstResponder || !_editor.markedTextRange)) {
    _lostMark = YES;
  }
}

- (void)textViewDidChange:(UITextView *)textView {
  (void)textView;
  [self observeInput];
}

- (void)scrollViewDidScroll:(UIScrollView *)scroll {
  if (!_link) return;
  _distance = MAX(_distance, fabs(scroll.contentOffset.y - _startY));
  [self observeInput];
}

- (void)tick:(CADisplayLink *)link {
  [self observeInput];
  if (_last == 0) {
    _first = link.timestamp;
  } else {
    ++_intervals;
    if (link.timestamp - _last <= 1.0 / 110.0) ++_fastIntervals;
  }
  _last = link.timestamp;
}

- (void)finishSample {
  if (!_link) return;
  [self observeInput];
  [self cancelSample:nil];
  double hz = _last > _first ? _intervals / (_last - _first) : 0;
  NSString *mark = !_startedMarked ? @"absent at start" : _lostMark ? @"lost" : @"observed";
  _result.text = [NSString stringWithFormat:
      @"Scroll %.0f pt · marked %@\nDisplayLink %.1f Hz (screen %ld Hz) · ≤9.1 ms %ld/%ld",
      _distance, mark, hz, (long)_maximumHz, (long)_fastIntervals, (long)_intervals];
  NSLog(@"IOS_INPUT_PROBE %@", _result.text);
}

- (void)scrollViewDidEndDragging:(UIScrollView *)scroll willDecelerate:(BOOL)decelerate {
  (void)scroll;
  if (!decelerate) [self finishSample];
}

- (void)scrollViewDidEndDecelerating:(UIScrollView *)scroll {
  (void)scroll;
  [self finishSample];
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
