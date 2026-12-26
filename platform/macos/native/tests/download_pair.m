// Standalone control for the same-frame test. No NativeBit code is linked.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import "check_webkit.h"

typedef void (^Decision)(WKNavigationActionPolicy);

@interface Pair : NSObject <WKNavigationDelegate, WKDownloadDelegate>
@property(nonatomic, copy) Decision first;
@property(nonatomic) NSInteger responses;
@property(nonatomic) NSInteger port;
@end

@implementation Pair
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)nav {
  checkWebKit(web);
  for (NSString *key in @[@"control-2", @"control-3"]) {
    NSString *js = [NSString stringWithFormat:
      @"{const a=document.createElement('a');a.href='/d/plain?%@';"
       "a.download='%@.txt';document.body.append(a);a.click()}", key, key];
    [web evaluateJavaScript:js completionHandler:nil];
  }
}

- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(Decision)decide {
  NSURL *url = action.request.URL;
  if (![url.host isEqual:@"127.0.0.1"] || url.port.integerValue != self.port ||
      ![url.scheme isEqual:@"https"] || !action.targetFrame.mainFrame)
    return decide(WKNavigationActionPolicyCancel);
  if ([url.path isEqual:@"/base"]) return decide(WKNavigationActionPolicyAllow);
  if (!action.shouldPerformDownload || ![url.path isEqual:@"/d/plain"])
    return decide(WKNavigationActionPolicyCancel);
  printf("policy %s\n", url.query.UTF8String);
  // Keep the first decision pending until the second one reaches WebKit.
  if ([url.query isEqual:@"control-2"] && !self.first) {
    self.first = decide;
  } else if ([url.query isEqual:@"control-3"] && self.first) {
    self.first(WKNavigationActionPolicyDownload);
    self.first = nil;
    decide(WKNavigationActionPolicyDownload);
  } else {
    decide(WKNavigationActionPolicyCancel);
  }
}

- (void)webView:(WKWebView *)web navigationAction:(WKNavigationAction *)action
    didBecomeDownload:(WKDownload *)download {
  printf("download %s\n", action.request.URL.query.UTF8String);
  download.delegate = self;
}

- (void)download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response
    suggestedFilename:(NSString *)name completionHandler:(void (^)(NSURL *))done {
  printf("response %s\n", response.URL.query.UTF8String);
  self.responses++;
  done(nil); // Cancel only after the server has seen the request.
}

- (void)answer:(NSURLAuthenticationChallenge *)c
    with:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  NSURLProtectionSpace *s = c.protectionSpace;
  if ([s.host isEqual:@"127.0.0.1"] && s.port == self.port && s.serverTrust)
    done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:s.serverTrust]);
  else
    done(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}

- (void)webView:(WKWebView *)web didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  [self answer:c with:done];
}

- (void)download:(WKDownload *)download didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))done {
  [self answer:c with:done];
}
@end

int main(int argc, const char **argv) {
  @autoreleasepool {
    if (argc != 2) return 2;
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
    NSString *build = [[NSBundle bundleForClass:WKWebView.class] objectForInfoDictionaryKey:@"CFBundleVersion"];
    printf("Control WebKit %s on %s\n", build.UTF8String,
           NSProcessInfo.processInfo.operatingSystemVersionString.UTF8String);
    Pair *pair = [Pair new];
    pair.port = atoi(argv[1]);
    WKWebViewConfiguration *config = [WKWebViewConfiguration new];
    config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    WKWebView *web = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 200, 140) configuration:config];
    web.navigationDelegate = pair;
    NSString *base = [NSString stringWithFormat:@"https://127.0.0.1:%ld/base", (long)pair.port];
    [web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:base]]];
    NSTimeInterval end = NSProcessInfo.processInfo.systemUptime + 10;
    while (pair.responses < 2 && NSProcessInfo.processInfo.systemUptime < end)
      [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
    if (pair.first) pair.first(WKNavigationActionPolicyCancel);
    [web stopLoading];
    return 0;
  }
}
