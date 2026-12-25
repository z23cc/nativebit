// A volume that has no exclusive rename, such as an SMB share.
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>

static const char *victim;
static int broken;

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
static int make(const char *path, int flags, int mode) {
  editor_saves();
  return open(path, flags, mode);
}
static int move(const char *from, const char *to) {
  if (broken) { errno = EIO; return -1; }
  return rename(from, to);
}
#define renamex_np no_exclusive_rename
#define access look
#define open(path, flags, mode) make(path, flags, mode)
#define rename move
#import "platform/macos/native/nb_web_file.m"
#undef renamex_np
#undef access
#undef open
#undef rename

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
  NSString *now = [NSString stringWithContentsOfFile:target encoding:NSUTF8StringEncoding error:nil];
  BOOL part = [NSFileManager.defaultManager fileExistsAtPath:[target stringByAppendingString:@".nbpart"]];
  BOOL ok = file.end == end && (now == text || [now isEqualToString:text]) && !part;
  printf("%s %s end=%d text=%s part=%d\n", ok ? "ok  " : "FAIL", name.UTF8String, file.end, now.UTF8String ?: "none", part);
  if (!ok) failures++;
}
int main(void) {
  @autoreleasepool {
    NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO attributes:nil error:nil];
    check(folder, @"free", NO, NO, NoError, @"download");
    check(folder, @"taken", YES, NO, LoadFailed, @"editor");
    check(folder, @"unwritable", NO, YES, LoadFailed, nil);
    [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
  }
  if (!failures) puts("WEB_FILE_PASS");
  return failures != 0;
}
