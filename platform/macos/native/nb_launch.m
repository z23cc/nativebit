@import CoreSpotlight;
#import <AppKit/AppKit.h>
#import "nb_internal.h"
#include "../../common/nb_launch.h"
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <unistd.h>

static void signal_launch(int64_t app) {
  @autoreleasepool { nb_apple_notify_surface_changed((__bridge NbAppContext *)(void *)(uintptr_t)app); }
}

extern BOOL nb_bootstrap_nsapp_if_needed(NbAppContext *);
int nb_launch_attach(int64_t app) {
  ENTER();
  inbox.app = app;
  LEAVE();
  return nb_bootstrap_nsapp_if_needed((__bridge NbAppContext *)(void *)(uintptr_t)app);
}

static bool push_text(uint16_t tag, NSString *value) {
  if (value.length >= LIMIT / 2) return enqueue(tag, NULL, LIMIT);
  NSData *text = [value dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
  return text && enqueue(tag, text.bytes, (unsigned)text.length);
}

// This category lives only in the optional launch archive member.
@interface NbAppDelegate : NSObject <NSApplicationDelegate>
@end
@implementation NbAppDelegate (Launch)
- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
  if (!inbox.active || app.delegate != self) return;
  NSMutableArray *paths = [NSMutableArray array];
  for (NSURL *url in urls) {
    if (url.isFileURL && url.path) [paths addObject:url.path];
    else {
      if (paths.count) push_text('f', [paths componentsJoinedByString:@"\0"]);
      [paths removeAllObjects];
      push_text('u', url.absoluteString);
    }
  }
  if (paths.count) push_text('f', [paths componentsJoinedByString:@"\0"]);
}
- (BOOL)application:(NSApplication *)app willContinueUserActivityWithType:(NSString *)type {
  return inbox.active && app.delegate == self &&
    ([type isEqual:CSSearchableItemActionType] || [type isEqual:NSUserActivityTypeBrowsingWeb]);
}
- (BOOL)application:(NSApplication *)app continueUserActivity:(NSUserActivity *)activity
    restorationHandler:(void (^)(NSArray<id<NSUserActivityRestoring>> *))handler {
  (void)handler;
  if (!inbox.active || app.delegate != self) return NO;
  if ([activity.activityType isEqual:CSSearchableItemActionType]) {
    id key = activity.userInfo[CSSearchableItemActivityIdentifier];
    return [key isKindOfClass:NSString.class] && [key length] && push_text('s', key);
  }
  if (!activity.webpageURL) return NO;
  [self application:app openURLs:@[activity.webpageURL]];
  return YES;
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
  if (inbox.active && app.delegate == self) enqueue(visible ? 'v' : 'r', NULL, 0);
  return YES;
}
@end

static int guard_fd = -1, listener = -1;
static struct sockaddr_un addr;
static pthread_t worker;
static atomic_bool stopping;
static uint64_t now_ms(void) {
  return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000;
}
static bool local_peer(int fd) {
  uid_t uid;
  gid_t gid;
  int one = 1;
  return !getpeereid(fd, &uid, &gid) && uid == geteuid() &&
      !setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one);
}

static bool transfer(int fd, void *data, unsigned n, bool send_data, uint64_t end) {
  struct pollfd p = {fd, send_data ? POLLOUT : POLLIN, 0};
  while (n && !atomic_load(&stopping)) {
    uint64_t now = now_ms();
    if (now >= end) return false;
    if (poll(&p, 1, (int)(end - now)) <= 0) return false;
    ssize_t k = send_data ? send(fd, data, n, MSG_DONTWAIT) : recv(fd, data, n, MSG_DONTWAIT);
    if (k <= 0) return false;
    data = (char *)data + k;
    n -= (unsigned)k;
  }
  return !n;
}

static void *serve(void *unused) {
  (void)unused;
  struct pollfd p = {listener, POLLIN, 0};
  while (!atomic_load(&stopping)) {
    if (poll(&p, 1, 100) <= 0) continue;
    int fd = accept(listener, NULL, NULL);
    if (fd < 0) continue;
    uint64_t end = now_ms() + 1000;
    unsigned n;
    if (local_peer(fd) && transfer(fd, &n, 4, false, end) && n && n <= LIMIT - 2) {
      uint16_t *s = malloc(n);
      if (s && transfer(fd, s, n, false, end) && accept_args(s, n)) {
        char ack = 1;
        transfer(fd, &ack, 1, true, end);
      }
      free(s);
    }
    close(fd);
  }
  return NULL;
}

static void stop_server(void) {
  if (listener < 0) return;
  atomic_store(&stopping, true);
  pthread_join(worker, NULL);
  close(listener);
  unlink(addr.sun_path);
  close(guard_fd);
  listener = guard_fd = -1;
}

static int elect(NSString *key, NSData *args) {
  char root[PATH_MAX], lock[PATH_MAX], dir[PATH_MAX];
  size_t len = confstr(_CS_DARWIN_USER_TEMP_DIR, root, sizeof root);
  struct stat st;
  if (!len || len > sizeof root || lstat(root, &st) || !S_ISDIR(st.st_mode) ||
      st.st_uid != geteuid() || (st.st_mode & 022)) return EACCES;
  if (snprintf(dir, sizeof dir, "%snb-launch", root) >= (int)sizeof dir) return ENAMETOOLONG;
  if (mkdir(dir, 0700) && errno != EEXIST) return errno;
  if (lstat(dir, &st) || !S_ISDIR(st.st_mode) || st.st_uid != geteuid() ||
      (st.st_mode & 0777) != 0700) return EACCES;
  addr.sun_family = AF_UNIX;
  if (snprintf(addr.sun_path, sizeof addr.sun_path, "%s/s-%s", dir, key.UTF8String) >= (int)sizeof addr.sun_path)
    return ENAMETOOLONG;
  snprintf(lock, sizeof lock, "%s/l-%s", dir, key.UTF8String);
  int g = open(lock, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0600);
  if (g < 0) return errno;
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  int result = EIO;
  if (fd >= 0 && !fcntl(fd, F_SETFL, O_NONBLOCK)) {
    if (!flock(g, LOCK_EX | LOCK_NB)) {
      if (!lstat(addr.sun_path, &st) && !S_ISSOCK(st.st_mode)) goto done;
      unlink(addr.sun_path);
      if (!bind(fd, (struct sockaddr *)&addr, sizeof addr) && !listen(fd, 16)) {
        listener = fd;
        guard_fd = g;
        atomic_store(&stopping, false);
        if (!pthread_create(&worker, NULL, serve, NULL)) return 0;
        listener = guard_fd = -1;
      }
    } else if (errno == EWOULDBLOCK) {
      uint64_t end = now_ms() + 3000;
      while (connect(fd, (struct sockaddr *)&addr, sizeof addr)) {
        if ((errno != ENOENT && errno != ECONNREFUSED) || now_ms() >= end) goto done;
        usleep(10000);
      }
      unsigned n = (unsigned)args.length;
      char ack;
      if (local_peer(fd) && transfer(fd, &n, 4, true, end) &&
          transfer(fd, (void *)args.bytes, n, true, end) &&
          transfer(fd, &ack, 1, false, end) && ack == 1) result = -1;
    }
  }
done:
  if (fd >= 0) close(fd);
  close(g);
  return result;
}

int nb_launch_start(const uint16_t *key, int length) {
  if (inbox.active) return EBUSY;
  NSArray *args = NSProcessInfo.processInfo.arguments;
  NSMutableArray *values = [NSMutableArray arrayWithObject:NSFileManager.defaultManager.currentDirectoryPath];
  if (args.count > 1) [values addObjectsFromArray:[args subarrayWithRange:NSMakeRange(1, args.count - 1)]];
  NSData *body = [[values componentsJoinedByString:@"\0"] dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
  inbox.active = true;
  if (!body || body.length > LIMIT - 2) {
    enqueue('!', NULL, 0);
    return 0;
  }
  if (values.count > 1 && !accept_args(body.bytes, (unsigned)body.length)) enqueue('!', NULL, 0);
  if (!length) return 0;
  return election_result(elect([[NSString alloc] initWithCharacters:key length:length], body));
}

// Activation shares the pre-window launch FIFO. Called on the main queue only.
void nb_launch_task(uint32_t item) {
  if (inbox.active) push_text('t', [@(item) stringValue]);
}

void nb_launch_notification(NSArray<NSString *> *fields) {
  if (inbox.active) push_text('n', [fields componentsJoinedByString:@"\0"]);
}

int32_t nb_app_info(void *out) {
  @autoreleasepool {
    NSBundle *bundle = NSBundle.mainBundle;
    NSString *dir = [bundle.bundlePath.pathExtension isEqual:@"app"] ?
        bundle.resourcePath : bundle.executablePath.stringByDeletingLastPathComponent;
    NSData *info = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:@"nativebit.info"]];
    if (!info || info.length > 8192 || dir.length > 32767) return 0;
    NSMutableData *data = [[dir dataUsingEncoding:NSUTF16LittleEndianStringEncoding] mutableCopy];
    [data increaseLengthBy:2];
    [data appendData:info];
    memcpy(out, data.bytes, data.length);
    return (int32_t)data.length;
  }
}
