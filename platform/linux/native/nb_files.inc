#include <dirent.h>
#include <fcntl.h>
#include <filesystem>
#include <functional>
#include <glib-unix.h>
#include <spawn.h>
#include <sys/inotify.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include "../../common/nb_posix_process.h"

namespace nbfiles {
struct Directory {
  DIR *stream=nullptr;
  dirent *peek=nullptr;
  ~Directory() { if (stream) closedir(stream); }
  DIR *get() const { return stream; }
  void reset(DIR *p) { stream=p; }
  explicit operator bool() const { return stream; }
};
struct Watch {
  int fd=-1;
  GSource *source=nullptr;
  std::map<int,std::filesystem::path> roots;
  void clear() {
    if (source) { g_source_destroy(source); g_source_unref(source); source=nullptr; }
    if (fd>=0) { close(fd); fd=-1; }
    roots.clear();
  }
  ~Watch() { clear(); }
};
static int64_t modified(const std::filesystem::path &p) {
  struct stat s;
  if (lstat(p.c_str(),&s)) throw std::system_error(errno,std::generic_category());
  return s.st_mtim.tv_sec*1000+s.st_mtim.tv_nsec/1000000;
}
}
#include "../../common/nb_files.h"

namespace nbfiles {
static std::string temporary_id() {
  g_autofree char *id=g_uuid_string_random();
  return id;
}
#include "../../common/nb_posix_files.h"

// A single worker owns the enumeration handles and inotify sources. Even
// manual service queues (without a GTK main loop) can receive file changes.
static GMainContext *worker() {
  static auto context=[] {
    auto c=g_main_context_new();
    g_thread_unref(g_thread_new("nb-files",[](void *p)->void * {
      auto loop=g_main_loop_new(static_cast<GMainContext *>(p),false);
      g_main_loop_run(loop);
      return nullptr;
    },c));
    return c;
  }();
  return context;
}
static void serial(std::function<void()> task) {
  auto source=g_idle_source_new();
  g_source_set_priority(source,G_PRIORITY_DEFAULT);
  g_source_set_callback(source,[](void *p)->gboolean {
    std::unique_ptr<std::function<void()>> run(static_cast<std::function<void()>*>(p));
    (*run)();
    return G_SOURCE_REMOVE;
  },new std::function<void()>(std::move(task)),nullptr);
  g_source_attach(source,worker());
  g_source_unref(source);
}
static void stop_watch(Held j) { j->watch.clear(); }
static gboolean changed(int fd,GIOCondition,void *ptr) {
  auto j=*static_cast<Held *>(ptr);
  if (j->closed) return G_SOURCE_REMOVE;
  alignas(inotify_event) char buf[32768];
  auto n=read(fd,buf,sizeof buf);
  if (n<0 && (errno==EINTR || errno==EAGAIN)) return G_SOURCE_CONTINUE;
  Text paths;
  bool rescan=false;
  try {
    auto &roots=j->watch.roots;
    for (ssize_t i=0;i<n;) {
      auto &e=*reinterpret_cast<const inotify_event *>(buf+i);
      i+=sizeof e+e.len;
      // A directory can arrive with a whole tree already inside it. Register
      // the new tree before reporting Rescan, also after kernel overflow.
      if (e.mask & (IN_ISDIR|IN_MOVE_SELF|IN_DELETE_SELF|IN_IGNORED|IN_Q_OVERFLOW)) {
        stop_watch(j);
        start_watch(j);
        return G_SOURCE_REMOVE;
      }
      if (rescan) continue;
      if (!paths.empty()) paths+=u'\0';
      paths+=(roots.at(e.wd)/e.name).u16string();
      if (paths.size()>32768) { paths.clear(); rescan=true; }
    }
    j->event(std::move(paths),n>0 ? 1 : -11);
  } catch (...) { j->event({},j->watch.source ? 1 : -11); }
  return n>0 ? G_SOURCE_CONTINUE : G_SOURCE_REMOVE;
}
static void start_watch(Held j) {
  auto root=fs::canonical(Path(j->name));
  auto &w=j->watch;
  w.fd=inotify_init1(IN_CLOEXEC|IN_NONBLOCK);
  check(w.fd>=0);
  auto add=[&](const Path &p) {
    int id=inotify_add_watch(w.fd,p.c_str(),IN_ONLYDIR|IN_DONT_FOLLOW|IN_CREATE|IN_DELETE|
      IN_MOVED_FROM|IN_MOVED_TO|IN_MODIFY|IN_ATTRIB|IN_MOVE_SELF|IN_DELETE_SELF);
    if (id<0 && p!=root && (errno==ENOENT || errno==ENOTDIR)) return;
    check(id>=0);
    w.roots.emplace(id,p);
  };
  add(root);
  for (auto &e:fs::recursive_directory_iterator(root)) {
    if (j->closed) return;
    if (fs::is_directory(e.symlink_status())) add(e.path());
  }
  w.source=g_unix_fd_source_new(w.fd,G_IO_IN);
  g_source_set_callback(w.source,G_SOURCE_FUNC(changed),new Held(j),[](void *p){ delete static_cast<Held *>(p); });
  g_source_attach(w.source,worker());
  j->event();
}
}
