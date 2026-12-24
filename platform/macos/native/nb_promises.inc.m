#include "../../common/nb_promises.h"
#include <sys/stat.h>

@interface NbPromise : NSObject {
@public
  __weak NbAppContext *app;
  NSArray<NSFilePromiseReceiver *> *sources;
  NSMutableArray<NSString *> *types;
  NSMutableArray *results;
  NSURL *root, *inbox;
  NSOperationQueue *queue;
  int64_t left;
  NSUInteger finished;
  BOOL stopped;
  NbIdle idle;
}
@end
@implementation NbPromise
- (void)wake {
  dispatch_async(dispatch_get_main_queue(), ^{
    NbAppContext *a = self->app;
    if (a) nb_apple_notify_surface_changed(a);
  });
}
- (void)end:(int)failure {
  @synchronized(self) {
    if (stopped) return;
    stopped = YES;
    for (NSUInteger i=0;i<results.count;i++) if ([results[i] isEqual:@0]) results[i]=@(failure);
  }
  [self wake];
  [queue addOperationWithBlock:^{
    if (self->inbox) [NSFileManager.defaultManager removeItemAtURL:self->inbox error:nil];
  }];
}
- (void)watch {
  NSUInteger before;
  @synchronized(self) { if (stopped || finished == results.count) return; before=finished; }
  uint64_t bytes=0;
  for (NSURL *url in [NSFileManager.defaultManager contentsOfDirectoryAtURL:inbox
          includingPropertiesForKeys:nil options:0 error:nil]) {
    struct stat st;
    if (!lstat(url.fileSystemRepresentation,&st) && S_ISREG(st.st_mode)) bytes+=st.st_size;
  }
  int error=0;
  @synchronized(self) {
    if (before!=finished) bytes=0;
    if (bytes > (uint64_t)left) error=-2;
    else if (nb_stalled(&idle, (uint64_t)(NSProcessInfo.processInfo.systemUptime*1000),bytes,finished)) error=-3;
  }
  if (error) [self end:error];
  else dispatch_after(dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC),
      dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ [self watch]; });
}
- (void)publish:(NSURL *)url at:(NSUInteger)i {
  @synchronized(self) { if (stopped || i>=results.count || ![results[i] isEqual:@0]) return; }
  id value=@(-1);
  struct stat st;
  if (url.isFileURL && [url.URLByDeletingLastPathComponent.path isEqual:inbox.path] &&
      !lstat(url.fileSystemRepresentation,&st) && S_ISREG(st.st_mode) && st.st_nlink==1) {
    NSString *leaf=[[url.lastPathComponent componentsSeparatedByCharactersInSet:
      [NSCharacterSet characterSetWithCharactersInString:@"<>:\"/\\|?*\n\r\t"]] componentsJoinedByString:@"_"];
    NSURL *out=[root URLByAppendingPathComponent:[NSString stringWithFormat:@"%lu-%@",(unsigned long)i,leaf]];
    if (st.st_size>left) {
      value=@(-2);
      [NSFileManager.defaultManager removeItemAtURL:url error:nil];
    } else if ([NSFileManager.defaultManager moveItemAtURL:url toURL:out error:nil]) {
      value=out.path;
    }
  }
  @synchronized(self) {
    if (stopped) return;
    if ([value isKindOfClass:NSString.class]) left-=st.st_size;
    results[i]=value;
    ++finished;
  }
  [self wake];
}
- (void)start {
  queue=[NSOperationQueue new];
  queue.maxConcurrentOperationCount=1;
  [queue addOperationWithBlock:^{
    char path[PATH_MAX];
    if (![[NSTemporaryDirectory() stringByAppendingPathComponent:@"nb-drop-XXXXXX"]
          getFileSystemRepresentation:path maxLength:sizeof(path)] || !mkdtemp(path)) { [self end:-1]; return; }
    self->root=[NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
    self->inbox=[self->root URLByAppendingPathComponent:@"in" isDirectory:YES];
    if (![NSFileManager.defaultManager createDirectoryAtURL:self->inbox withIntermediateDirectories:NO
        attributes:nil error:nil]) { [self end:-1]; return; }
    self->idle.since=(uint64_t)(NSProcessInfo.processInfo.systemUptime*1000);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ [self watch]; });
    NSUInteger offset=0;
    for (NSFilePromiseReceiver *r in self->sources) {
      @synchronized(self) { if (self->stopped) return; }
      __block NSUInteger next=offset;
      offset+=r.fileTypes.count;
      [r receivePromisedFilesAtDestination:self->inbox options:@{} operationQueue:self->queue
          reader:^(NSURL *url,NSError *error) {
            if (next<offset) [self publish:error ? nil : url at:next++];
          }];
    }
    self->sources=nil;
  }];
}
@end

int32_t nb_promise(int64_t key,int op,int i,int64_t limit,uint8_t *buf,int64_t *size) {
  if (!op) return 1;
  NbPromise *p=(__bridge NbPromise *)(void *)key;
  if (op==6) {
    [p end:-3];
    [p->queue addOperationWithBlock:^{
      if (p->root) [NSFileManager.defaultManager removeItemAtURL:p->root error:nil];
    }];
    CFRelease((CFTypeRef)key);
    return 0;
  }
  int count=(int)p->types.count;
  if (op==1) return count;
  if (op==4) {
    p->left=limit;
    p->results=[NSMutableArray array];
    for (int j=0;j<count;j++) [p->results addObject:@0];
    CFRetain((CFTypeRef)key);
    return count;
  }
  if (i<0 || i>=count) return -1;
  if (op==2) { *size=-1; return 0; }
  id value;
  @synchronized(p) { value=op==3 ? p->types[i] : p->results[i]; }
  if ([value isKindOfClass:NSNumber.class]) return [value intValue];
  NSData *data=[value dataUsingEncoding:NSUTF8StringEncoding];
  if (data.length>32768) return op==3 ? 0 : -1;
  if (data.length) memcpy(buf,data.bytes,data.length);
  return (int)data.length;
}
