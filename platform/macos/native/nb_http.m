#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#define NB_HTTP_IMPLEMENTATION
#include "../../common/nb_http.h"

// The task retains the worker through its last delegate callback. The UI
// holds a separate slot reference and never waits for the delegate queue.
@interface NBHTTPWork : NSObject {
@public
  NbHttpSlot *slot;
  NSURLRequest *current;
  __weak NSURLSessionDataTask *task;
  dispatch_queue_t queue;
  dispatch_source_t timer;
}
@end

@implementation NBHTTPWork
- (void)dealloc {
  if (timer) dispatch_source_cancel(timer);
  http_release(slot);
}
@end

static void http_drop_block(void *owner) { CFRelease(owner); }

static void http_copy_block(void *owner, size_t offset, size_t size, uint8_t *out) {
  [(__bridge NSData *)owner getBytes:out range:NSMakeRange(offset, size)];
}

static char jobKey;
static NBHTTPWork *job(NSURLSessionTask *task) {
  return objc_getAssociatedObject(task, &jobKey);
}

static void schedule(NBHTTPWork *w) {
  NbHttpSlot *s = w->slot;
  int64_t when = s->paused ? s->deadline : MIN(s->deadline, s->due);
  dispatch_time_t fire = when == INT64_MAX ? DISPATCH_TIME_FOREVER :
      dispatch_time(DISPATCH_TIME_NOW, MAX(0, when - http_now()) * NSEC_PER_MSEC);
  dispatch_source_set_timer(w->timer, fire, DISPATCH_TIME_FOREVER, NSEC_PER_MSEC);
}

static void http_control(NbHttpSlot *s, bool cancel) {
  if (!s->work) return;
  NBHTTPWork *w = (__bridge NBHTTPWork *)s->work;
  if (!cancel) {
    schedule(w);
    if (s->paused) return; // Suspend inline after the receive callback drops the lock.
  }
  dispatch_async(w->queue, ^{
    if (cancel) [w->task cancel];
    else [w->task resume];
  });
}

static void http_session_close(void *handle) {
  NSURLSession *session = CFBridgingRelease(handle);
  dispatch_async(session.delegateQueue.underlyingQueue, ^{ [session invalidateAndCancel]; });
}

static int failure(NSError *e) {
  if (!e) return HTTP_DONE;
  if (![e.domain isEqualToString:NSURLErrorDomain]) return HTTP_NETWORK;
  switch (e.code) {
    case NSURLErrorSecureConnectionFailed:
    case NSURLErrorServerCertificateHasBadDate:
    case NSURLErrorServerCertificateUntrusted:
    case NSURLErrorServerCertificateHasUnknownRoot:
    case NSURLErrorServerCertificateNotYetValid:
    case NSURLErrorClientCertificateRejected:
    case NSURLErrorClientCertificateRequired: return HTTP_TLS;
    case NSURLErrorCannotParseResponse:
    case NSURLErrorBadServerResponse:
    case NSURLErrorCannotDecodeContentData: return HTTP_PROTOCOL;
    case NSURLErrorBadURL:
    case NSURLErrorUnsupportedURL: return HTTP_INVALID;
    default: return HTTP_NETWORK;
  }
}

static int head(NbHttpSlot *s, NSHTTPURLResponse *response, bool hop) {
  if (![response isKindOfClass:NSHTTPURLResponse.class] ||
      response.statusCode < 200 || response.statusCode > 599) return HTTP_PROTOCOL;
  NSDictionary *headers = response.allHeaderFields;
  // A broken status line can be reinterpreted as HTTP/0.9. CFNetwork
  // synthesizes a 200 with only Date and Max-Age: 0 and no framing.
  if (response.statusCode == 200 && response.expectedContentLength < 0 &&
      headers.count == 2 && headers[@"Date"] && [headers[@"Max-Age"] isEqual:@"0"] &&
      ![headers[@"Date"] containsString:@","] && ![headers[@"Date"] hasSuffix:@"GMT"])
    return HTTP_PROTOCOL;
  NSMutableData *bytes = [NSMutableData data];
  int64_t left = s->head_limit;
  bool encoded = false;
  for (NSString *name in headers) {
    NSString *value = headers[name];
    NSString *key = name.lowercaseString;
    if ([key isEqual:@"set-cookie"]) continue;
    if ([key isEqual:@"content-encoding"]) encoded = true;
    left -= 4 + [name lengthOfBytesUsingEncoding:NSUTF8StringEncoding] +
                  [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (left < 0) return HTTP_LIMIT;
    if ([value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location != NSNotFound)
      return HTTP_PROTOCOL;
    [bytes appendData:[[NSString stringWithFormat:@"%@:%@\n", name, value]
                       dataUsingEncoding:NSUTF8StringEncoding]];
  }
  if (hop) {
    s->head_limit = (int)left;
    if (s->limit >= 0 && response.expectedContentLength > 0) {
      if (response.expectedContentLength > s->limit) return HTTP_LIMIT;
      s->limit -= response.expectedContentLength;
    }
    return 0;
  }
  if (nb_is_redirect((int)response.statusCode)) return HTTP_REDIRECT;
  // On 304 the advertised length describes the stored representation.
  if (!encoded && response.statusCode != 304) s->expected = response.expectedContentLength;
  if (s->limit >= 0 && s->expected > s->limit) return HTTP_LIMIT;
  if (bytes.length) {
    s->headers = malloc(bytes.length);
    if (!s->headers) return HTTP_LIMIT;
    memcpy(s->headers, bytes.bytes, bytes.length);
    s->header_size = bytes.length;
  }
  s->status = (int)response.statusCode;
  s->due = http_now() + s->idle;
  http_ready(s);
  return 0;
}

@interface NBHTTPDelegate : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, strong) dispatch_queue_t worker;
@end

static int port(NSURL *url) {
  return url.port ? url.port.intValue : [url.scheme.lowercaseString isEqual:@"https"] ? 443 : 80;
}

@implementation NBHTTPDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))reply {
  BOOL trust = [challenge.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust];
  reply(trust ? NSURLSessionAuthChallengePerformDefaultHandling :
                NSURLSessionAuthChallengeRejectProtectionSpace, nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))reply {
  NBHTTPWork *w = job(task);
  NbHttpSlot *s = w->slot;
  NSURLRequest *old = w->current;
  NSURL *a = old.URL, *b = request.URL;
  BOOL tls = [b.scheme.lowercaseString isEqual:@"https"];
  BOOL same = [a.scheme.lowercaseString isEqual:b.scheme.lowercaseString] &&
      [a.host.lowercaseString isEqual:b.host.lowercaseString] && port(a) == port(b);
  NSString *location = [response valueForHTTPHeaderField:@"Location"];
  BOOL valid = (tls || [b.scheme.lowercaseString isEqual:@"http"]) && b.host.length &&
      !b.user && !b.password && b.absoluteString.length <= 8192 && location.length &&
      ![location containsString:@"\\"];
  int action = valid ? nb_redirect((int)response.statusCode, s->hops,
      [a.scheme.lowercaseString isEqual:@"https"], tls, same, old.HTTPMethod.UTF8String,
      (int)old.HTTPBody.length, s->upload_left) : HTTP_REDIRECT;
  HTTP_LOCK(s->port);
  int error = action < 0 ? action : head(s, response, true);
  if (!error) error = http_timeout(s, http_now());
  if (error) http_end(s, error);
  bool stop = s->cancelled || s->end;
  if (!stop) { s->due = http_now() + s->idle; schedule(w); }
  HTTP_UNLOCK(s->port);
  if (stop) { reply(nil); return; }
  NSMutableURLRequest *next = [NSMutableURLRequest requestWithURL:b];
  next.HTTPMethod = (action & HTTP_GET) ? @"GET" : old.HTTPMethod;
  if (!(action & HTTP_GET)) next.HTTPBody = old.HTTPBody;
  for (NSString *key in old.allHTTPHeaderFields)
    if (nb_keep_header(action, key.UTF8String))
      [next setValue:old.allHTTPHeaderFields[key] forHTTPHeaderField:key];
  s->hops--;
  s->upload_left -= (int)next.HTTPBody.length;
  w->current = next;
  reply(next);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didSendBodyData:(int64_t)sent totalBytesSent:(int64_t)uploaded
    totalBytesExpectedToSend:(int64_t)expected {
  NbHttpSlot *s = job(task)->slot;
  HTTP_LOCK(s->port);
  if (!s->cancelled && !s->end && sent > 0) {
    s->uploaded += sent;
    s->progress = true;
    s->due = http_now() + s->idle;
    http_ready(s);
  }
  HTTP_UNLOCK(s->port);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))reply {
  NbHttpSlot *s = job(task)->slot;
  HTTP_LOCK(s->port);
  if (!s->end && !s->cancelled) {
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    int error = [job(task)->current valueForHTTPHeaderField:@"Accept-Encoding"] &&
        [http isKindOfClass:NSHTTPURLResponse.class] && [http valueForHTTPHeaderField:@"Content-Encoding"]
        ? HTTP_PROTOCOL : head(s, http, false);
    if (error) http_end(s, error);
  }
  bool stop = s->end || s->cancelled;
  HTTP_UNLOCK(s->port);
  reply(stop ? NSURLSessionResponseCancel : NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
    didReceiveData:(NSData *)data {
  NbHttpSlot *s = job(task)->slot;
  HTTP_LOCK(s->port);
  bool wasPaused = s->paused;
  if (!s->end && !s->cancelled) http_append(s, (void *)CFBridgingRetain(data), data.length);
  bool pause = !wasPaused && s->paused;
  bool stop = s->end || s->cancelled;
  HTTP_UNLOCK(s->port);
  if (stop) [task cancel];
  else if (pause) [task suspend];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
  NBHTTPWork *w = job(task);
  NbHttpSlot *s = w->slot;
  dispatch_source_cancel(w->timer);
  HTTP_LOCK(s->port);
  s->work = NULL;
  int code = failure(error);
  if (code == HTTP_DONE && s->expected >= 0 && s->downloaded != s->expected) code = HTTP_NETWORK;
  http_end(s, code);
  HTTP_UNLOCK(s->port);
  objc_setAssociatedObject(task, &jobKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
@end

int64_t nb_http_new(void) {
  @autoreleasepool {
    NbHttpPort *p = calloc(1, sizeof(*p));
    if (!p) return 0;
    p->refs = 1;
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.HTTPCookieStorage = nil;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.URLCache = nil;
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
    config.timeoutIntervalForRequest = config.timeoutIntervalForResource = INT32_MAX;
    NSOperationQueue *delegate = [NSOperationQueue new];
    delegate.maxConcurrentOperationCount = 1;
    NBHTTPDelegate *handler = [NBHTTPDelegate new];
    handler.worker = dispatch_queue_create("nativebit.http", DISPATCH_QUEUE_SERIAL);
    delegate.underlyingQueue = handler.worker;
    p->session = (void *)CFBridgingRetain([NSURLSession sessionWithConfiguration:config
        delegate:handler delegateQueue:delegate]);
    return (int64_t)(uintptr_t)p;
  }
}

static NSMutableURLRequest *build(NSString *text, NSData *body) {
  NSArray<NSString *> *fields = [text componentsSeparatedByString:@"\n"];
  NSURL *url = [NSURL URLWithString:fields[1]];
  if (!url.host.length || url.user || url.password) return nil;
  NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
  req.HTTPMethod = fields[0];
  if (body.length) req.HTTPBody = body;
  for (NSUInteger i = 2; i < fields.count; ++i) {
    NSString *line = fields[i];
    if (!line.length) continue;
    NSUInteger colon = [line rangeOfString:@":"].location;
    NSString *value = [line substringFromIndex:colon + 1];
    // CFNetwork serializes HTTP/1 fields as Latin-1 octets.
    if (![value canBeConvertedToEncoding:NSASCIIStringEncoding])
      value = [[NSString alloc] initWithData:[value dataUsingEncoding:NSUTF8StringEncoding]
                                   encoding:NSISOLatin1StringEncoding];
    [req addValue:value forHTTPHeaderField:[line substringToIndex:colon]];
  }
  return req;
}

int64_t nb_http_start(int64_t handle, const uint8_t *text, int32_t size, const uint8_t *body,
                      int32_t length, int32_t limit, int32_t head_limit, int32_t idle,
                      int32_t total, int32_t redirects, int32_t upload) {
  @autoreleasepool {
    NbHttpPort *p = (NbHttpPort *)(uintptr_t)handle;
    NSURLSession *session = (__bridge NSURLSession *)p->session;
    NbHttpSlot *s = http_slot(p, limit, head_limit, idle, total);
    if (!s) return 0;
    s->hops = redirects;
    s->upload_left = upload - length;
    NSString *fields = [[NSString alloc] initWithBytes:text length:size encoding:NSUTF8StringEncoding];
    NSData *payload = [NSData dataWithBytes:body length:length];
    NBHTTPWork *w = [NBHTTPWork new];
    w->slot = s;
    w->queue = session.delegateQueue.underlyingQueue;
    dispatch_async(w->queue, ^{
      NSMutableURLRequest *request = build(fields, payload);
      HTTP_LOCK(p);
      bool stop = s->cancelled;
      if (!request) http_end(s, HTTP_INVALID);
      HTTP_UNLOCK(p);
      if (stop || !request) return;
      NSURLSessionDataTask *task = [session dataTaskWithRequest:request];
      w->current = request;
      w->task = task;
      objc_setAssociatedObject(task, &jobKey, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      w->timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, w->queue);
      __weak NBHTTPWork *weak = w;
      dispatch_source_set_event_handler(w->timer, ^{
        NBHTTPWork *work = weak;
        if (!work) return;
        HTTP_LOCK(p);
        int code = http_timeout(s, http_now());
        if (code) http_end(s, code);
        else if (!s->end && !s->cancelled) schedule(work);
        HTTP_UNLOCK(p);
        if (code) [work->task cancel];
      });
      HTTP_LOCK(p);
      schedule(w);
      dispatch_resume(w->timer);
      s->work = (__bridge void *)w;
      stop = s->cancelled;
      HTTP_UNLOCK(p);
      if (stop) [task cancel];
      else [task resume];
    });
    return (int64_t)(uintptr_t)s;
  }
}
