// Linked only into metal_tests. Trust the ephemeral loopback certificate only there.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#include <mach/mach.h>
#include <signal.h>

static WKWebView *probe;
static int launches;
static pid_t process;

// A script message supplies the actual subframe, so the test can give that
// frame a user gesture through the public evaluateJavaScript API.
@interface PageGesture : NSObject <WKScriptMessageHandler>
@end
@implementation PageGesture
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
  if (!m.frameInfo.mainFrame)
    [m.webView evaluateJavaScript:@"document.body.click()" inFrame:m.frameInfo
      inContentWorld:[NSClassFromString(@"WKContentWorld") pageWorld] completionHandler:nil];
}
@end

static void challenge(id self, SEL sel, WKWebView *web, NSURLAuthenticationChallenge *c,
                      void (^done)(NSURLSessionAuthChallengeDisposition, NSURLCredential *)) {
  if (web != probe && getenv("NB_PAGE_SEEDS"))
    [web.configuration.userContentController addScriptMessageHandler:[PageGesture new] name:@"gesture"];
  probe = web;
  if (([c.protectionSpace.host isEqual:@"127.0.0.1"] || [c.protectionSpace.host isEqual:@"localhost"]) && c.protectionSpace.serverTrust)
    done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:c.protectionSpace.serverTrust]);
  else done(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
static BOOL openURL(id self, SEL sel, NSURL *url) {
  launches++;
  return NO;
}
// At every commit, ask the page for its address. The answer comes after the
// adapter's own read, so the adapter must have the same address by then.
static void (*commit)(id, SEL, WKWebView *, WKNavigation *);
static int commits, falseAddresses;
static int strays; // Commits next to a request that is not theirs.
static void didCommit(id self, SEL sel, WKWebView *web, WKNavigation *nav) {
  if (nav != [self valueForKeyPath:@"pending.navigation"]) strays++;
  commit(self, sel, web, nav);
  commits++;
  id doc = [self valueForKey:@"document"];
  [web evaluateJavaScript:@"location.href" completionHandler:^(NSString *page, NSError *e) {
    // The page's own later changes are read a moment later.
    if (e || doc != [self valueForKey:@"document"] || [page containsString:@"PUSH"] || [page containsString:@"#"]) return;
    NSString *url = [doc valueForKey:@"url"];
    if (url.length ? [url isEqual:page] : web.hidden || [page isEqual:@"about:blank"]) return;
    falseAddresses++;
    fprintf(stderr, "FALSE ADDRESS state=%s page=%s\n", url.UTF8String, page.UTF8String);
  }];
}
// A page of which the server holds the text back has only its commit to come.
static void (*respond)(id, SEL, WKWebView *, WKNavigationResponse *, id);
static NSString *held;
static void didRespond(id self, SEL sel, WKWebView *web, WKNavigationResponse *r, id done) {
  respond(self, sel, web, r, done);
  if ([r.response.URL.query hasPrefix:@"hold="]) held = [r.response.URL.query copy];
}
int32_t nb_page_test_port(void) {
  const char *port = getenv("NB_PAGE_TEST_PORT");
  if (!port) return 0;
  held = nil;
  probe = nil; // Not retained: a new page may get the address of the last one.
  if (!commit) {
    Class page = NSClassFromString(@"NbWebPage");
    Method method = class_getInstanceMethod(page, @selector(webView:didCommitNavigation:));
    commit = (void *)method_setImplementation(method, (IMP)didCommit);
    method = class_getInstanceMethod(page, @selector(webView:decidePolicyForNavigationResponse:decisionHandler:));
    respond = (void *)method_setImplementation(method, (IMP)didRespond);
  }
  class_addMethod(NSClassFromString(@"NbWebPage"), @selector(webView:didReceiveAuthenticationChallenge:completionHandler:),
                  (IMP)challenge, "v@:@@@?");
  method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)), (IMP)openURL);
  return atoi(port);
}
void nb_page_eval(const uint16_t *text, int count) {
  @autoreleasepool {
    [probe evaluateJavaScript:[NSString stringWithCharacters:text length:count] completionHandler:nil];
  }
}
int32_t nb_page_probe(int32_t op) {
  @autoreleasepool {
    switch (op) {
      case 1: return launches;
      case 2: return process = [[probe valueForKey:@"_webProcessIdentifier"] intValue];
      case 3: return process > 0 && kill(process, 0) == 0;
      case 4: [probe.navigationDelegate webViewWebContentProcessDidTerminate:probe]; return 0;
      case 5: return !probe.configuration.websiteDataStore.persistent;
      case 6: [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:10.3]]; return 0;
      case 7: {
        struct task_vm_info info;
        mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
        task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &size);
        return (int32_t)(info.phys_footprint >> 20);
      }
      // WebKit slows an offscreen page down, which would hide a flood.
      case 8: probe.configuration.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicyNone; return 0;
      case 9: return falseAddresses;
      case 10: return commits;
      case 11: return strays;
      case 12: return held != nil;
      // Blocks, and leaves the run loop alone.
      case 13: return [NSData dataWithContentsOfURL:[NSURL URLWithString:
        [NSString stringWithFormat:@"%s?%@", getenv("NB_PAGE_RELEASE"), held]]] != nil;
      case 14: return probe.allowsBackForwardNavigationGestures;
      // The gesture itself, without a trackpad.
      case 15: return [[probe valueForKey:@"_beginBackSwipeForTesting"] boolValue];
      case 16: return [[probe valueForKey:@"_completeBackSwipeForTesting"] boolValue];
    }
    return 0;
  }
}

static NSString *address;
int32_t nb_page_seeds(void) {
  return getenv("NB_PAGE_SEEDS") ? atoi(getenv("NB_PAGE_SEEDS")) : 0;
}
int32_t nb_page_seed(void) {
  return getenv("NB_PAGE_SEED") ? atoi(getenv("NB_PAGE_SEED")) : 1;
}
int32_t nb_page_location(uint16_t *out, int cap) {
  @autoreleasepool {
    if (!cap) {
      address = nil;
      [probe evaluateJavaScript:@"location.href" inFrame:nil
        inContentWorld:[NSClassFromString(@"WKContentWorld") worldWithName:@"LocationTest"]
        completionHandler:^(id value, NSError *e) { address = e ? @"!error" : [value copy]; }];
      return 0;
    }
    if (probe.hidden) return 0;
    if (!address) return -1;
    int n = (int)MIN(address.length, (NSUInteger)cap);
    [address getCharacters:out range:NSMakeRange(0,n)];
    return n;
  }
}
