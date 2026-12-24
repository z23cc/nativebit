#include "../../platform/common/nb_host_core.h"
#include <cassert>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <filesystem>
#ifdef _WIN32
#include <windows.h>
#include <shobjidl.h>
#endif
#ifdef __APPLE__
#import <AppKit/AppKit.h>
#endif

extern "C" int nb_tasks(int64_t, const uint8_t *, int);
extern "C" int nb_recent(const char16_t *, int);
extern "C" int nb_launch_start(const char16_t *, int);
extern "C" int nb_launch_take(void *);
extern "C" int nb_launch_attach(int64_t);
extern "C" void nb_launch_close();
static unsigned char buffer[1048576];

int main() {
  auto runner = std::getenv("RUNNER_ENVIRONMENT");
  if (!runner || std::string(runner) != "github-hosted" || !std::getenv("GITHUB_ACTIONS")) return 77;
  const char *name = std::getenv("NB_TEST_KEY");
  std::string id = name ? name : "";
  std::u16string key(id.begin(), id.end());
  if (std::getenv("NB_RACE")) {
    puts("ready"); fflush(stdout);
    assert(getchar() == '!');
  }
  int result = nb_launch_start(key.data(), static_cast<int>(key.size()));
  assert(result == -1 || result == 0);
  puts(result ? "secondary" : "primary");
  fflush(stdout);
  if (result) return 0;
#ifdef __APPLE__
  int64_t app = 0;
  if (std::getenv("NB_APPKIT")) {
    app = nb_host_app_create();
    assert(app && nb_launch_attach(app));
    [NSApp.delegate application:NSApp openURLs:@[[NSURL URLWithString:@"web+notes://one"],
        [NSURL fileURLWithPath:@"/a b"], [NSURL fileURLWithPath:@"/second"]]];
    [NSApp.delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:NO];
    [NSApp.delegate applicationShouldHandleReopen:NSApp hasVisibleWindows:YES];
  }
#endif
  if (std::getenv("NB_TASKS")) {
    uint8_t rows[] = {78,77,66,78,1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,0,1,0,0,0,
                      42,0,0,0,0,0,0,0,0,1,0,0,3,0,0,0,'N','e','w'};
#ifdef __APPLE__
    assert(nb_tasks(app, rows, sizeof(rows)));
    NSMenu *menu = [NSApp.delegate applicationDockMenu:NSApp];
    assert(menu.numberOfItems == 1);
    [menu performActionForItemAtIndex:0];
#else
    int64_t app = 0;
    assert(SUCCEEDED(SetCurrentProcessExplicitAppUserModelID(L"NativeBit.CI.TaskProbe")));
    assert(nb_tasks(app, rows, sizeof(rows)));
#endif
    auto path = (std::filesystem::current_path() / "notes.txt").u16string();
    assert(nb_recent(path.data(), static_cast<int>(path.size())));
    assert(nb_recent(u"",0));
    rows[20] = 0;
    assert(nb_tasks(app, rows, 24));
    puts("RECENTS_PASS");
    fflush(stdout);
  }
  while (getchar() == '?') {
    int n = nb_launch_take(buffer);
    for (int i = 0; i < n; i++) printf("%02x", buffer[i]);
    puts("");
    fflush(stdout);
  }
  nb_launch_close();
#ifdef __APPLE__
  if (app) nb_host_app_destroy(app);
#endif
}
