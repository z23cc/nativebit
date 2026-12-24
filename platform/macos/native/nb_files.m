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
static Path absolute_path(Text s) { return Path(s); }
static void replace(const Path &p, const std::string &data) {
  struct stat s;
  bool exists = !lstat(p.c_str(), &s);
  if (!exists) check(errno == ENOENT);
  auto target = exists ? fs::canonical(p) : p;
  if (exists) check(!stat(target.c_str(), &s) && S_ISREG(s.st_mode));
  auto tmp = target.parent_path() / (".nb-" + std::string(NSUUID.UUID.UUIDString.UTF8String));
  int fd = open(tmp.c_str(), O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, exists ? 0600 : 0666);
  check(fd >= 0);
  bool ok = write(fd, data.data(), data.size()) == ssize_t(data.size()) &&
            (!exists || !fchmod(fd, s.st_mode & 07777)) && !fsync(fd);
  if (close(fd) || !ok || rename(tmp.c_str(), target.c_str())) {
    int error = errno;
    unlink(tmp.c_str());
    throw std::system_error(error, std::generic_category());
  }
}
int Job::list(Path p) {
  if (!dir) {
    int flags = O_DIRECTORY | O_CLOEXEC | O_RDONLY;
    int fd = open(p.c_str(), flags);
    check(fd >= 0);
    for (const auto &part : Path(other)) {
      int child = part == ".." || part == "/" ? -1 : openat(fd, part.c_str(), flags | O_NOFOLLOW);
      close(fd);
      check(child >= 0);
      fd = child;
    }
    dir.reset(fdopendir(fd));
    if (!dir) { close(fd); check(false); }
  }
  text.clear();
  int budget = limit;
  for (int i = 0; !closed;) {
    errno = 0;
    auto e = dir.peek ? dir.peek : readdir(dir.get());
    dir.peek = nullptr;
    if (!e) { check(!errno); return 0; }
    if (!strcmp(e->d_name,".") || !strcmp(e->d_name,"..")) continue;
    if (i == count) { dir.peek = e; return 1; }
    budget -= e->d_namlen;
    if (budget < 0) return -7;
    if (i++) text += u'\0';
    text += e->d_type == DT_DIR ? 'd' : e->d_type == DT_REG ? 'f' : e->d_type == DT_LNK ? 'l' : '?';
    text += Path(e->d_name).u16string();
  }
  return -9;
}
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
