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
static int late_error;
static BOOL deny_open_rename;
static int reservation = -1;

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
static int opened(int fd, int flags) {
  if (deny_open_rename && (flags & O_CREAT)) reservation = fd;
  return fd;
}
static int move(int source, const char *from, int dest, const char *to) {
  if (broken) { errno = EIO; return -1; }
  // Some shares refuse to replace an open reservation.
  if (deny_open_rename && (reservation < 0 || fcntl(reservation, F_GETFD) != -1)) {
    errno = EBUSY;
    return -1;
  }
  return renameat(source, from, dest, to);
}
// Race the first directory removal, or an earlier failed lookup of the file.
static int remove_part(int dir, const char *path, int flags) {
  int result = unlinkat(dir, path, flags);
  if (late && ((flags == AT_REMOVEDIR && !result) || (!flags && result == -1 && errno == ENOENT))) {
    int error = errno;
    int fd = open(late.fileSystemRepresentation, O_CREAT | O_EXCL | O_WRONLY, 0600);
    late_error = fd < 0 ? errno : 0;
    if (fd >= 0) close(fd);
    late = nil;
    errno = error;
  }
  return result;
}
#define renamex_np no_exclusive_rename
#define renameatx_np(source, from, dest, to, flags) no_exclusive_rename(from, to, flags)
#define access look
#define open(path, flags, ...) (before_open(flags), opened(open(path, flags, ##__VA_ARGS__), flags))
#define openat(dir, path, flags, mode) (before_open(flags), opened(openat(dir, path, flags, mode), flags))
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

static NbFile *start(NbFiles *owner, NSString *target, BOOL overwrite, NSURL **place) {
  NbFile *file = [NbFile new];
  file.owner = owner;
  file.offered = YES;
  file.end = -1;
  file.url = @"https://example.invalid/report";
  __block NSURL *destination;
  file.place = ^(NSURL *url) { destination = url; };
  if (![file save:target overwrite:overwrite] || !destination) return nil;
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
  NbFile *old = start(owner, target, YES, &first);
  REQUIRE(old);
  WKDownload *none = nil;
  if (timing == MissingOnFinish) {
    [old downloadDidFinish:none];
    REQUIRE(old.end == LoadFailed);
  } else {
    if (timing == Created) REQUIRE(write_text(first.path, @"partial"));
    if (timing == Creating) { late = first; late_error = 0; }
    [old stop];
    late = nil;
    if (timing == Creating) REQUIRE(late_error == ENOENT);
  }
  REQUIRE(only_target(folder));
  REQUIRE(has_text(target, @"original"));

  NbFile *next = start(owner, target, YES, &second);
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
  NbFile *file = start(owner, target, YES, &place);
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

static NSString *letters(NSUInteger count) {
  return [@"" stringByPaddingToLength:count withString:@"a" startingAtIndex:0];
}

typedef enum { MoveParent, WriteOnly, Collision, LongPath } Location;
static void save_at(NSString *folder, Location location) {
  REQUIRE(mkdir(folder.fileSystemRepresentation, 0700) == 0);
  NSString *parent = folder;
  NSString *name = location == Collision ? letters(225) : @"file";
  if (location == LongPath) {
    while (strlen(parent.fileSystemRepresentation) < 979) {
      size_t remaining = 979 - strlen(parent.fileSystemRepresentation);
      parent = [parent stringByAppendingPathComponent:letters(remaining > 200 ? 149 : remaining - 1)];
      REQUIRE(mkdir(parent.fileSystemRepresentation, 0700) == 0);
    }
  }
  NSString *target = [parent stringByAppendingPathComponent:name];
  if (location == LongPath) REQUIRE(strlen(target.fileSystemRepresentation) == 984);
  NSString *existing = [target stringByAppendingString:@".nbpart"];
  if (location == Collision) REQUIRE(mkdir(existing.fileSystemRepresentation, 0700) == 0);
  if (location == WriteOnly) REQUIRE(chmod(folder.fileSystemRepresentation, 0300) == 0);

  __attribute__((objc_precise_lifetime)) NbFiles *owner = [NbFiles new];
  owner.wake = ^{};
  NSURL *place;
  NbFile *file = start(owner, target, NO, &place);
  if (file && write_text(place.path, @"download")) {
    if (location == MoveParent) {
      NSString *moved = [folder stringByAppendingString:@"-moved"];
      REQUIRE(rename(folder.fileSystemRepresentation, moved.fileSystemRepresentation) == 0);
      parent = moved;
    }
    WKDownload *none = nil;
    [file downloadDidFinish:none];
  }
  if (location == WriteOnly) REQUIRE(chmod(folder.fileSystemRepresentation, 0700) == 0);
  REQUIRE(file);
  NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:parent error:nil];
  if (location == MoveParent) {
    REQUIRE(file.end == LoadFailed);
    REQUIRE(entries && entries.count == 0);
    REQUIRE(![NSFileManager.defaultManager fileExistsAtPath:target]);
  } else {
    REQUIRE(file.end == NoError);
    REQUIRE(has_text(target, @"download"));
    REQUIRE(entries.count == (location == Collision ? 2 : 1));
    if (location == Collision) REQUIRE([entries containsObject:existing.lastPathComponent]);
  }
}

int main(void) {
  @autoreleasepool {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:nil];
    check(folder, @"free", NO, NO, NoError, @"download");
    check(folder, @"taken", YES, NO, LoadFailed, @"editor");
    check(folder, @"unwritable", NO, YES, LoadFailed, nil);
    deny_open_rename = YES;
    check(folder, @"closed", NO, NO, NoError, @"download");
    deny_open_rename = NO;
    save_at([folder stringByAppendingPathComponent:@"move"], MoveParent);
    save_at([folder stringByAppendingPathComponent:@"drop"], WriteOnly);
    save_at([folder stringByAppendingPathComponent:@"collision"], Collision);
    save_at([folder stringByAppendingPathComponent:@"long"], LongPath);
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
