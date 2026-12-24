#include <fcntl.h>
static int nb_begin_drag(NbMetalView *,NSArray *);

@interface NbExport : NSObject<NSFilePromiseProviderDelegate> {
@public
  __weak NbAppContext *app;
  NSString *name;
  NSOperationQueue *queue;
  NSURL *destination;
  void (^complete)(NSError *);
  BOOL accepted;
  int result;
}
- (void)ended:(BOOL)copied;
@end
@implementation NbExport
- (void)wake {
  dispatch_async(dispatch_get_main_queue(), ^{
    NbAppContext *a=self->app;
    if (a) nb_apple_notify_surface_changed(a);
  });
}
- (void)finish:(int)code {
  @synchronized(self) {
    if (result) return;
    result=code;
    void (^cb)(NSError *)=complete;
    complete=nil;
    if (cb) [queue addOperationWithBlock:^{
      cb(code==2 ? nil : [NSError errorWithDomain:NSCocoaErrorDomain
          code:code==-2 ? NSUserCancelledError : NSFileWriteUnknownError userInfo:nil]);
    }];
  }
  [self wake];
}
- (void)ended:(BOOL)copied {
  if (!copied) { [self finish:-2]; return; }
  @synchronized(self) { accepted=YES; }
  [self wake];
  __weak NbExport *weak=self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,60LL*NSEC_PER_SEC),dispatch_get_main_queue(),^{
    NbExport *p=weak;
    if (p) @synchronized(p) { if (!p->destination) [p finish:-2]; }
  });
}
- (NSOperationQueue *)operationQueueForFilePromiseProvider:(NSFilePromiseProvider *)provider {
  return queue;
}
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type {
  return name;
}
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url
         completionHandler:(void (^)(NSError *))completion {
  @synchronized(self) {
    if (!result && !destination && url.isFileURL) {
      destination=url;
      complete=[completion copy];
      [self wake];
      return;
    }
  }
  completion([NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
}
- (void)send:(NSString *)path {
  [queue addOperationWithBlock:^{
    NSURL *url=self->destination;
    int src=path.isAbsolutePath ? open(path.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_NONBLOCK) : -1;
    struct stat st;
    int dst=src>=0 && !fstat(src,&st) && S_ISREG(st.st_mode) ?
        open(url.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL,0600) : -1;
    ssize_t n=-1;
    if (dst>=0) {
      uint8_t bytes[65536];
      for (;;) {
        @synchronized(self) { if (self->result) break; }
        n=read(src,bytes,sizeof(bytes));
        if (n<=0 || write(dst,bytes,n)!=n) break;
      }
      if (close(dst)) n=-1;
    }
    if (src>=0) close(src);
    [self finish:n==0 ? 2 : -1];
    if (dst>=0 && self->result!=2) unlink(url.fileSystemRepresentation);
  }];
}
@end

int64_t nb_offer(int64_t key,int op,uint32_t wid,const uint16_t *name,int n,
                 const uint16_t *type,int t,int64_t size) {
  (void)size;
  if (op==2) {
    if (!key || !nb_offer_name(name,n)) return 0;
    NbAppContext *app=(__bridge NbAppContext *)(void *)key;
    NbMetalView *view=app.windows[@(wid)].metalView;
    if (!view || view.exporting) return 0;
    NbExport *p=[NbExport new];
    p->app=app;
    p->name=[NSString stringWithCharacters:name length:n];
    p->queue=[NSOperationQueue new];
    p->queue.maxConcurrentOperationCount=1;
    UTType *kind=t ? [UTType typeWithIdentifier:[NSString stringWithCharacters:type length:t]] :
                     [UTType typeWithFilenameExtension:p->name.pathExtension];
    if (![kind conformsToType:UTTypeData]) kind=UTTypeData;
    NSFilePromiseProvider *provider=[[NSFilePromiseProvider alloc] initWithFileType:kind.identifier delegate:p];
    provider.userInfo=p;
    view.exporting=p;
    if (nb_begin_drag(view,@[provider])!=1) { view.exporting=nil; return 0; }
    return (int64_t)CFBridgingRetain(p);
  }
  NbExport *p=(__bridge NbExport *)(void *)key;
  if (op<0) {
    [p finish:-2];
    CFRelease((CFTypeRef)key);
    return 0;
  }
  @synchronized(p) {
    if (p->result) return p->result;
    if (!p->accepted || !p->destination) return 0;
    if (op==1) [p send:[NSString stringWithCharacters:name length:n]];
    return 1;
  }
}
