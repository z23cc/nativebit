// Offline control for the zero-turn hash race. Never linked with NativeBit.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import "check_webkit.h"
#include <time.h>

static uint64_t now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

@interface NavigationControl : NSObject <WKNavigationDelegate>
@property(copy) NSArray<NSURL *> *route;
@property NSUInteger step;
@property(strong) WKNavigation *sent;
@property uint64_t begin;
@property BOOL finished;
@end

@implementation NavigationControl
- (void)send:(WKWebView *)web {
  printf("NAV control %llu send step=%lu\n", now(), self.step);
  self.sent = [web loadRequest:[NSURLRequest requestWithURL:self.route[self.step]]];
}

- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))done {
  BOOL allow = action.targetFrame.mainFrame && [action.request.URL isEqual:self.route[self.step]];
  printf("NAV control %llu policy step=%lu allow=%d\n", now(), self.step, allow);
  done(allow ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)webView:(WKWebView *)web didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  NSURLProtectionSpace *s = c.protectionSpace;
  printf("NAV control %llu challenge step=%lu\n", now(), self.step);
  if (([s.host isEqual:@"127.0.0.1"] || [s.host isEqual:@"localhost"]) &&
      s.port == self.route.firstObject.port.integerValue && s.serverTrust)
    done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:s.serverTrust]);
  else
    done(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}

- (void)webView:(WKWebView *)web didStartProvisionalNavigation:(WKNavigation *)nav {
  printf("NAV control %llu start step=%lu current=%d\n", now(), self.step, nav == self.sent);
}

- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)nav {
  uint64_t at = now();
  printf("NAV control %llu commit step=%lu current=%d\n", at, self.step, nav == self.sent);
  if (nav != self.sent) return;
  checkWebKit(web);
  [web evaluateJavaScript:@"location.href" completionHandler:^(id url, NSError *error) {
    if (error || ![url isEqual:self.route[self.step].absoluteString]) return;
    if (self.step == 2) {
      printf("NAV control hash commit_ns=%llu\n", at - self.begin);
      self.finished = YES;
      return;
    }
    self.step++;
    // Like the adapter, queue the load and submit the script in the same turn.
    dispatch_async(dispatch_get_main_queue(), ^{ [self send:web]; });
    if (self.step == 2) {
      [web evaluateJavaScript:@"location.hash='z'" completionHandler:nil];
      self.begin = now();
    }
  }];
}

- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)nav withError:(NSError *)error {
  printf("NAV control %llu fail step=%lu current=%d code=%ld\n", now(), self.step, nav == self.sent, error.code);
}
@end

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc != 2) return 2;
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    int port = atoi(argv[1]);
    NavigationControl *control = [NavigationControl new];
    control.route = @[
      [NSURL URLWithString:[NSString stringWithFormat:@"https://localhost:%d/first", port]],
      [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%d/state/start", port]],
      [NSURL URLWithString:[NSString stringWithFormat:@"https://localhost:%d/next", port]],
    ];
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    WKWebView *web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 200, 140) configuration:config];
    web.navigationDelegate = control;
    [control send:web];
    uint64_t end = now() + 15ULL * NSEC_PER_SEC;
    while (!control.finished && now() < end)
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.004]];
    [web stopLoading];
    return control.finished ? 0 : 1;
  }
}
