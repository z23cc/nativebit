// Only the refused-link test installs these probes, on the thread driving WebKit.
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef struct {
  uint64_t at;
  const char *event;
  int load, pending, nav, question;
  NSInteger value;
} PageEvent;

static struct {
  id page;
  WKWebView *web;
  uint64_t begin, longest;
  int script, turns, command, part, count;
  PageEvent events[256];
} trace;
static int nextNav, nextQuestion, session;

static uint64_t uptime(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

// An ordinal lives only as long as the navigation. Never retain a navigation
// for tracing or match a late callback by an address that might be reused.
static int ordinal(WKNavigation *nav) {
  if (!nav) return 0;
  NSNumber *n = objc_getAssociatedObject(nav, &nextNav);
  if (!n) {
    n = @(++nextNav);
    objc_setAssociatedObject(nav, &nextNav, n, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  return n.intValue;
}

// pending is a snapshot, not ownership. Only WebKit calls returning or
// supplying a WKNavigation populate nav. A question can outlive its attempt.
static PageEvent *recordPage(const char *event, WKNavigation *nav, int question, NSInteger value) {
  int i = trace.count++;
  if (i >= sizeof(trace.events) / sizeof(PageEvent)) return NULL;
  uint64_t at = uptime();
  id load = [trace.page valueForKey:@"pending"];
  trace.events[i] = (PageEvent){at, event, [[load valueForKey:@"number"] intValue],
    ordinal([load valueForKey:@"navigation"]), ordinal(nav), question, value};
  return &trace.events[i];
}

static void dumpPage(BOOL passed) {
  if (!trace.begin) return;
  uint64_t elapsed = uptime() - trace.begin;
  const char *force = getenv("NB_PAGE_TRACE");
  if (passed && elapsed <= NSEC_PER_SEC && !(force && !strcmp(force, "1"))) return;
  const char *scripts[] = {"link", "download", "hash"};
  const char *commands[] = {"load", "back", "reload"};
  const char *parts[] = {"first", "start", "command"};
  int n = MIN(trace.count, (int)(sizeof(trace.events) / sizeof(PageEvent)));
  fprintf(stderr, "PAGE script=%s turns=%d command=%s part=%s passed=%d begin_ns=%llu elapsed_ns=%llu max_poll_ns=%llu dropped=%d\n",
    scripts[trace.script], trace.turns, commands[trace.command], parts[trace.part],
    passed, trace.begin, elapsed, trace.longest, trace.count - n);
  for (int i = 0; i < n; i++) {
    PageEvent e = trace.events[i];
    fprintf(stderr, "PAGE +%lluns %s load=%d pending=%d nav=%d q=%d value=%ld\n",
      e.at - trace.begin, e.event, e.load, e.pending, e.nav, e.question, (long)e.value);
  }
}

void nb_page_trace_poll(uint64_t start) {
  uint64_t elapsed = uptime() - start;
  trace.longest = MAX(trace.longest, elapsed);
}

static WKNavigation *(*loadRequestOriginal)(WKWebView *, SEL, NSURLRequest *);
static WKNavigation *loadRequest(WKWebView *web, SEL sel, NSURLRequest *request) {
  PageEvent *e = web == trace.web ? recordPage("loadRequest", nil, 0, 0) : NULL;
  WKNavigation *nav = loadRequestOriginal(web, sel, request);
  if (e) e->nav = ordinal(nav);
  return nav;
}
static WKNavigation *(*reloadOriginal)(WKWebView *, SEL);
static WKNavigation *reload(WKWebView *web, SEL sel) {
  PageEvent *e = web == trace.web ? recordPage("reload", nil, 0, 0) : NULL;
  WKNavigation *nav = reloadOriginal(web, sel);
  if (e) e->nav = ordinal(nav);
  return nav;
}
static WKNavigation *(*historyOriginal)(WKWebView *, SEL, WKBackForwardListItem *);
static WKNavigation *history(WKWebView *web, SEL sel, WKBackForwardListItem *item) {
  PageEvent *e = web == trace.web ? recordPage("goToBackForwardListItem", nil, 0, 0) : NULL;
  WKNavigation *nav = historyOriginal(web, sel, item);
  if (e) e->nav = ordinal(nav);
  return nav;
}
static void (*stopOriginal)(WKWebView *, SEL);
static void stop(WKWebView *web, SEL sel) {
  if (web == trace.web) recordPage("stop", nil, 0, 0);
  stopOriginal(web, sel);
}

typedef void (^PageDecision)(WKNavigationActionPolicy, WKWebpagePreferences *);
static void (*policyOriginal)(id, SEL, WKWebView *, WKNavigationAction *, WKWebpagePreferences *, PageDecision);
static void policy(id self, SEL sel, WKWebView *web, WKNavigationAction *action,
                   WKWebpagePreferences *prefs, PageDecision done) {
  if (self != trace.page) return policyOriginal(self, sel, web, action, prefs, done);
  int q = ++nextQuestion, owner = session;
  recordPage(action.shouldPerformDownload ? "policy-download" : "policy", nil, q, action.navigationType);
  policyOriginal(self, sel, web, action, prefs, ^(WKNavigationActionPolicy choice, WKWebpagePreferences *p) {
    if (owner == session) recordPage("decision", nil, q, choice);
    done(choice, p);
  });
}
static void (*startOriginal)(id, SEL, WKWebView *, WKNavigation *);
static void start(id self, SEL sel, WKWebView *web, WKNavigation *nav) {
  if (self == trace.page) recordPage("start", nav, 0, 0);
  startOriginal(self, sel, web, nav);
}
// NbWebPage forwards provisional failures here too.
static void (*failOriginal)(id, SEL, WKWebView *, WKNavigation *, NSError *);
static void fail(id self, SEL sel, WKWebView *web, WKNavigation *nav, NSError *error) {
  if (self == trace.page) recordPage("fail", nav, 0, error.code);
  failOriginal(self, sel, web, nav, error);
}
static void (*observeOriginal)(id, SEL, NSString *, id, NSDictionary *, void *);
static void observe(id self, SEL sel, NSString *key, id obj, NSDictionary *change, void *ctx) {
  if (self == trace.page && [key isEqual:@"loading"]) recordPage("loading", nil, 0, trace.web.loading);
  observeOriginal(self, sel, key, obj, change, ctx);
}
static void (*checkOriginal)(id, SEL);
static void check(id self, SEL sel) {
  if (self == trace.page) recordPage("checkRequest", nil, 0, 0);
  checkOriginal(self, sel);
}
static void (*recheckOriginal)(id, SEL, id);
static void recheck(id self, SEL sel, id ticket) {
  if (self == [trace.page valueForKey:@"pending"] && (ticket || [self valueForKey:@"recheck"]))
    recordPage(ticket ? "recheck-arm" : "recheck-clear", nil, 0, [[self valueForKey:@"recoveryMs"] intValue]);
  recheckOriginal(self, sel, ticket);
}
// Only the live deadline advances recoveryMs, immediately after clearing the ticket.
static void (*recoveryOriginal)(id, SEL, int);
static void recovery(id self, SEL sel, int delay) {
  if (self == [trace.page valueForKey:@"pending"]) recordPage("recheck-expired", nil, 0, delay);
  recoveryOriginal(self, sel, delay);
}

static struct { Method method; IMP original; } hooks[12];
static int hookCount;
static IMP replacePageMethod(Class cls, SEL sel, IMP replacement) {
  Method method = class_getInstanceMethod(cls, sel);
  assert(method && hookCount < sizeof(hooks) / sizeof(hooks[0]));
  IMP original = method_setImplementation(method, replacement);
  hooks[hookCount++] = (typeof(hooks[0])){method, original};
  return original;
}
#define PAGE_HOOK(cls, name, fn) fn##Original = (typeof(fn##Original))replacePageMethod(cls, @selector(name), (IMP)fn)
static void (*sendOriginal)(id, SEL);
static void traceSend(id self, SEL sel) {
  if (!trace.page) {
    trace.page = self;
    trace.web = [self valueForKey:@"web"];
    Class web = NSClassFromString(@"WKWebView");
    PAGE_HOOK(web, loadRequest:, loadRequest);
    PAGE_HOOK(web, reload, reload);
    PAGE_HOOK(web, goToBackForwardListItem:, history);
    PAGE_HOOK(web, stopLoading, stop);
  }
  if (self == trace.page) recordPage("send", nil, 0, 0);
  sendOriginal(self, sel);
}
void nb_page_trace_begin(int script, int turns, int command, int part) {
  if (!hookCount) {
    Class page = NSClassFromString(@"NbWebPage"), load = NSClassFromString(@"NbLoad");
    sendOriginal = (typeof(sendOriginal))replacePageMethod(page, @selector(send), (IMP)traceSend);
    PAGE_HOOK(page, webView:decidePolicyForNavigationAction:preferences:decisionHandler:, policy);
    PAGE_HOOK(page, webView:didStartProvisionalNavigation:, start);
    PAGE_HOOK(page, webView:didFailNavigation:withError:, fail);
    PAGE_HOOK(page, observeValueForKeyPath:ofObject:change:context:, observe);
    PAGE_HOOK(page, checkRequest, check);
    PAGE_HOOK(load, setRecheck:, recheck);
    PAGE_HOOK(load, setRecoveryMs:, recovery);
  }
  dumpPage(YES);
  trace.script = script;
  trace.turns = turns;
  trace.command = command;
  trace.part = part;
  trace.longest = trace.count = 0;
  trace.begin = uptime();
}
#undef PAGE_HOOK

void nb_page_trace_close(int passed) {
  dumpPage(passed);
  session++;
  while (hookCount) {
    --hookCount;
    method_setImplementation(hooks[hookCount].method, hooks[hookCount].original);
  }
  trace = (typeof(trace)){0};
}
