#import "nb_web_file.h"
#import <AppKit/AppKit.h>
#include <sys/stat.h>

@interface NbNumbered : NSObject
@property int number;
@end
@implementation NbNumbered @end

@interface NbFileQuestion : NbNumbered
@property Action kind;
@property NSString *url;
@property(copy) Choice then;
@property BOOL delivered;
@end
@implementation NbFileQuestion @end

@class NbFile;
@interface NbFiles ()
@property NSMutableArray<NbFileQuestion *> *questions;
@property NSMutableArray<NbFile *> *list;
@property int numbers;
@end

// `place` is set as long as WebKit waits for one. The bytes go into a folder of our
// own beside the target, since WebKit refuses a file that exists.
@interface NbFile : NbNumbered <WKDownloadDelegate>
@property(weak) NbFiles *owner;
@property WKDownload *download;
@property NSProgress *progress;
@property(copy) void (^place)(NSURL *);
@property NSString *url, *name, *target, *folder;
@property int64_t total, bytes;
@property int end; // -1 while it runs.
@property BOOL offered, dirty, over, overwrite;
@end
@implementation NbFile
- (NSString *)part { return [_folder stringByAppendingPathComponent:@"data"]; }
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)obj change:(NSDictionary *)changes context:(void *)ctx {
  if (_over || !_folder) return;
  _bytes = _progress.completedUnitCount;
  _dirty = YES;
  _owner.wake();
}
// Nothing of WebKit reaches this file after this.
- (void)leave {
  _over = YES;
  _download.delegate = nil;
  [_progress removeObserver:self forKeyPath:@"completedUnitCount"];
  _progress = nil;
  if (_folder) { unlink(self.part.fileSystemRepresentation); rmdir(_folder.fileSystemRepresentation); }
}
- (void)stop {
  if (_over) return;
  [self leave];
  if (_place) _place(nil);
  _place = nil;
  [_download cancel:^(__unused NSData *rest) {}];
}
- (void)finish:(End)end {
  if (_over) return;
  [self leave];
  if (_offered) { _end = end; _dirty = YES; _owner.wake(); return; }
  // The application has not heard of it yet. The list may hold the last reference.
  NbFiles *owner = _owner;
  [owner.list removeObject:self];
  owner.blocked(end);
}
- (BOOL)save:(NSString *)path overwrite:(BOOL)overwrite {
  struct stat info;
  if (!_place || !path.isAbsolutePath || [path hasSuffix:@"/"]) return NO;
  if (!lstat(path.fileSystemRepresentation, &info) && (!overwrite || S_ISDIR(info.st_mode))) return NO;
  // One that was left behind by a crash does not block the name.
  for (int i = 0; !_folder && i < 10; i++) {
    NSString *folder = [NSString stringWithFormat:i ? @"%@.nbpart%d" : @"%@.nbpart", path, i];
    if (!mkdir(folder.fileSystemRepresentation, 0700)) _folder = folder;
    else if (errno != EEXIST) return NO;
  }
  if (!_folder) return NO;
  _target = path;
  _overwrite = overwrite;
  void (^place)(NSURL *) = _place;
  _place = nil;
  place([NSURL fileURLWithPath:self.part isDirectory:NO]);
  return YES;
}
- (void)download:(WKDownload *)download decideDestinationUsingResponse:(NSURLResponse *)response
    suggestedFilename:(NSString *)name completionHandler:(void (^)(NSURL *))handler {
  // An error page is not the file that the link promised.
  NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 200;
  if (_over || _place || status / 100 != 2) { handler(nil); return [self finish:LoadFailed]; }
  _place = handler;
  _url = response.URL.absoluteString;
  _name = name;
  _total = response.expectedContentLength;
  _offered = _dirty = YES;
  _owner.wake();
}
- (void)download:(WKDownload *)download willPerformHTTPRedirection:(NSHTTPURLResponse *)response
    newRequest:(NSURLRequest *)request decisionHandler:(void (^)(WKDownloadRedirectPolicy))handler {
  if (_over || !_owner) return handler(WKDownloadRedirectPolicyCancel);
  [_owner ask:Redirect url:request.URL.absoluteString then:^(BOOL ok) {
    handler(ok ? WKDownloadRedirectPolicyAllow : WKDownloadRedirectPolicyCancel);
    if (ok || self.over) return;
    [self stop];
    [self.owner.list removeObject:self];
  }];
}
// Without this method WebKit rejects the server instead of checking it.
- (void)download:(WKDownload *)download didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler {
  handler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)data {
  [self finish:LoadFailed];
}
- (void)downloadDidFinish:(WKDownload *)download {
  if (_over || !_folder) return;
  const char *part = self.part.fileSystemRepresentation, *target = _target.fileSystemRepresentation;
  struct stat info;
  if (stat(part, &info)) return [self finish:LoadFailed];
  // A file system that cannot keep the mark still gets the file, as in a browser.
  [[NSURL fileURLWithPath:self.part] setResourceValue:@{
    (__bridge id)kLSQuarantineTypeKey: (__bridge id)kLSQuarantineTypeWebDownload,
    (__bridge id)kLSQuarantineDataURLKey: [NSURL URLWithString:_url],
  } forKey:NSURLQuarantinePropertiesKey error:nil];
  int failed = _overwrite ? rename(part, target) : renamex_np(part, target, RENAME_EXCL);
  if (failed && !_overwrite && errno == ENOTSUP) {
    // This volume cannot do that in one step. An empty file of our own keeps the name.
    int own = open(target, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (own >= 0) { close(own); failed = rename(part, target); }
    if (own >= 0 && failed) unlink(target);
  }
  _bytes = info.st_size;
  [self finish:failed ? LoadFailed : NoError];
}
@end

@implementation NbFiles
- (instancetype)init {
  if ((self = [super init])) { _questions = [NSMutableArray new]; _list = [NSMutableArray new]; }
  return self;
}
- (BOOL)room { return _questions.count + _list.count < 4; }
- (void)ask:(Action)kind url:(NSString *)url then:(Choice)then {
  if (url.length > 8192 || ![url.lowercaseString hasPrefix:@"https://"]) { then(NO); return _blocked(Download); }
  NbFileQuestion *q = [NbFileQuestion new];
  q.number = ++_numbers;
  q.kind = kind;
  q.url = url;
  q.then = then;
  [_questions addObject:q];
  _wake();
}
- (void)adopt:(WKDownload *)download {
  if (!self.room) { [download cancel:^(__unused NSData *rest) {}]; return _blocked(Download); }
  NbFile *file = [NbFile new];
  file.owner = self;
  file.number = ++_numbers;
  file.end = -1;
  file.download = download;
  file.progress = download.progress;
  download.delegate = file;
  [file.progress addObserver:file forKeyPath:@"completedUnitCount" options:0 context:NULL];
  [_list addObject:file];
}
- (int)next:(int32_t *)meta out:(uint8_t *)out {
  for (NbFileQuestion *q in _questions) if (!q.delivered) {
    q.delivered = YES;
    meta[0] = q.number;
    meta[1] = q.kind;
    meta[3] = copyString(q.url, out);
    return 13;
  }
  for (NbFile *file in _list) if (file.dirty) {
    file.dirty = NO;
    int64_t size = file.name ? file.total : file.bytes;
    meta[0] = file.number;
    meta[1] = (int32_t)size;
    meta[2] = (int32_t)(size >> 32);
    meta[3] = copyString(file.url, out);
    meta[4] = copyString(file.name, out + meta[3]);
    meta[5] = file.end;
    if (file.name) { file.name = nil; file.dirty = file.over; return 14; }
    if (file.over) [_list removeObject:file];
    return 15;
  }
  return 0;
}
- (BOOL)command:(int)op file:(int)n flag:(BOOL)flag path:(NSString *)path {
  NSArray<NbNumbered *> *all = op == 11 ? (id)_questions : (id)_list;
  NSUInteger i = [all indexOfObjectPassingTest:^(NbNumbered *one, __unused NSUInteger at, __unused BOOL *stop) {
    return (BOOL)(one.number == n);
  }];
  if (i == NSNotFound) return NO;
  if (op == 11) {
    NbFileQuestion *q = (id)all[i];
    [_questions removeObjectAtIndex:i];
    q.then(flag);
    if (!flag) _blocked(Denied);
    return YES;
  }
  NbFile *file = (id)all[i];
  if (op == 12) return [file save:path overwrite:flag];
  [file stop];
  [_list removeObjectAtIndex:i];
  return file.end == NoError;
}
- (void)close {
  NSArray *questions = [_questions copy], *list = [_list copy];
  [_questions removeAllObjects];
  [_list removeAllObjects];
  for (NbFile *file in list) [file stop];
  for (NbFileQuestion *q in questions) q.then(NO);
}
@end
