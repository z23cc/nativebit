#include <sys/prctl.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include "../../../../tests/services/files.h"
#include "../../../../tests/services/process.h"

static void files(const char *exe) {
  using namespace file_test;
  auto base=fs::path(g_getenv("XDG_RUNTIME_DIR"));
  assert(!prctl(PR_SET_CHILD_SUBREAPER,1));
  proc_test::verify(fs::absolute(exe),base/"process");
  verify(base/"files");
  auto bus=nb_services_new(0);
  for (auto dir:{u"data",u"cache",u"tmp"}) {
    Request r(u"folder",dir,"org.nativebit.test");
    assert(r.pull(bus)==0 && fs::is_directory(P(r.text())));
    assert(P(r.text()).filename()=="org.nativebit.test");
  }
  auto root=base/"root";
  auto sub=root/"one"/"two";
  fs::create_directories(sub);
  fs::create_directory_symlink(base,root/"loop");
  Request list(u"list",root,"loop");
  assert(list.pull(bus)<0);
  // One unlink generates a single hint. A create plus a write may coalesce into Rescan.
  std::ofstream(sub/"marker")<<"one";
  std::ofstream(sub/"second")<<"two";
  Request watch(u"watch",root);
  assert(watch.pull(bus)==1 && watch.text().empty());
  fs::remove(sub/"marker");
  assert(watch.pull(bus)==1 && watch.text().find(u"one/two/marker")!=S::npos);
  Request moved(u"watch",root);
  assert(moved.pull(bus)==1);
  fs::rename(root/"one",root/"changed");
  assert(moved.pull(bus)==1 && moved.text().empty());
  fs::remove(root/"changed"/"two"/"second");
  assert(moved.pull(bus)==1 && moved.text().find(u"changed/two/second")!=S::npos);
  nb_services_close(bus);
  puts("LINUX_RECURSIVE_WATCH_PASS");
}
