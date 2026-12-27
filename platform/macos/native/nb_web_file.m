#import "nb_web_file.h"
#import <AppKit/AppKit.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>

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

// Each WebKit destination has its own parent, even when a cancelled download's
// visible .nbpart name is immediately reused. Only this object owns the handles.
@interface NbFileStage : NSObject {
  int _parent, _outer, _attempt;
  NSString *_base, *_target, *_outerName, *_attemptName;
}
@property(readonly) NSURL *destination;
- (instancetype)initWithPath:(NSString *)path overwrite:(BOOL)overwrite;
- (BOOL)publish:(BOOL)overwrite url:(NSString *)url bytes:(int64_t *)bytes;
- (void)retire;
@end

static void cleanupError(const char *operation, int error) {
  NSLog(@"NativeBit download cleanup failed (%s, errno %d)", operation, error);
}

static BOOL sameFile(struct stat a, struct stat b) {
  return a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static BOOL sameEntry(int parent, const char *name, int fd) {
  struct stat held, current;
  if (fstat(fd, &held) || fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW)) return NO;
  if (sameFile(held, current)) return YES;
  errno = ESTALE;
  return NO;
}

static int createDirectory(int parent, NSString *name) {
  const char *entry = name.fileSystemRepresentation;
  if (mkdirat(parent, entry, 0700)) return -1;
  int fd = openat(parent, entry, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC, 0);
  if (fd < 0) {
    int error = errno;
    if (unlinkat(parent, entry, AT_REMOVEDIR) && errno != ENOENT) cleanupError("rollback", errno);
    errno = error;
  }
  return fd;
}

static void removeDirectory(int parent, NSString *name, int fd, BOOL hasData) {
  const char *entry = name.fileSystemRepresentation;
  // WebKit may create data at any time after its destination reply. Retire
  // an empty directory atomically, without a check-then-remove window.
  if (sameEntry(parent, entry, fd) && !unlinkat(parent, entry, AT_REMOVEDIR)) return;
  if (errno == ENOENT) return;
  if (!hasData || (errno != ENOTEMPTY && errno != EEXIST)) {
    cleanupError("remove directory", errno);
    return;
  }
  if (unlinkat(fd, "data", 0) && errno != ENOENT) cleanupError("remove data", errno);
  if ((!sameEntry(parent, entry, fd) || unlinkat(parent, entry, AT_REMOVEDIR)) && errno != ENOENT)
    cleanupError("remove directory", errno);
}

static BOOL emptyReservation(int parent, const char *name, struct stat reserved) {
  struct stat current;
  return !fstatat(parent, name, &current, AT_SYMLINK_NOFOLLOW) &&
      sameFile(reserved, current) && current.st_size == 0;
}

@implementation NbFileStage
- (BOOL)atDestination {
  struct stat selected, held;
  return !stat(_base.fileSystemRepresentation, &selected) && !fstat(_parent, &held) &&
      sameFile(selected, held) &&
      (_outer < 0 || sameEntry(_parent, _outerName.fileSystemRepresentation, _outer)) &&
      sameEntry(_outer < 0 ? _parent : _outer, _attemptName.fileSystemRepresentation, _attempt);
}
- (instancetype)initWithPath:(NSString *)path overwrite:(BOOL)overwrite {
  if (!(self = [super init])) return nil;
  _parent = _outer = _attempt = -1;
  if (!path.fileSystemRepresentation || strlen(path.fileSystemRepresentation) >= PATH_MAX) return nil;
  _base = path.stringByDeletingLastPathComponent;
  _target = path.lastPathComponent;
  // Saving needs search permission, even when listing the folder is forbidden.
  _parent = openat(AT_FDCWD, _base.fileSystemRepresentation, O_SEARCH | O_CLOEXEC, 0);
  if (_parent < 0 && (errno == EINVAL || errno == ENOTSUP))
    _parent = openat(AT_FDCWD, _base.fileSystemRepresentation, O_RDONLY | O_DIRECTORY | O_CLOEXEC, 0);
  if (_parent < 0) return nil;
  struct stat info;
  if (!fstatat(_parent, _target.fileSystemRepresentation, &info, AT_SYMLINK_NOFOLLOW)) {
    if (!overwrite || S_ISDIR(info.st_mode)) return nil;
  } else if (errno != ENOENT) return nil;

  _outerName = [_target stringByAppendingString:@".nbpart"];
  _attemptName = NSUUID.UUID.UUIDString;
  NSString *container = [_base stringByAppendingPathComponent:_outerName];
  if (container.fileSystemRepresentation &&
      strlen(container.fileSystemRepresentation) + 1 + _attemptName.length + sizeof("/data") <= PATH_MAX) {
    _outer = createDirectory(_parent, _outerName);
    if (_outer < 0 && errno != EEXIST) return nil;
  }
  if (_outer < 0) {
    // An occupied or oversized wrapper must not cost the caller filename bytes.
    // Keep a fresh private parent for data even at the path length limit.
    container = _base;
    size_t fixed = strlen(container.fileSystemRepresentation) + 1 + sizeof("/data");
    if (fixed + 8 > PATH_MAX) return nil;
    NSString *suffix = fixed + 8 + strlen(".nbpart") <= PATH_MAX ? @".nbpart" : @"";
    fixed += suffix.length;
    char name[23] = {0};
    const char alphabet[] = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    for (size_t i = 0; i < sizeof(name) - 1 && fixed + i < PATH_MAX; i++)
      name[i] = alphabet[arc4random_uniform(sizeof(alphabet) - 1)];
    _attemptName = [[NSString stringWithUTF8String:name] stringByAppendingString:suffix];
  }
  _attempt = createDirectory(_outer < 0 ? _parent : _outer, _attemptName);
  if (_attempt < 0 || ![self atDestination]) return nil;
  NSString *folder = [container stringByAppendingPathComponent:_attemptName];
  NSString *part = [folder stringByAppendingPathComponent:@"data"];
  _destination = [NSURL fileURLWithPath:part isDirectory:NO];
  return self;
}
- (void)retire {
  if (_attempt >= 0) {
    removeDirectory(_outer < 0 ? _parent : _outer, _attemptName, _attempt, YES);
    close(_attempt);
    _attempt = -1;
  }
  if (_outer >= 0) {
    removeDirectory(_parent, _outerName, _outer, NO);
    close(_outer);
    _outer = -1;
  }
  if (_parent >= 0) { close(_parent); _parent = -1; }
}
- (void)dealloc { [self retire]; }
- (BOOL)publish:(BOOL)overwrite url:(NSString *)url bytes:(int64_t *)bytes {
  const char *target = _target.fileSystemRepresentation;
  struct stat info, staged;
  NSURL *source = url.length ? [NSURL URLWithString:url] : nil;
  if (!source || ![self atDestination] ||
      fstatat(_attempt, "data", &info, AT_SYMLINK_NOFOLLOW) || !S_ISREG(info.st_mode) ||
      lstat(_destination.fileSystemRepresentation, &staged) || !sameFile(info, staged)) return NO;
  // A file system that cannot keep the mark still gets the file, as in a browser.
  [_destination setResourceValue:@{
    (__bridge id)kLSQuarantineTypeKey: (__bridge id)kLSQuarantineTypeWebDownload,
    (__bridge id)kLSQuarantineDataURLKey: source,
  } forKey:NSURLQuarantinePropertiesKey error:nil];
  if (![self atDestination] || fstatat(_attempt, "data", &staged, AT_SYMLINK_NOFOLLOW) ||
      !sameFile(info, staged)) return NO;
  int failed = overwrite ? renameat(_attempt, "data", _parent, target)
                         : renameatx_np(_attempt, "data", _parent, target, RENAME_EXCL);
  if (failed && !overwrite && errno == ENOTSUP) {
    // A volume without exclusive rename still needs a reservation we own.
    int own = openat(_parent, target, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (own >= 0) {
      // Some shares refuse both replacement and rollback on an open file.
      struct stat reserved;
      int error = fstat(own, &reserved);
      close(own);
      if (error || !emptyReservation(_parent, target, reserved)) return NO;
      if ([self atDestination]) failed = renameat(_attempt, "data", _parent, target);
      if (failed && emptyReservation(_parent, target, reserved) && unlinkat(_parent, target, 0))
        cleanupError("remove reservation", errno);
    }
  }
  *bytes = info.st_size;
  return !failed;
}
@end

// `place` is set as long as WebKit waits for one. The bytes go into a folder of our
// own beside the target, since WebKit refuses a file that exists.
@interface NbFile : NbNumbered <WKDownloadDelegate>
@property(weak) NbFiles *owner;
@property WKDownload *download;
@property NSProgress *progress;
@property(copy) void (^place)(NSURL *);
@property NSString *url, *name;
@property NbFileStage *stage;
@property int64_t total, bytes;
@property int end; // -1 while it runs.
@property BOOL offered, dirty, over, overwrite;
@end
@implementation NbFile
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)obj change:(NSDictionary *)changes context:(void *)ctx {
  if (_over || !_stage) return;
  _bytes = _progress.completedUnitCount;
  _dirty = YES;
  _owner.wake();
}
// Stop delegate and progress callbacks before replying to WebKit.
- (void)leave {
  _over = YES;
  _download.delegate = nil;
  [_progress removeObserver:self forKeyPath:@"completedUnitCount"];
  _progress = nil;
}
- (void)stop {
  if (_over) return;
  [self leave];
  if (_place) _place(nil);
  _place = nil;
  [_download cancel:nil];
  [_stage retire];
}
- (void)finish:(End)end {
  if (_over) return;
  [self leave];
  [_stage retire];
  if (_offered) { _end = end; _dirty = YES; _owner.wake(); return; }
  // The application has not heard of it yet. The list may hold the last reference.
  NbFiles *owner = _owner;
  [owner.list removeObject:self];
  owner.blocked(end);
}
- (BOOL)save:(NSString *)path overwrite:(BOOL)overwrite {
  if (!_place || !path.isAbsolutePath || [path hasSuffix:@"/"]) return NO;
  _stage = [[NbFileStage alloc] initWithPath:path overwrite:overwrite];
  if (!_stage) return NO;
  _overwrite = overwrite;
  void (^place)(NSURL *) = _place;
  _place = nil;
  place(_stage.destination);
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
  if (_over || !_stage) return;
  BOOL saved = [_stage publish:_overwrite url:_url bytes:&_bytes];
  [self finish:saved ? NoError : LoadFailed];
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
