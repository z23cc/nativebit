// Linked only into metal_tests. Trust the ephemeral loopback certificate only there.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import "check_webkit.h"
#import <objc/runtime.h>
#include <mach/mach.h>
#include <signal.h>
#include <sys/stat.h>
#import "page_trace.h"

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
  if (self == trace.page) recordPage("challenge", nil, 0, 0);
  if (web != probe && getenv("NB_PAGE_SEEDS"))
    [web.configuration.userContentController addScriptMessageHandler:[PageGesture new] name:@"gesture"];
  probe = web;
  if (([c.protectionSpace.host isEqual:@"127.0.0.1"] || [c.protectionSpace.host isEqual:@"localhost"]) && c.protectionSpace.serverTrust)
    done(NSURLSessionAuthChallengeUseCredential, [NSURLCredential credentialForTrust:c.protectionSpace.serverTrust]);
  else done(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
static void fileChallenge(id self, SEL sel, WKDownload *file, NSURLAuthenticationChallenge *c,
                          void (^done)(NSURLSessionAuthChallengeDisposition, NSURLCredential *)) {
  NSString *host = c.protectionSpace.host;
  if (([host isEqual:@"127.0.0.1"] || [host isEqual:@"localhost"]) && c.protectionSpace.serverTrust)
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
  if (self == trace.page) recordPage("commit", nav, 0, 0);
  checkWebKit(web);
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
  if (self == trace.page) recordPage("response", nil, 0, r.forMainFrame);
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
  class_replaceMethod(NSClassFromString(@"NbFile"), @selector(download:didReceiveAuthenticationChallenge:completionHandler:),
                      (IMP)fileChallenge, "v@:@@@?");
  method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)), (IMP)openURL);
  return atoi(port);
}
void nb_page_eval(const uint16_t *text, int count) {
  @autoreleasepool {
    if (trace.begin) recordPage("script", nil, 0, 0);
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
      // WebKit goes on and the application hears nothing yet.
      case 17: [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]]; return 0;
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
      // The Reload of the page's own menu.
      case 18: return [probe reload] != nil;
      // The gesture itself, without a trackpad.
      case 15: return [[probe valueForKey:@"_beginBackSwipeForTesting"] boolValue];
      case 16: return [[probe valueForKey:@"_completeBackSwipeForTesting"] boolValue];
    }
    return 0;
  }
}

// 0 lists a folder, 1 reads a file, 2 tells whether it has the mark of the web, 3 makes a file,
// 4 a folder, 5 lets the server go on, 6 names the test folder, 7 reads the loaded WebKit build.
int32_t nb_page_file(int32_t op, const uint16_t *text, int count, uint16_t *out, int cap) {
  @autoreleasepool {
    NSString *path = [NSString stringWithCharacters:text length:count], *answer = @"";
    NSFileManager *files = NSFileManager.defaultManager;
    if (op == 0) answer = [[[files contentsOfDirectoryAtPath:path error:nil]
      sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"] ?: @"!none";
    if (op == 1) answer = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"!none";
    if (op == 2) {
      NSDictionary *mark = nil;
      [[NSURL fileURLWithPath:path] getResourceValue:&mark forKey:NSURLQuarantinePropertiesKey error:nil];
      // The system keeps the address to itself.
      answer = [mark[(__bridge id)kLSQuarantineTypeKey] isEqual:(__bridge id)kLSQuarantineTypeWebDownload] ? @"marked" : @"!none";
    }
    if (op == 3) [@"old" writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
    if (op == 4) mkdir(path.fileSystemRepresentation, 0700);
    if (op == 5) [NSData dataWithContentsOfURL:[NSURL URLWithString:[NSString stringWithFormat:@"%s?step=%@",
      getenv("NB_PAGE_RELEASE"), path]]];
    if (op == 6) answer = @(getenv("NB_PAGE_FOLDER") ?: "");
    if (op == 7) answer = [[NSBundle bundleForClass:NSClassFromString(@"WKWebView")]
      objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"";
    int n = (int)MIN(answer.length, (NSUInteger)cap);
    [answer getCharacters:out range:NSMakeRange(0, n)];
    return n;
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
