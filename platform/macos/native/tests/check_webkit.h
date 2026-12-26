// Test-only. The UI process and its helpers must come from the same installation.
#import <WebKit/WebKit.h>
#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>

static void checkWebKit(WKWebView *web) {
  const char *expected = getenv("NB_TEST_WEBKIT_ROOT");
  if (!expected) return;
  NSString *root = [@(expected).stringByResolvingSymlinksInPath stringByAppendingString:@"/"];
  NSBundle *bundle = [NSBundle bundleForClass:NSClassFromString(@"WKWebView")];
  NSString *ui = bundle.executablePath.stringByResolvingSymlinksInPath;
  if (![ui hasPrefix:root]) {
    fprintf(stderr, "Expected WebKit in %s, loaded %s\n", expected, ui.UTF8String);
    exit(1);
  }
  for (NSString *key in @[@"_webProcessIdentifier", @"_networkProcessIdentifier"]) {
    pid_t pid = [[web valueForKey:key] intValue];
    char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (pid <= 0 || proc_pidpath(pid, path, sizeof(path)) <= 0 ||
        ![[@(path) stringByResolvingSymlinksInPath] hasPrefix:root]) {
      fprintf(stderr, "Expected %s in %s, pid %d path %s\n", key.UTF8String, expected, pid, path);
      exit(1);
    }
  }
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    fprintf(stderr, "Verified WKWebView, WebContent and Networking under %s\n", expected);
  });
}
