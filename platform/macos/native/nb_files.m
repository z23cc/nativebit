#import <Foundation/Foundation.h>
@import CoreServices;
#include <dirent.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <functional>
#include <filesystem>

// Only executables using this archive member need libc++.
__asm__(".linker_option \"-lc++\"");
namespace nbfiles {
struct Directory : std::unique_ptr<DIR, decltype(&closedir)> {
  Directory() : unique_ptr(nullptr, closedir) {}
  dirent *peek = nullptr;
};
using Watch = FSEventStreamRef;
static int64_t modified(const std::filesystem::path &p) {
  struct stat s;
  if (lstat(p.c_str(), &s)) throw std::system_error(errno, std::generic_category());
  return s.st_mtimespec.tv_sec * 1000 + s.st_mtimespec.tv_nsec / 1000000;
}
}
#include "../../common/nb_files.h"

namespace nbfiles {
static dispatch_queue_t worker = dispatch_queue_create("nativebit.files", DISPATCH_QUEUE_SERIAL);
static void serial(std::function<void()> task) {
  dispatch_async(worker, ^{ @autoreleasepool { task(); } });
}
static std::string temporary_id() { return NSUUID.UUID.UUIDString.UTF8String; }
#include "../../common/nb_posix_files.h"
static void changed(ConstFSEventStreamRef, void *ctx, size_t n, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId[]) {
  Text names;
  for (size_t i = 0; i < n; ++i) {
    if ((flags[i] & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged |
                     kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)) ||
        names.size() > 32768) { names.clear(); break; }
    if (i) names += u'\0';
    try { names += Path(static_cast<char **>(paths)[i]).u16string(); }
    catch (...) { names.clear(); break; }
  }
  static_cast<Job *>(ctx)->event(std::move(names));
}
static void start_watch(Held j) {
  auto path = fs::canonical(Path(j->name));
  if (!fs::is_directory(path)) return j->event({},-5);
  NSString *root = [NSString stringWithUTF8String:path.c_str()];
  FSEventStreamContext ctx = {0, j.get(), nullptr, nullptr, nullptr};
  j->watch = FSEventStreamCreate(nullptr, changed, &ctx, (__bridge CFArrayRef)@[root],
      kFSEventStreamEventIdSinceNow, 0.04, kFSEventStreamCreateFlagFileEvents |
      kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot);
  if (!j->watch) return j->event({},-11);
  FSEventStreamSetDispatchQueue(j->watch, worker);
  j->event({},FSEventStreamStart(j->watch) ? 1 : -11);
}
static void stop_watch(Held j) {
  if (!j->watch) return;
  FSEventStreamStop(j->watch);
  FSEventStreamInvalidate(j->watch);
  FSEventStreamRelease(j->watch);
}
}
