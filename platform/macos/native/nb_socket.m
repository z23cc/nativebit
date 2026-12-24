#import <Foundation/Foundation.h>
#include "../../common/nb_services.h"

@interface NBSocket : NSObject <NSURLSessionWebSocketDelegate> {
@public
  NSURLSessionWebSocketTask *task;
  NSURLSession *session;
  int64_t queue;
  int ticket, kind, end, pending, count, closing;
  BOOL dirty, opened;
  NSData *value, *reason, *closeReason;
}
@end
@implementation NBSocket
- (void)wake {
  if (ticket) { nb_services_done(queue,ticket,0); ticket=0; dirty=NO; }
  else dirty=YES;
}
- (void)finish:(int)code reason:(NSData *)data {
  @synchronized(self) {
    if (end) return;
    end=code; reason=data; [self wake];
  }
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didReceiveChallenge:(NSURLAuthenticationChallenge *)c
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))reply {
  reply([c.protectionSpace.authenticationMethod isEqual:NSURLAuthenticationMethodServerTrust] ?
    NSURLSessionAuthChallengePerformDefaultHandling : NSURLSessionAuthChallengeRejectProtectionSpace,nil);
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t willPerformHTTPRedirection:(NSHTTPURLResponse *)r
    newRequest:(NSURLRequest *)request completionHandler:(void (^)(NSURLRequest *))reply {
  [self finish:-4 reason:nil]; reply(nil);
}
- (void)URLSession:(NSURLSession *)s webSocketTask:(NSURLSessionWebSocketTask *)t didOpenWithProtocol:(NSString *)p {
  @synchronized(self) {
    if (end) return;
    opened=YES; kind=3; value=[p dataUsingEncoding:NSUTF8StringEncoding]; [self wake];
  }
}
- (void)URLSession:(NSURLSession *)s webSocketTask:(NSURLSessionWebSocketTask *)t
    didCloseWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)data {
  [self finish:code ? (int)code : 1005 reason:data];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)error {
  NSInteger n=error.code;
  if ([error.domain isEqual:NSPOSIXErrorDomain] && (n==EMSGSIZE || n==EPROTO)) return [self finish:n==EMSGSIZE ? -3 : -7 reason:nil];
  int code=n==NSURLErrorTimedOut ? -2 : n<=-1200 && n>=-1206 ? -6 :
    n==NSURLErrorDataLengthExceedsMaximum ? -3 : n==NSURLErrorCannotDecodeContentData ? -7 : -5;
  [self finish:task.closeCode ? (int)task.closeCode : code reason:task.closeReason];
}
- (void)closeIfDrained {
  if (!end && closing && !count) [task cancelWithCloseCode:closing reason:closeReason];
}
- (void)read {
  [task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *m,NSError *error) {
    if (error) return; // didComplete or didClose owns termination.
    NSData *b=m.data ?: [m.string dataUsingEncoding:NSUTF8StringEncoding];
    @synchronized(self) {
      if (!self->end) { self->kind=m.data ? 2 : 1; self->value=b; [self wake]; }
    }
  }];
}
@end

int64_t nb_ws_open(const unichar *s,int n,int limit,int timeout) {
  NSArray<NSString *> *lines=[[[NSString alloc] initWithCharacters:s length:n] componentsSeparatedByString:@"\n"];
  NSURL *url=[NSURL URLWithString:lines[0]];
  if (!url.host.length || url.user || url.password) return 0;
  NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:url];
  if (lines[1].length) [req setValue:lines[1] forHTTPHeaderField:@"Sec-WebSocket-Protocol"];
  for (NSUInteger i=2;i<lines.count;i++) {
    NSUInteger j=[lines[i] rangeOfString:@":"].location;
    [req addValue:[lines[i] substringFromIndex:j+1] forHTTPHeaderField:[lines[i] substringToIndex:j]];
  }
  NBSocket *w=[NBSocket new];
  NSURLSessionConfiguration *c=NSURLSessionConfiguration.ephemeralSessionConfiguration;
  c.timeoutIntervalForRequest=24*60*60;
  c.HTTPCookieStorage=nil; c.HTTPShouldSetCookies=NO; c.URLCredentialStorage=nil; c.URLCache=nil;
  w->session=[NSURLSession sessionWithConfiguration:c delegate:w delegateQueue:nil];
  w->task=[w->session webSocketTaskWithRequest:req];
  w->task.maximumMessageSize=limit;
  __weak NBSocket *weak=w;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)timeout*NSEC_PER_MSEC),dispatch_get_global_queue(0,0),^{
    NBSocket *v=weak;
    if (v) @synchronized(v) { if (!v->opened) [v finish:-2 reason:nil]; }
  });
  [w->task resume];
  return (int64_t)CFBridgingRetain(w);
}
#define WS NBSocket *w=(__bridge NBSocket *)(void *)h; @synchronized(w)
void nb_ws_arm(int64_t h,int64_t q,int t) {
  WS { nb_services_hold(q); w->queue=q; w->ticket=t; if (w->dirty) [w wake]; }
}
int nb_ws_head(int64_t h,int *size) {
  WS { *size=(int)(w->kind ? w->value : w->reason).length; return w->kind ?: w->end; }
}
void nb_ws_copy(int64_t h,void *out) {
  WS { NSData *d=w->kind ? w->value : w->reason; [d getBytes:out length:d.length]; }
}
int nb_ws_control(int64_t h,int k,const void *b,int n) {
  WS {
    if (!k) return w->pending;
    if (k==-1) { w->end=-5; [w wake]; [w->session invalidateAndCancel]; CFRelease((CFTypeRef)h); return 0; }
    if (k==-2) { w->kind=0; w->value=nil; if (!w->end) [w read]; return 0; }
    if (w->end) return -1;
    NSData *d=[NSData dataWithBytes:b length:n];
    if (k>=1000) {
      w->closing=k; w->closeReason=d;
      [w closeIfDrained];
      __weak NBSocket *weak=w;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC),dispatch_get_global_queue(0,0),^{
        [weak finish:-2 reason:nil];
      });
      return 0;
    }
    if (w->count>=1024) return -9;
    w->pending+=n; w->count++;
    NSURLSessionWebSocketMessage *m=k==2 ? [[NSURLSessionWebSocketMessage alloc] initWithData:d] :
      [[NSURLSessionWebSocketMessage alloc] initWithString:[[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]];
    [w->task sendMessage:m completionHandler:^(NSError *e) {
      @synchronized(w) {
        w->pending-=n; w->count--;
        if (e) [w finish:-5 reason:nil]; else [w closeIfDrained];
      }
    }];
    return 0;
  }
}
