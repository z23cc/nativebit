#import "nb_views_macos.h"
#import "nb_web_file.h"
#include <dlfcn.h>

extern NSView *nb_views_content(int64_t, uint64_t);

@interface NbDocument : NSObject
@property int generation, outgoing, reading;
@property BOOL refused;
// What was approved at the commit. Set only while the address is unknown.
@property NSOrderedSet<NSString *> *approved;
@property NSString *url, *title, *token;
@end
@implementation NbDocument @end

@interface NbLoad : NSObject
@property WKNavigation *navigation;
@property NSString *url;
// The rest is only for a request of the application. `approved` is the address it
// said yes to. `item` is the target of Back and Forward.
@property Action kind;
@property NSString *approved, *html;
@property NSDictionary<NSString *, NSString *> *headers;
@property NSURL *target; // An address of WebKit's own, which text could change.
@property BOOL plain; // A reload as a load of the same address, see `carries:`.
@property WKBackForwardListItem *item;
@property BOOL started, queued, asked, repeats;
@property(strong) NSObject *recheck;
@property int recoveryMs;
@property int open; // Sent, but WebKit has not asked yet.
@property int number; // Tells the document one Back from the next.
@end
@implementation NbLoad @end

@interface NbQuestion : NSObject
@property(copy) Choice resolve;
@property NSString *url;
@property Action kind;
@property BOOL delivered;
@property int serial;
@end
@implementation NbQuestion @end

// Delegates are weak. Even a retained web view must never revert to WebKit's
// default external-URL handling after its host is detached.
@interface NbClosedPage : NSView <WKUIDelegate, WKNavigationDelegate>
@end
@implementation NbClosedPage
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    preferences:(WKWebpagePreferences *)prefs
    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))handler {
  handler(WKNavigationActionPolicyCancel, prefs);
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
    decisionHandler:(void (^)(WKNavigationResponsePolicy))handler {
  handler(WKNavigationResponsePolicyCancel);
}
// A download that was granted right before the page closed.
- (void)webView:(WKWebView *)web navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)download {
  [download cancel:^(__unused NSData *rest) {}];
}
- (void)webView:(WKWebView *)web navigationResponse:(WKNavigationResponse *)response didBecomeDownload:(WKDownload *)download {
  [download cancel:^(__unused NSData *rest) {}];
}
- (void)webView:(WKWebView *)web requestMediaCapturePermissionForOrigin:(WKSecurityOrigin *)origin
    initiatedByFrame:(WKFrameInfo *)frame type:(WKMediaCaptureType)type
    decisionHandler:(void (^)(WKPermissionDecision))handler {
  handler(WKPermissionDecisionDeny);
}
- (void)webView:(WKWebView *)web requestGeolocationPermissionForOrigin:(WKSecurityOrigin *)origin
    initiatedByFrame:(WKFrameInfo *)frame decisionHandler:(void (^)(WKPermissionDecision))handler {
  handler(WKPermissionDecisionDeny);
}
@end

static WKContentWorld *channel(void) { return [NSClassFromString(@"WKContentWorld") worldWithName:@"NativeBit"]; }
static BOOL sameOrigin(NSURL *a, NSURL *b) {
  return [a.scheme isEqual:@"https"] && [b.scheme isEqual:@"https"] &&
    [a.host isEqual:b.host] && (a.port.integerValue ?: 443) == (b.port.integerValue ?: 443);
}
static NSString *key(NSString *s) { return [s componentsSeparatedByString:@"#"].firstObject ?: @""; }
static BOOL fragment(NSString *from, NSString *to) {
  return from.length && [to containsString:@"#"] && [key(from) isEqual:key(to)];
}

@interface NbWebPage : NbClosedPage <NbHostedView, WKScriptMessageHandlerWithReply>
@property WKWebView *web;
@property NbDocument *document;
@property NbLoad *pending, *ended;
@property NSMutableArray<NSString *> *messages;
@property NSMutableOrderedSet<NSString *> *allowed;
@property NSMutableSet<NSString *> *names; // Of all headers the application has loaded with.
@property NSMutableArray<NSArray *> *answers; // The number of a question and UTF-8.
@property NbQuestion *question;
@property NbFiles *files; // Only for an application that takes downloads.
// `web.URL` is the address of `started`. A request of the application takes that
// name as soon as it is sent, so from then on nothing counts as started.
@property WKNavigation *blank, *inlinePage, *started;
// A swipe gives `web.URL` its own target without a word. So `started` commits
// under that name only if its start or its response had the same one.
@property NSString *named;
@property End reason;
@property int serial, loads;
@property BOOL dirty, closed, terminated, focused, scripts;
@end

@implementation NbWebPage
+ (NSView *)newViewForWindow:(uint32_t)window packed:(uint64_t)packed instance:(uint64_t)instance {
  return [NbWebPage new];
}
- (BOOL)acceptsFirstResponder { return !_closed; }
- (BOOL)becomeFirstResponder { return [self.window makeFirstResponder:_web]; }
- (void)install:(NSString *)source world:(WKContentWorld *)world {
  [_web.configuration.userContentController addUserScript:[(WKUserScript *)[NSClassFromString(@"WKUserScript") alloc]
    initWithSource:source injectionTime:WKUserScriptInjectionTimeAtDocumentStart
    forMainFrameOnly:YES inContentWorld:world]];
}
- (void)installChannel {
  _messages = [NSMutableArray new];
  [_web.configuration.userContentController addScriptMessageHandlerWithReply:self contentWorld:channel() name:@"nb"];
  // Only the isolated world can reach the IPC endpoint. Buffer early messages
  // there until didCommit binds the document, even for a script in <head>.
  // WebKit's own queue has no useful limit, so the next message waits for the
  // answer to the last. A new token starts over: a page kept for Back can lose one.
  // A page that is left has no endpoint: stop there, or the loop never ends. One
  // that comes back drops its old messages and holds new ones for its next token.
  [self install:@"if(location.protocol==='https:'){let token,sending;const queue=[];"
    "async function pump(t){if(!t||sending===t)return;sending=t;"
    "while(token===t&&queue.length){const s=queue.shift();"
    "try{await webkit.messageHandlers.nb.postMessage([t,s])}catch{break}}"
    "if(sending===t)sending=0}"
    "addEventListener('pageshow',e=>{if(e.isTrusted&&e.persisted)queue.length=token=0},true);"
    "addEventListener('nbmessage',e=>{if(queue.length>31)return;const s=e.detail;"
    "if(typeof s==='string'&&s.length<=16384){queue.push(s);pump(token)}});"
    "globalThis.begin=t=>{token=t;pump(t)};"
    "globalThis.receive=(t,s)=>{if(token===t)dispatchEvent(new MessageEvent('message',{data:s}))}}" world:channel()];
  [self install:@"if(location.protocol==='https:')window.nativebit={postMessage(s){"
    "if(typeof s==='string'&&s.length<=16384)dispatchEvent(new CustomEvent('nbmessage',{detail:s}))}}"
    world:[NSClassFromString(@"WKContentWorld") pageWorld]];
}
// The bits of WebPage::switches.
- (BOOL)configure:(int)options {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_NOW | RTLD_LOCAL); });
  WKWebViewConfiguration *config = [NSClassFromString(@"WKWebViewConfiguration") new];
  if (!config || _web || _closed) return NO;
  if (options & 2) config.websiteDataStore = [NSClassFromString(@"WKWebsiteDataStore") nonPersistentDataStore];
  _scripts = !(options & 4);
  config.defaultWebpagePreferences.allowsContentJavaScript = _scripts;
  _web = [(WKWebView *)[NSClassFromString(@"WKWebView") alloc] initWithFrame:self.bounds configuration:config];
  if (!_web) return NO;
  _web.allowsBackForwardNavigationGestures = (options & 8) != 0;
  // For `send`. Before any script of the page, which can answer or stop the event.
  [self install:@"addEventListener('popstate',e=>{if(e.isTrusted)globalThis.nbAt=location.href},true)" world:channel()];
  if (options & 1) [self installChannel];
  if (options & 16) {
    __weak NbWebPage *weak = self;
    _files = [NbFiles new];
    _files.wake = ^{ [weak wake]; };
    _files.blocked = ^(End reason) { [weak blocked:reason]; };
  }
  _allowed = [NSMutableOrderedSet new];
  _answers = [NSMutableArray new];
  _names = [NSMutableSet new];
  _web.navigationDelegate = self;
  _web.UIDelegate = self;
  _web.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  [self addSubview:_web];
  for (NSString *key in @[@"title", @"URL", @"loading", @"canGoBack", @"canGoForward"])
    [_web addObserver:self forKeyPath:key options:0 context:NULL];
  return YES;
}
- (void)wake {
  if (!_dirty)
    [NSApp postEvent:[NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint
      modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0] atStart:NO];
  _dirty = YES;
}
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)obj change:(NSDictionary *)changes context:(void *)ctx {
  if (_closed) return;
  if ([key isEqual:@"title"] && !_web.hidden) _document.title = _web.title;
  if ([key isEqual:@"URL"]) [self readLocation];
  if (!_web.loading && (_pending.kind != Initial || _pending.html ||
      [key isEqual:@"loading"] || fragment(_document.url, _pending.url))) [self checkRequest];
  [self wake];
}
// Provisional URLs mask changes in the old document. Observe its DOM only
// until that navigation ends. The read never times out a load. It decides only
// a commit that came without an address.
- (void)readLocation {
  NbDocument *doc = _document;
  if (!doc.url.length && !doc.approved) return;
  int reading = ++doc.reading;
  [_web evaluateJavaScript:@"location.href" inFrame:nil inContentWorld:channel()
    completionHandler:^(NSString *url, NSError *error) {
      if (doc != self.document || (reading != doc.reading && !doc.approved)) return;
      if (doc.approved && url.length) [self decide:[NSURL URLWithString:url].absoluteString];
      else if (!error && !doc.approved && ![doc.url isEqual:url] && sameOrigin([NSURL URLWithString:doc.url], [NSURL URLWithString:url])) {
        doc.url = url;
        [self wake];
      }
      if (self.pending || doc.approved) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 20), dispatch_get_main_queue(), ^{
        if (doc == self.document && reading == doc.reading) [self readLocation];
      });
    }];
}
- (void)finish:(End)reason {
  if (reason && [self waiting]) _ended = _pending;
  _pending = nil;
  _reason = reason;
  if (reason && _document.refused && !_closed) _blank = [_web loadHTMLString:@"" baseURL:nil];
  [self wake];
}
// A request of the application is the application's until it starts. Until then
// nothing the page does ends it or answers for it.
- (BOOL)waiting { return _pending.kind && !_pending.started; }
// Back within a document and a load of its fragment end without a navigation. A
// page can answer such a Back with a new entry, and the target is gone at once.
// macOS 26 keeps it, and the list looks as if the page had only added an entry.
// Then only the document knows, see `send`.
- (BOOL)arrived {
  NSURL *url = _web.URL;
  WKBackForwardList *list = _web.backForwardList;
  WKBackForwardListItem *item = _pending.item;
  if (_web.loading || !_pending.navigation || !_document.url.length) return NO;
  if (item) return list.currentItem == item ? [item.URL isEqual:url] :
    ![[list.backList arrayByAddingObjectsFromArray:list.forwardList] containsObject:item];
  return _pending.kind == Initial && [_pending.url isEqual:url.absoluteString] && fragment(_document.url, _pending.url);
}
// A refused page action can displace an app load without a failure callback.
// It can also race a live process swap. Give that attempt a chance to start
// before replacing it. Further notifications must not push the deadline out.
- (void)checkRequest {
  NbLoad *load = _pending;
  if (![self waiting] || load.queued) return;
  if (load.kind != Initial || !load.navigation || load.html || fragment(_document.url, load.url))
    return [self send];
  if (load.recheck) return;
  NSObject *ticket = load.recheck = [NSObject new];
  int delay = load.recoveryMs ?: 50;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)delay * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
    if (self.pending != load || load.recheck != ticket || ![self waiting]) return;
    load.recheck = nil;
    load.recoveryMs = MIN(1000, delay * 2);
    [self send];
  });
}

- (void)send {
  NbLoad *load = _pending;
  if (![self waiting] || load.queued) return;
  if ([self arrived]) return [self finish:NoError];
  load.recheck = nil;
  load.queued = YES;
  void (^go)(void) = ^{
    load.queued = load.asked = NO;
    if (self.pending != load || ![self waiting]) return;
    self.started = nil;
    load.open++;
    WKWebView *web = self.web;
    if (load.item) [web evaluateJavaScript:[NSString stringWithFormat:
      @"if(globalThis.nbLoad!==%d){nbLoad=%d;nbAt=''}", load.number, load.number]
      inFrame:nil inContentWorld:channel() completionHandler:nil];
    if (load.html) self.inlinePage = [web loadHTMLString:load.html baseURL:nil];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:load.target ?: [NSURL URLWithString:load.url]];
    if (load.headers) request.allHTTPHeaderFields = load.headers;
    if (load.plain) request.cachePolicy = NSURLRequestReloadRevalidatingCacheData;
    load.navigation = load.html ? self.inlinePage : load.item ? [web goToBackForwardListItem:load.item] :
      load.kind == Reload && !load.plain ? [web reload] : [web loadRequest:request];
    if (!load.navigation) [self finish:LoadFailed];
  };
  if (!load.item || !load.navigation) return dispatch_async(dispatch_get_main_queue(), go);
  NSString *ask = [NSString stringWithFormat:@"globalThis.nbLoad===%d?nbAt:''", load.number];
  [_web evaluateJavaScript:ask inFrame:nil inContentWorld:channel() completionHandler:^(id at, NSError *error) {
    if (!error && self.pending == load && [self waiting] && [load.item.URL isEqual:[NSURL URLWithString:at]]) [self finish:NoError];
    go();
  }];
}
- (void)dropQuestion {
  if (_question) [self answer:_question.serial reason:Cancelled];
}
- (void)nbInvalidate {
  if (_closed) return;
  _closed = YES;
  static NbClosedPage *guard;
  if (!guard) guard = [NbClosedPage new];
  _web.navigationDelegate = guard;
  _web.UIDelegate = guard;
  if (_messages) {
    [_web.configuration.userContentController removeScriptMessageHandlerForName:@"nb" contentWorld:channel()];
    [_messages removeAllObjects];
  }
  for (NSString *key in @[@"title", @"URL", @"loading", @"canGoBack", @"canGoForward"])
    [_web removeObserver:self forKeyPath:key];
  [self dropQuestion];
  [_files close];
  [self finish:Cancelled];
  [_web stopLoading];
  [_web removeFromSuperview];
  _web = nil;
  _document = nil;
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
  _terminated = YES; [self nbInvalidate];
}
- (void)grant:(NSString *)url {
  NSString *address = key(url);
  [_allowed removeObject:address];
  if (_allowed.count >= 32) [_allowed removeObjectAtIndex:0];
  [_allowed addObject:address];
}
- (NbLoad *)begin:(NSString *)url {
  [self finish:NoError];
  _pending = [NbLoad new];
  _pending.url = url;
  _pending.number = ++_loads;
  __weak NbWebPage *weak = self;
  __weak NbLoad *load = _pending;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60LL * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (load && weak.pending == load) { [weak.web stopLoading]; [weak finish:TimedOut]; }
  });
  return _pending;
}
- (NbLoad *)request:(Action)kind url:(NSString *)url {
  NbLoad *load = [self begin:url];
  load.kind = kind;
  [self send];
  return load;
}
// The address, and a line for each header.
- (BOOL)load:(NSString *)text {
  NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
  NSString *s = lines[0];
  NSURL *url = [NSURL URLWithString:s];
  if (![url.scheme isEqual:@"https"] || ![url.absoluteString isEqual:s]) { [self finish:External]; return NO; }
  NbLoad *load = [self request:Initial url:s];
  load.approved = s;
  load.repeats = YES;
  NSMutableDictionary *headers = [NSMutableDictionary new];
  for (NSUInteger i = 1; i < lines.count; i++) {
    NSUInteger at = [lines[i] rangeOfString:@":"].location;
    headers[[lines[i] substringToIndex:at]] = [lines[i] substringFromIndex:at + 1];
  }
  load.headers = headers;
  [_names addObjectsFromArray:headers.allKeys];
  [self grant:s];
  return YES;
}
- (void)blocked:(End)reason {
  if (!_pending) { _reason = reason; [self wake]; }
}
- (BOOL)answer:(int)serial reason:(End)reason {
  NbQuestion *q = _question;
  if (!q || q.serial != serial) return NO;
  _question = nil;
  if (!reason) {
    [self grant:q.url];
    if ([self waiting]) _pending.url = _pending.approved = q.url;
    else if (q.kind == Redirect) _pending.url = q.url;
  } else if (q.kind == Redirect || [self waiting]) [self finish:reason];
  else [self blocked:reason];
  q.resolve(!reason);
  [self wake];
  return YES;
}
- (void)ask:(Action)kind url:(NSString *)url resolve:(Choice)resolve {
  [self dropQuestion];
  [_allowed removeObject:key(url)];
  NbQuestion *q = _question = [NbQuestion new];
  q.kind = kind;
  q.url = url;
  q.resolve = resolve;
  int serial = q.serial = ++_serial;
  if (!url.length || url.length > 8192 || ![url.lowercaseString hasPrefix:@"https://"]) {
    [self answer:serial reason:External]; return;
  }
  _reason = NoError;
  [self wake];
  __weak NbWebPage *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10LL * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    [weak answer:serial reason:TimedOut];
  });
}
// Whether WebKit asks for this request. It does not say so.
- (BOOL)load:(NbLoad *)load owns:(WKNavigationAction *)action get:(BOOL)get {
  WKNavigationType type = action.navigationType;
  BOOL again = type == WKNavigationTypeFormResubmitted;
  if (!load.open) return NO;
  if (load.kind == History) return (again || type == WKNavigationTypeBackForward) &&
    (_web.backForwardList.currentItem == load.item || [load.item.URL isEqual:action.request.URL]);
  if (load.kind == Reload && !load.plain) return again || type == WKNavigationTypeReload;
  return get && type == WKNavigationTypeOther && [load.url isEqual:action.request.URL.absoluteString];
}
// WebKit repeats the headers of a load with a redirect to another origin and with
// every reload, even after Back. Such a request cannot be changed, only replaced.
- (BOOL)carries:(NSURLRequest *)request {
  for (NSString *name in _names) if ([request valueForHTTPHeaderField:name]) return YES;
  return NO;
}
- (void)resend:(NSURL *)url {
  _pending.target = url;
  _pending.url = url.absoluteString;
  _pending.navigation = nil;
  _pending.started = NO;
  [self send];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    preferences:(WKWebpagePreferences *)prefs
    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))handler {
  Choice decide = ^(BOOL ok) {
    handler(ok ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel, prefs);
  };
  if (action.shouldPerformDownload && !_closed && !_web.hidden && ![self waiting] && _files.room)
    return [_files ask:Link url:action.request.URL.absoluteString then:^(BOOL ok) {
      handler(ok ? WKNavigationActionPolicyDownload : WKNavigationActionPolicyCancel, prefs);
    }];
  if (_closed || !action.targetFrame || action.shouldPerformDownload) {
    [self blocked:action.shouldPerformDownload ? Download : Popup];
    if (action.targetFrame.mainFrame) [self checkRequest];
    return decide(NO);
  }
  if (!action.targetFrame.mainFrame) {
    NSString *scheme = action.request.URL.scheme.lowercaseString;
    BOOL inside = [@[@"http", @"https", @"data", @"blob", @"about"] containsObject:scheme];
    if (!inside) [self blocked:External];
    return decide((_document.url.length || _document.approved) && inside);
  }
  NSString *url = action.request.URL.absoluteString;
  BOOL get = [action.request.HTTPMethod isEqual:@"GET"] &&
    action.navigationType != WKNavigationTypeFormSubmitted && action.navigationType != WKNavigationTypeFormResubmitted;
  if (get && [url isEqual:@"about:blank"] && (_blank || _inlinePage)) {
    prefs.allowsContentJavaScript = NO;
    return decide(YES);
  }
  prefs.allowsContentJavaScript = _scripts;
  NbLoad *load = [self waiting] ? _pending : _ended;
  BOOL own = [self load:load owns:action get:get];
  if (own) load.open--;
  if (action.navigationType == WKNavigationTypeReload && own == [self waiting] && [self carries:action.request]) {
    // Not the application's own: the menu of the page has a Reload too.
    if (!own) { [self dropQuestion]; [self request:Reload url:url]; }
    _pending.plain = YES;
    [self resend:action.request.URL];
    return decide(NO);
  }
  if ([self waiting]) {
    if (!own || load.asked) { [self checkRequest]; return decide(NO); }
    load.asked = YES;
    if ([_pending.approved isEqual:url]) {
      // This policy question arrived after the interference. A delayed
      // answer to an earlier question would not prove the same thing.
      load.recheck = nil;
      return decide(YES);
    }
    // Sent again before the application answered.
    if (_question) { _question.resolve(NO); _question = nil; }
  } else if (own) return decide(NO);
  else if (get && fragment(_document.url,url) && action.navigationType != WKNavigationTypeReload) return decide(YES);
  Action kind = [self waiting] ? _pending.kind : action.navigationType == WKNavigationTypeBackForward ? History :
    action.navigationType == WKNavigationTypeReload && (_document.approved || [_document.url isEqual:url]) ? Reload :
    _pending.navigation && [web.URL.absoluteString isEqual:url] ? Redirect : Link;
  NbLoad *sent = _pending;
  if (!sent.headers.count || !sent.started || ![self carries:action.request] ||
      sameOrigin([NSURL URLWithString:sent.approved], action.request.URL)) return [self ask:kind url:url resolve:decide];
  [self ask:kind url:url resolve:^(BOOL ok) {
    if (ok && self.pending == sent) {
      sent.headers = nil;
      sent.approved = url;
      [self resend:action.request.URL];
    }
    decide(NO);
  }];
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
    decisionHandler:(void (^)(WKNavigationResponsePolicy))handler {
  NSHTTPURLResponse *http = [response.response isKindOfClass:NSHTTPURLResponse.class] ? (id)response.response : nil;
  NSString *disposition = [[http valueForHTTPHeaderField:@"Content-Disposition"] componentsSeparatedByString:@";"].firstObject;
  disposition = [disposition.lowercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  if (_closed || !response.canShowMIMEType || [disposition isEqualToString:@"attachment"] ||
      http.statusCode == 204 || http.statusCode == 205) {
    End why = http.statusCode == 204 || http.statusCode == 205 ? NoContent : Download;
    BOOL take = !_closed && why == Download && ![self waiting] && _files.room;
    NSString *url = response.response.URL.absoluteString;
    // The address of a main document has its permission already.
    if (take && response.forMainFrame) take = !_document.refused && !_document.approved && [_allowed containsObject:key(url)];
    else if (take && !_web.hidden) return [_files ask:Link url:url then:^(BOOL ok) {
      handler(ok ? WKNavigationResponsePolicyDownload : WKNavigationResponsePolicyCancel);
    }];
    else take = NO;
    if (response.forMainFrame && ![self waiting]) [self finish:why];
    else [self blocked:why];
    return handler(take ? WKNavigationResponsePolicyDownload : WKNavigationResponsePolicyCancel);
  }
  NSString *url = response.response.URL.absoluteString;
  if (response.forMainFrame) _named = key(url);
  BOOL ok = response.forMainFrame ? [_allowed containsObject:key(url)] ||
    ([url isEqual:@"about:blank"] && (_blank || _inlinePage)) : _document.url.length || _document.approved;
  if (!ok && response.forMainFrame && _pending && ![self waiting]) [self finish:Denied];
  handler(ok ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel);
}
- (void)webView:(WKWebView *)web navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)download {
  [_files adopt:download];
}
- (void)webView:(WKWebView *)web navigationResponse:(WKNavigationResponse *)response didBecomeDownload:(WKDownload *)download {
  [_files adopt:download];
}
- (WKWebView *)webView:(WKWebView *)web createWebViewWithConfiguration:(WKWebViewConfiguration *)config
    forNavigationAction:(WKNavigationAction *)action windowFeatures:(WKWindowFeatures *)features {
  [self blocked:Popup]; return nil;
}
- (void)webView:(WKWebView *)web didStartProvisionalNavigation:(WKNavigation *)navigation {
  // stopLoading can come too late for a request that is about to start.
  if (navigation == _ended.navigation && !_pending.kind) return [web stopLoading];
  // A grant need not result in a navigation (e.g. two clicks in one task).
  if (_pending.navigation == navigation) {
    _pending.recheck = nil;
    _pending.started = YES;
  }
  if (![self waiting]) {
    _started = navigation;
    _named = key(web.URL.absoluteString);
    if (_pending.navigation != navigation && _blank != navigation)
      [self begin:web.URL.absoluteString].navigation = navigation;
  }
  [self readLocation];
}
- (void)cover {
  // AppKit takes the keyboard focus from a view that is hidden.
  NSView *first = (id)self.window.firstResponder;
  if ([first isKindOfClass:NSView.class] && [first isDescendantOf:_web]) _focused = YES;
  _web.hidden = YES;
  [_web setAllMediaPlaybackSuspended:YES completionHandler:nil];
}
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation {
  int generation = _document.generation + 1;
  NbDocument *doc = _document = [NbDocument new];
  doc.generation = generation;
  [_messages removeAllObjects];
  if (_blank && navigation == _blank) { _blank = nil; [self wake]; return [self send]; }
  BOOL local = _inlinePage && navigation == _inlinePage;
  if (local) _inlinePage = nil;
  if (!_pending || navigation == _pending.navigation) [self finish:NoError];
  else [self wake];
  if (local) [self decide:@""];
  else if (navigation == _started && [_named isEqual:key(web.URL.absoluteString)]) [self decide:web.URL.absoluteString];
  else { doc.approved = [_allowed copy]; [self cover]; [self readLocation]; [self send]; }
}
// The only place that shows a document and gives it a channel. The address is
// its own, or empty for inline HTML.
- (void)decide:(NSString *)url {
  WKWebView *web = _web;
  NbDocument *doc = _document;
  // The application has seen this generation without an address.
  if (doc.approved) doc.generation++;
  BOOL ok = [doc.approved ?: _allowed containsObject:key(url)];
  doc.approved = nil;
  if (!ok && ![url isEqual:@""]) {
    [self cover];
    doc.refused = YES;
    // The application's own request goes on and replaces this document.
    if (_pending.kind) return [self wake];
    [self dropQuestion];
    [web stopLoading];
    return [self finish:Denied];
  }
  doc.url = url;
  doc.title = web.title;
  if (web.hidden) [web setAllMediaPlaybackSuspended:NO completionHandler:nil];
  web.hidden = NO;
  if (_focused && self.window.firstResponder == self.window) [self.window makeFirstResponder:web];
  _focused = NO;
  [self wake];
  if (!_messages || !doc.url.length) return;
  doc.token = NSUUID.UUID.UUIDString;
  // Another page may have replaced this one since its address was read.
  [web callAsyncJavaScript:@"if(new URL(u).origin===location.origin)globalThis.begin?.(t)"
    arguments:@{@"t":doc.token, @"u":url} inFrame:nil inContentWorld:channel() completionHandler:nil];
}
- (void)reply:(int)question text:(NSString *)text {
  if (_closed) return;
  NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData dataWithBytes:"e" length:1]; // Nil for half a surrogate pair.
  [_answers addObject:@[@(question), data.mutableCopy]];
  [self wake];
}
// A question of the application, in a world apart from the page and the channel.
- (void)run:(NSString *)script question:(int)question {
  // WebKit forgets a world that nobody holds, and with it all that it keeps.
  static WKContentWorld *world;
  if (!world) world = [NSClassFromString(@"WKContentWorld") worldWithName:@"NativeBit app"];
  __weak NbWebPage *weak = self;
  [_web callAsyncJavaScript:[@"return " stringByAppendingString:script] arguments:nil inFrame:nil inContentWorld:world
    completionHandler:^(id value, NSError *error) {
      NSString *why = error.userInfo[@"WKJavaScriptExceptionMessage"];
      if ([value isKindOfClass:NSString.class]) [weak reply:question text:value];
      // The script catches the rest. Otherwise its document is gone, which is reported
      // on its own, or its promise can never settle.
      else if ([why hasPrefix:@"SyntaxError"]) [weak reply:question text:[@"e" stringByAppendingString:why]];
    }];
}
- (int)passAnswer:(int32_t *)meta out:(uint8_t *)out {
  NSArray *answer = _answers.firstObject;
  if (!answer) return 0;
  NSMutableData *data = answer[1];
  const NSUInteger count = MIN(data.length, 196608);
  [data getBytes:out length:count];
  [data replaceBytesInRange:NSMakeRange(0, count) withBytes:NULL length:0];
  meta[0] = [answer[0] intValue];
  meta[1] = data.length > 0;
  meta[3] = 0;
  meta[4] = (int)count;
  if (!data.length) [_answers removeObjectAtIndex:0];
  return 16;
}
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m
    replyHandler:(void (^)(id, NSString *))reply {
  reply(nil, nil);
  NbDocument *doc = _document;
  if (!doc.token || m.webView != _web || !m.frameInfo.mainFrame ||
      ![m.body isKindOfClass:NSArray.class] || [m.body count] != 2) return;
  NSArray *body = m.body;
  if (![doc.token isEqual:body[0]] || ![body[1] isKindOfClass:NSString.class] ||
      [body[1] length] > 16384 || _messages.count >= 32) return;
  WKSecurityOrigin *o = m.frameInfo.securityOrigin;
  NSURL *url = [NSURL URLWithString:doc.url];
  if (![o.protocol isEqual:@"https"] || ![o.host isEqual:url.host] ||
      (o.port ?: 443) != (url.port.integerValue ?: 443)) return;
  [_messages addObject:body[1]];
  [self wake];
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)nav withError:(NSError *)error {
  if (!nav || nav != _pending.navigation) return;
  BOOL cancelled = error.code == NSURLErrorCancelled;
  // A page that interrupts a load after its start gets away with it only once.
  if (cancelled && _pending.repeats && [_allowed containsObject:key(_pending.approved)]) {
    _pending.repeats = _pending.started = NO;
    _pending.url = _pending.approved;
  }
  if (cancelled && [self waiting]) [self send];
  else [self finish:cancelled ? Cancelled : LoadFailed];
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)nav withError:(NSError *)error {
  [self webView:web didFailNavigation:nav withError:error];
}
@end

int64_t nb_web_attach(int64_t window, uint64_t instance, int options) {
  @autoreleasepool {
    NbWebPage *page = (id)nb_views_content(window, instance);
    if (![page isKindOfClass:NbWebPage.class] || ![page configure:options]) return 0;
    return (int64_t)CFBridgingRetain(page);
  }
}
void nb_web_close(int64_t handle) {
  @autoreleasepool {
    [(NbWebPage *)CFBridgingRelease((void *)handle) nbInvalidate];
  }
}
int32_t nb_web_next(int64_t handle, int32_t *meta, uint8_t *out) {
  @autoreleasepool {
    NbWebPage *page = (__bridge NbWebPage *)(void *)handle;
    if (page.terminated) return 1;
    if (page.closed) return 0;
    meta[0] = page.document.generation;
    if (page.dirty) {
      page.dirty = NO;
      meta[1] = page.reason;
      meta[2] = (page.pending != nil || page.question != nil) | (page.web.canGoBack << 1) | (page.web.canGoForward << 2);
      meta[3] = copyString(page.document.url, out);
      meta[4] = copyString(page.document.title, out + meta[3]);
      meta[5] = copyString(page.question.url ?: ([page.pending.url isEqual:@"about:blank"] ? @"" : page.pending.url), out + meta[3] + meta[4]);
      return 9;
    }
    if (page.question && !page.question.delivered) {
      meta[1] = page.question.serial;
      meta[3] = copyString(page.question.url, out);
      page.question.delivered = YES;
      return page.question.kind;
    }
    int file = [page.files next:meta out:out];
    if (file) return file;
    if (page.messages.count) {
      meta[3] = copyString(page.messages.firstObject, out);
      [page.messages removeObjectAtIndex:0];
      return 10;
    }
    return [page passAnswer:meta out:out];
  }
}
int32_t nb_web_command(int64_t handle, int op, int n, int serial, const uint16_t *text, int count) {
  @autoreleasepool {
    NbWebPage *page = (__bridge NbWebPage *)(void *)handle;
    if (!page || page.closed) return 0;
    NSString *s = [[NSString alloc] initWithCharacters:text length:count];
    if (op >= 11 && op <= 13) return [page.files command:op file:n flag:serial != 0 path:s];
    WKWebView *web = page.web;
    WKBackForwardListItem *item = op == 4 ? web.backForwardList.backItem : web.backForwardList.forwardItem;
    if ((op == 4 || op == 5) && !item) return 0;
    if (op == 10 && !fragment(page.document.url,s)) return 0;
    if (op == 1 || op == 2 || (op >= 4 && op <= 7) || (op == 10 && page.waiting)) {
      if (page.pending || op == 7) [web stopLoading];
      [page dropQuestion];
      if (page.pending) [page finish:Cancelled];
    }
    if (op == 9 || op == 10) page.pending.repeats = NO;
    switch (op) {
      case 1: return [page load:s];
      case 2: [page request:Initial url:@"about:blank"].html = s; return 1;
      case 3: {
        NbDocument *doc = page.document;
        if (doc.generation != n || !doc.token || doc.outgoing >= 32 || s.length > 16384) return 0;
        doc.outgoing++;
        [web callAsyncJavaScript:@"globalThis.receive?.(t,s)" arguments:@{@"s":s, @"t":doc.token} inFrame:nil
           inContentWorld:channel() completionHandler:^(__unused id result, __unused NSError *error) { doc.outgoing--; }];
        return 1;
      }
      case 4: case 5: [page request:History url:item.URL.absoluteString].item = item; return 1;
      case 6: [page request:Reload url:page.document.url]; return 1;
      case 7: return 1;
      case 8: return [page answer:serial reason:n];
      case 9:
        if ([key(page.question.url) isEqual:key(s)]) [page dropQuestion];
        if (s.length && [key(page.pending.url) isEqual:key(s)]) { [web stopLoading]; [page finish:n]; }
        [page.allowed removeObject:key(s)];
        [page blocked:n];
        return 0;
      case 10:
        [web callAsyncJavaScript:@"if(location.href.split('#')[0]===u.split('#')[0])location.hash=u.slice(u.indexOf('#'))"
            arguments:@{@"u":s} inFrame:nil inContentWorld:channel() completionHandler:nil];
        return 1;
      case 14:
        // Another document has its own report on the way, and that ends the question.
        if (page.document.generation == n && page.document.url.length) [page run:s question:serial];
        return 1;
      case 15: {
        __weak NbWebPage *weak = page;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)n * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
          [weak reply:serial text:@"t"];
        });
        return 1;
      }
    }
    return 0;
  }
}
