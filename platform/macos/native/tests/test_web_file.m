// A volume that has no exclusive rename, such as an SMB share.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static const char *victim;
static int broken;
static NSURL *late;

static void editor_saves(void) {
  if (!victim) return;
  int file = open(victim, O_CREAT | O_EXCL | O_WRONLY, 0600);
  if (file >= 0) { write(file, "editor", 6); close(file); }
  victim = NULL;
}
static int no_exclusive_rename(__unused const char *from, __unused const char *to, __unused unsigned flags) {
  errno = ENOTSUP;
  return -1;
}
// The editor is as fast as it can be: right after a look, and right before a file is made.
__unused static int look(const char *path, int mode) {
  int result = access(path, mode), error = errno;
  editor_saves();
  errno = error;
  return result;
}
static void before_open(int flags) {
  if (flags & O_CREAT) editor_saves();
}
static int move(int source, const char *from, int dest, const char *to) {
  if (broken) { errno = EIO; return -1; }
  return renameat(source, from, dest, to);
}
// WebKit can create the file just after cleanup looked for it and found nothing.
static int remove_part(int dir, const char *path, int flags) {
  int result = unlinkat(dir, path, flags);
  if (late && !flags && result == -1 && errno == ENOENT) {
    int fd = open(late.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd >= 0) close(fd);
    errno = ENOENT;
  }
  return result;
}
#define renamex_np no_exclusive_rename
#define renameatx_np(source, from, dest, to, flags) no_exclusive_rename(from, to, flags)
#define access look
#define open(path, flags, ...) (before_open(flags), open(path, flags, ##__VA_ARGS__))
#define openat(dir, path, flags, mode) (before_open(flags), openat(dir, path, flags, mode))
#define rename(from, to) move(AT_FDCWD, from, AT_FDCWD, to)
#define renameat move
#define unlink(path) remove_part(AT_FDCWD, path, 0)
#define unlinkat remove_part
#import "platform/macos/native/nb_web_file.m"
#undef renamex_np
#undef renameatx_np
#undef access
#undef open
#undef openat
#undef rename
#undef renameat
#undef unlink
#undef unlinkat

static int failures;
static void check(NSString *folder, NSString *name, BOOL raced, BOOL io, int end, NSString *text) {
  NSString *target = [folder stringByAppendingPathComponent:name];
  NbFiles *owner = [NbFiles new];
  owner.wake = ^{};
  NbFile *file = [NbFile new];
  file.owner = owner;
  file.offered = YES;
  file.end = -1;
  file.url = @"https://example.invalid/report";
  file.place = ^(NSURL *url) { [@"download" writeToURL:url atomically:NO encoding:NSUTF8StringEncoding error:nil]; };
  if (![file save:target overwrite:NO]) failures++;
  victim = raced ? target.fileSystemRepresentation : NULL;
  broken = io;
  WKDownload *none = nil;
  [file downloadDidFinish:none];
  broken = 0;
  NSString *now = [NSString stringWithContentsOfFile:target encoding:NSUTF8StringEncoding error:nil];
  BOOL part = [NSFileManager.defaultManager fileExistsAtPath:[target stringByAppendingString:@".nbpart"]];
  BOOL ok = file.end == end && (now == text || [now isEqualToString:text]) && !part;
  printf("%s %s end=%d text=%s part=%d\n", ok ? "ok  " : "FAIL", name.UTF8String, file.end, now.UTF8String ?: "none", part);
  if (!ok) failures++;
}

#define REQUIRE(condition) do { \
  if (!(condition)) { \
    printf("FAIL %s at line %d: %s\n", folder.lastPathComponent.UTF8String, __LINE__, #condition); \
    failures++; return; \
  } \
} while (0)

static NbFile *start(NbFiles *owner, NSString *target, NSURL **place) {
  NbFile *file = [NbFile new];
  file.owner = owner;
  file.offered = YES;
  file.end = -1;
  file.url = @"https://example.invalid/report";
  __block NSURL *destination;
  file.place = ^(NSURL *url) { destination = url; };
  if (![file save:target overwrite:YES] || !destination) return nil;
  *place = destination;
  return file;
}

static BOOL write_text(NSString *path, NSString *text) {
  return [text writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil];
}
static BOOL has_text(NSString *path, NSString *text) {
  return [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] isEqual:text];
}
static BOOL only_target(NSString *folder) {
  return [[NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil] isEqual:@[@"target"]];
}

typedef enum { Empty, Creating, Created, MissingOnFinish } Timing;
static void retry(NSString *folder, Timing timing) {
  REQUIRE(mkdir(folder.fileSystemRepresentation, 0700) == 0);
  NSString *target = [folder stringByAppendingPathComponent:@"target"];
  REQUIRE(write_text(target, @"original"));
  __attribute__((objc_precise_lifetime)) NbFiles *owner = [NbFiles new];
  owner.wake = ^{};
  NSURL *first, *second;
  NbFile *old = start(owner, target, &first);
  REQUIRE(old);
  WKDownload *none = nil;
  if (timing == MissingOnFinish) {
    [old downloadDidFinish:none];
    REQUIRE(old.end == LoadFailed);
  } else {
    if (timing == Created) REQUIRE(write_text(first.path, @"partial"));
    if (timing == Creating) late = first;
    [old stop];
    late = nil;
  }
  REQUIRE(only_target(folder));
  REQUIRE(has_text(target, @"original"));

  NbFile *next = start(owner, target, &second);
  REQUIRE(next);
  REQUIRE(!write_text(first.path, @"stale"));
  REQUIRE(write_text(second.path, @"fresh"));
  [old downloadDidFinish:none];
  REQUIRE(has_text(target, @"original"));
  [next downloadDidFinish:none];
  REQUIRE(next.end == NoError);
  REQUIRE(has_text(target, @"fresh"));
  REQUIRE(only_target(folder));
}

typedef enum { Sibling, Directory, Symlink } Other;
static void unrelated(NSString *folder, Other other) {
  REQUIRE(mkdir(folder.fileSystemRepresentation, 0700) == 0);
  NSString *target = [folder stringByAppendingPathComponent:@"target"];
  __attribute__((objc_precise_lifetime)) NbFiles *owner = [NbFiles new];
  owner.wake = ^{};
  NSURL *place;
  NbFile *file = start(owner, target, &place);
  REQUIRE(file);
  NSString *parent = place.path.stringByDeletingLastPathComponent;
  NSString *keep = place.path;
  if (other == Sibling) {
    REQUIRE(write_text(place.path, @"partial"));
    keep = [parent stringByAppendingPathComponent:@"notes"];
  } else {
    REQUIRE(rmdir(parent.fileSystemRepresentation) == 0);
    if (other == Directory) {
      REQUIRE(mkdir(parent.fileSystemRepresentation, 0700) == 0);
    } else {
      NSString *elsewhere = [folder stringByAppendingPathComponent:@"elsewhere"];
      REQUIRE(mkdir(elsewhere.fileSystemRepresentation, 0700) == 0);
      REQUIRE(symlink(elsewhere.fileSystemRepresentation, parent.fileSystemRepresentation) == 0);
    }
  }
  REQUIRE(write_text(keep, @"editor"));
  [file stop];
  REQUIRE(has_text(keep, @"editor"));
  REQUIRE(![NSFileManager.defaultManager fileExistsAtPath:target]);
  if (other == Sibling) REQUIRE(![NSFileManager.defaultManager fileExistsAtPath:place.path]);
}

int main(void) {
  @autoreleasepool {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:nil];
    check(folder, @"free", NO, NO, NoError, @"download");
    check(folder, @"taken", YES, NO, LoadFailed, @"editor");
    check(folder, @"unwritable", NO, YES, LoadFailed, nil);
    retry([folder stringByAppendingPathComponent:@"empty"], Empty);
    retry([folder stringByAppendingPathComponent:@"late"], Creating);
    retry([folder stringByAppendingPathComponent:@"created"], Created);
    retry([folder stringByAppendingPathComponent:@"missing"], MissingOnFinish);
    unrelated([folder stringByAppendingPathComponent:@"sibling"], Sibling);
    unrelated([folder stringByAppendingPathComponent:@"directory"], Directory);
    unrelated([folder stringByAppendingPathComponent:@"symlink"], Symlink);
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
  }
  if (!failures) puts("WEB_FILE_PASS");
  return failures != 0;
}
