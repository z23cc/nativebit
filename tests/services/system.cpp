// Run only from the hosted CI job. Never accepts a path from the command line.
#include "../../platform/common/nb_services.h"
#include "../../platform/common/nb_host_core.h"
#include <algorithm>
#include <cassert>
#include <chrono>
#include <cerrno>
#include <optional>
#include <string>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <thread>
#include <vector>
#ifdef _WIN32
#define NOMINMAX
#include <windows.h>
#include <shellapi.h>
#include <commctrl.h>
#include <sherrors.h>
#include "../../platform/windows/native/nb_win_internal.h"
#include <wtsapi32.h>
#else
#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import "../../platform/macos/native/nb_login.h"
#endif
#include "files.h"
#include "double_tap.h"
#include "process.h"
extern "C" void nb_links_send(int64_t, int32_t, int, const char16_t *, int);

extern "C" int nb_notify_init(const char16_t *, int);
extern "C" int nb_indicate(int64_t, uint32_t, int, int);

extern "C" int32_t nb_settings_clock(uint16_t *, int32_t);
extern "C" int32_t nb_settings_read(uint16_t *, int32_t);
extern "C" int32_t nb_settings_units();
extern "C" int64_t nb_settings_start(int64_t);
extern "C" int32_t nb_settings_reader(int64_t);
extern "C" int32_t nb_settings_scrollbars(int64_t);
extern "C" int32_t nb_settings_take(int64_t);
extern "C" void nb_settings_stop(int64_t);

static void settings(int64_t app) {
  auto handle = nb_settings_start(app);
  assert(handle && nb_settings_take(handle));
  assert(!nb_settings_take(handle));
  int reader=nb_settings_reader(handle);
  assert(reader==0 || reader==1);
  int bars=nb_settings_scrollbars(handle);
  assert(bars==0 || bars==1);
  uint16_t buf[32768];
  assert(!nb_settings_read(buf, 1));
  int n = nb_settings_read(buf, 32768);
  assert(n > 0 && n <= 32768 && std::count(buf, buf + n, 10) == 6);
  int units = nb_settings_units(), measure = units % 16, temperature = units / 16;
  assert(measure >= 1 && measure <= 3);
#ifdef _WIN32
  assert(temperature == 0);
#else
  assert(temperature == 1 || temperature == 2);
#endif
  assert(!nb_settings_clock(buf, 1));
  n = nb_settings_clock(buf, 32768);
  assert(n > 1 && n <= 32768);
  auto split = std::find(buf, buf + n, 10);
  assert(split < buf + n - 1);
#ifdef _WIN32
  wchar_t date[256];
  int size = GetLocaleInfoEx(LOCALE_NAME_USER_DEFAULT, LOCALE_SSHORTDATE, date, 256);
  assert(size == buf + n - split && std::equal(split + 1, buf + n, date));
#else
  @autoreleasepool {
    NSDateFormatter *date = [NSDateFormatter new];
    date.locale = NSLocale.currentLocale;
    date.dateStyle = NSDateFormatterShortStyle;
    auto name = [NSString stringWithCharacters:buf length:split-buf];
    auto pattern = [NSString stringWithCharacters:split+1 length:buf+n-split-1];
    assert([name isEqualToString:NSTimeZone.systemTimeZone.name]);
    assert([pattern isEqualToString:date.dateFormat]);
    [NSNotificationCenter.defaultCenter postNotificationName:NSSystemClockDidChangeNotification object:nil];
    assert(nb_settings_take(handle) == 2 && !nb_settings_take(handle));
    assert(bars == (NSScroller.preferredScrollerStyle == NSScrollerStyleOverlay));
    [NSNotificationCenter.defaultCenter postNotificationName:NSPreferredScrollerStyleDidChangeNotification object:nil];
    assert(nb_settings_take(handle) == 1);
  }
#endif
  nb_settings_stop(handle);
}

struct ProbePanel { int64_t queue, ticket, app, window, length; };
extern "C" void nb_alert(const ProbePanel *, const char16_t *);
extern "C" void nb_share(const ProbePanel *, const char16_t *);
#ifndef _WIN32
extern "C" void nb_sample(const ProbePanel *, const char16_t *);
extern "C" void nb_preview(const ProbePanel *, const char16_t *);
#endif

using namespace std::chrono;
namespace fs = std::filesystem;

static void poll(int64_t app, int wait) {
  NbDispatchEntry events[64];
  int n = nb_host_peek_dispatch(app, wait, events, 64);
  assert(n >= 0);
  for (int i = 0; i < n; ++i) {
    nb_host_consume_dispatch_entry(app, events[i].channel, events[i].payload_handle);
    if (events[i].barrier_serial) nb_host_ack_barrier(app, events[i].barrier_serial);
  }
}

// `limit` covers work that another process does, such as Explorer opening a window.
static int expect(const char *step, int64_t app, int64_t q, int id, std::optional<int> expected, bool sleeping = false,
                  seconds limit = seconds(8)) {
  char want[16] = "failure";
  if (expected) std::snprintf(want, sizeof(want), "0x%08X", unsigned(*expected));
  std::fprintf(stderr, "[services] %s waiting for ticket=%d expected=%s\n", step, id, want);
  int32_t code = -100;
  auto begin = steady_clock::now();
  // One poll outlasts the limit, so a missed wake cannot pass by waiting for its timeout.
  int ticket = 0;
  milliseconds longest(0);
  while (!ticket) {
    auto before = steady_clock::now();
    poll(app, static_cast<int>(milliseconds(limit + seconds(2)).count()));
    auto after = steady_clock::now();
    longest = std::max(longest, duration_cast<milliseconds>(after - before));
    ticket = nb_services_take(q, &code);
    if (after - begin >= limit) break;
  }
  std::fprintf(stderr, "[services] %s ticket=%d expected_ticket=%d code=0x%08X expected=%s longest_poll_ms=%lld\n",
               step, ticket, id, unsigned(code), want, static_cast<long long>(longest.count()));
  std::fflush(stderr);
  assert(steady_clock::now() - begin < limit);
  assert(ticket == id && (!expected || code == *expected));
  if (sleeping) assert(longest >= milliseconds(30));
  poll(app, 0);
  int32_t extra;
  assert(nb_services_take(q, &extra) == 0);
  return code;
}

static void wake(int64_t app, int64_t q, int id) {
  poll(app, 0);
  nb_services_hold(q);
  std::thread worker([=] {
    std::this_thread::sleep_for(milliseconds(200));
    nb_services_done(q, id, 42);
  });
  expect(id == 1 ? "wake/no-window" : "wake/window", app, q, id, 42, true);
  worker.join();
}

#ifdef _WIN32
static unsigned ticks;
static void CALLBACK tick(HWND, UINT, UINT_PTR, DWORD) { ++ticks; }

static BOOL CALLBACK find_alert(HWND h, LPARAM out) {
  DWORD pid;
  DWORD thread = GetWindowThreadProcessId(h, &pid);
  if (pid != GetCurrentProcessId() || thread == GetCurrentThreadId() || !IsWindowVisible(h)) return TRUE;
  HWND owner = GetWindow(h, GW_OWNER);
  if (!owner || GetWindowThreadProcessId(owner, nullptr) != GetCurrentThreadId()) return TRUE;
  wchar_t name[64]{};
  if (!GetClassNameW(h, name, 64) || wcscmp(name, L"#32770")) return TRUE;
  *reinterpret_cast<HWND *>(out) = h;
  return FALSE;
}

static void alert(int64_t app, int64_t q, int64_t win, int ticket, int expected) {
  const char16_t input[] = u"0\0" u"0\0" u"2\0" u"Sync\0\0First\0Second\0Cancel";
  ProbePanel panel{q, ticket, app, nb_host_window_id(win), sizeof(input)/sizeof(char16_t)-1};
  std::fprintf(stderr, "[alert] opening ticket=%d\n", ticket);
  nb_alert(&panel, input);
  HWND dialog = nullptr;
  auto limit = steady_clock::now() + seconds(8);
  while (!dialog) {
    poll(app, 20);
    int32_t code;
    if (int id = nb_services_take(q, &code)) {
      std::fprintf(stderr, "[alert] early ticket=%d code=0x%08X\n", id, unsigned(code));
      assert(false);
    }
    EnumWindows(find_alert, reinterpret_cast<LPARAM>(&dialog));
    assert(steady_clock::now() < limit);
  }
  HWND owner = GetWindow(dialog, GW_OWNER);
  ticks = 0;
  auto timer = SetTimer(nullptr, 0, 20, tick);
  assert(timer);
  while (ticks < 5 && steady_clock::now() < limit) poll(app, 50);
  KillTimer(nullptr, timer);
  std::fprintf(stderr, "[alert] ticket=%d ticks=%u disabled=%d\n", ticket, ticks, !IsWindowEnabled(owner));
  assert(ticks >= 5 && IsWindowVisible(dialog) && !IsWindowEnabled(owner));
  if (expected == 1) {
    panel.ticket = 18;
    nb_alert(&panel, input);
    expect("alert/busy", app, q, 18, -3);
    assert(PostMessageW(dialog, TDM_CLICK_BUTTON, 11, 0));
  } else if (expected == 2) {
    assert(PostMessageW(dialog, WM_KEYDOWN, VK_ESCAPE, 1));
  } else {
    nb_host_window_destroy(win);
  }
  expect(expected == 1 ? "alert/second" : expected == 2 ? "alert/esc" : "alert/owner-gone",
         app, q, ticket, expected);
  assert(!IsWindow(dialog));
  if (expected >= 0) assert(IsWindowEnabled(owner));
}

static long long bin_items() {
  SHQUERYRBINFO info{};
  info.cbSize = sizeof(info);
  assert(SUCCEEDED(SHQueryRecycleBinW(fs::current_path().root_path().c_str(), &info)));
  return info.i64NumItems;
}

static void oversize(int64_t app, int64_t q) {
  auto folder = fs::current_path() / "oversize-folder";
  fs::create_directory(folder);
  auto path = folder / "oversize.bin";
  std::ofstream out(path, std::ios::binary);
  std::string block(1 << 20, 'x');
  for (int i = 0; i < 20; ++i) out << block;
  out.close();
  assert(fs::file_size(path) == 20 * block.size());
  auto check = [&](const fs::path &target, int ticket, const char *step) {
    auto before = bin_items();
    auto s = target.u16string();
    nb_links_send(q, ticket, 4, s.data(), static_cast<int>(s.size()));
    int code = expect(step, app, q, ticket, std::nullopt);
    auto delta = bin_items() - before;
    bool left = fs::exists(path);
    std::fprintf(stderr, "[services] %s code=0x%08X still_there=%d bin_delta=%+lld\n",
                 step, unsigned(code), left, delta);
    assert(left && fs::file_size(path) == 20 * block.size() && delta == 0);
    assert(code == COPYENGINE_E_RECYCLE_SIZE_TOO_BIG);
    std::ifstream in(path, std::ios::binary);
    std::string data(block.size(), '\0');
    for (int i = 0; i < 20; ++i) {
      in.read(data.data(), data.size());
      assert(in && data == block);
    }
  };
  check(path, 9, "trash/oversize");
  check(folder, 10, "trash/oversize-folder");
}
#endif

extern "C" int64_t nb_machine_start(int64_t);
extern "C" int nb_machine_next(int64_t,char16_t *,int);
extern "C" void nb_machine_stop(int64_t);
extern "C" int64_t nb_machine_hold(int,const char16_t *,int);
extern "C" int nb_machine_bind(int64_t, int, uint32_t);
extern "C" int nb_machine_login(int);
extern "C" void nb_machine_release(int64_t);

static void machine(int64_t app) {
  auto h = nb_machine_start(app);
  assert(h);
  bool power = false, keys = false, network = false;
  std::vector<int> edges;
  auto drain = [&]() {
    char16_t text[2048];
    while (int code = nb_machine_next(h, text, 2048)) {
      if (code >= 256) power = true;
      if (code >= 16 && code < 32) network = true;
      if (code < 0) {
        keys = true;
        assert(std::count(text, text-code, u'\n') == 37);
      }
      if (code > 0 && code <= 6) edges.push_back(code);
    }
  };
  for (int i=0; i<100 && !network; i++) { poll(app, 20); drain(); }
  assert(power);
  assert(keys);
  assert(network);
  edges.clear();
#ifdef _WIN32
  auto hwnd = reinterpret_cast<NbWinAppContext *>(app)->machine;
  for (WPARAM e : {PBT_APMSUSPEND, PBT_APMRESUMEAUTOMATIC}) SendMessageW(hwnd, WM_POWERBROADCAST,e,0);
  for (WPARAM e : {WTS_SESSION_LOCK,WTS_SESSION_UNLOCK}) SendMessageW(hwnd,WM_WTSSESSION_CHANGE,e,0);
#else
  for (NSString *name in @[NSWorkspaceWillSleepNotification, NSWorkspaceDidWakeNotification,
         NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification]) {
    [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:name object:nil];
  }
#endif
  drain();
  assert((edges == std::vector<int>{1,2,5,6}));
  for (int mode : {0,1}) {
    auto hold = nb_machine_hold(mode,u"NativeBit CI",12);
    assert(hold);
    nb_machine_release(hold);
  }
  constexpr uint32_t ctrl_alt_shift_f8 = (NB_VK_F8 << 8) | 0x20 | NB_MOD_CTRL | NB_MOD_ALT | NB_MOD_SHIFT;
  assert(nb_machine_bind(h, 1, ctrl_alt_shift_f8) == 0);
  assert(nb_machine_bind(h, 2, ctrl_alt_shift_f8) == 1);
#ifdef _WIN32
  SendMessageW(hwnd, WM_HOTKEY, 1, 0);
#else
  EventRef press;
  EventHotKeyID id = {0x4e424954, 1};
  assert(CreateEvent(nullptr, kEventClassKeyboard, kEventHotKeyPressed, 0, 0, &press) == noErr);
  assert(SetEventParameter(press, kEventParamDirectObject, typeEventHotKeyID, sizeof(id), &id) == noErr);
  assert(SendEventToEventTarget(press, GetApplicationEventTarget()) == noErr);
  ReleaseEvent(press);
#endif
  char16_t out[2048];
  int event;
  do { event = nb_machine_next(h, out, 2048); } while (event != 0 && event != 1025);
  assert(event == 1025);
  assert(nb_machine_bind(h, 1, 0) == 0);
  assert(nb_machine_bind(h, 2, ctrl_alt_shift_f8) == 0);
  assert(nb_machine_bind(h, 2, 0) == 0);
  modifier_pairs();
  int pair = nb_machine_bind(h, 3, 0xf2);
#ifdef _WIN32
  assert(pair==0);
#else
  assert(pair==(CGPreflightListenEventAccess() ? 0 : 2));
#endif
  if (!pair) {
    assert(nb_machine_bind(h, 4, 0xf2)==1);
    assert(!nb_machine_bind(h, 3, 0));
  }
  std::puts("MACHINE_DOUBLE_TAP_PASS");
#ifdef _WIN32
  assert(nb_machine_login(0) == 0);
  assert(nb_machine_login(2) == 1);
  int state = nb_machine_login(0);
  assert(nb_machine_login(1) == 0);
  assert(state == 1 && nb_machine_login(0) == 0);
#else
  if (@available(macOS 13, *)) {
    assert(nb_login_state(SMAppServiceStatusNotRegistered) == 0);
    assert(nb_login_state(SMAppServiceStatusEnabled) == 1);
    assert(nb_login_state(SMAppServiceStatusRequiresApproval) == 2);
    assert(nb_login_state(SMAppServiceStatusNotFound) == 0);
  }
  assert(nb_machine_login(0) == 3); // Unbundled test executable.
#endif
  std::puts("MACHINE_SHORTCUT_LOGIN_PASS");
  nb_machine_stop(h);
  std::puts("MACHINE_READ_INJECT_LEASE_PASS");
}

extern "C" int64_t nb_tray_put(int64_t,int64_t,const uint8_t *,int,int,int,const char16_t *,int,
    const char16_t *,int,const uint8_t *,int);
extern "C" int nb_tray_take(int64_t,double *);
extern "C" void nb_tray_drop(int64_t);

#ifdef _WIN32
HICON nb_tray_make_icon(const BYTE *, int, int, int);
static void tray_pixels() {
  // One half-transparent blue pixel beside a transparent one per row.
  std::vector<BYTE> pixels(32*32*4, 0);
  for (int y=0; y<32; ++y) {
    BYTE *src = pixels.data() + 4*(y*32+1);
    src[0]=128; src[1]=64; src[2]=32; src[3]=128;
  }
  HICON icon = nb_tray_make_icon(pixels.data(), 32, 128, 16);
  ICONINFO info{};
  assert(icon && GetIconInfo(icon, &info));
  BITMAPINFO fmt{};
  fmt.bmiHeader = {sizeof(BITMAPINFOHEADER), 16, -16, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
  HDC dc = CreateCompatibleDC(nullptr);
  BYTE result[16*16*4]{};
  assert(GetDIBits(dc, info.hbmColor, 0, 16, result, &fmt, DIB_RGB_COLORS) == 16);
  for (int y=0; y<16; ++y) {
    BYTE *dst = result + y*16*4;
    assert(dst[0]==255 && dst[1]==128 && dst[2]==64 && dst[3]==64 && dst[7]==0);
  }
  DeleteDC(dc);
  DeleteObject(info.hbmColor);
  DeleteObject(info.hbmMask);
  DestroyIcon(icon);
  puts("TRAY_PIXELS_PASS");
}
#endif

static void tray(int64_t app) {
#ifdef _WIN32
  tray_pixels();
#endif
  // One checked item with id 42 in an NBMN snapshot.
  uint8_t rows[] = {78,77,66,78,1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,0,1,0,0,0,
                    42,0,0,0,0,0,0,0,0,3,0,0,3,0,0,0,'P','i','n'};
  std::vector<uint8_t> pixels(32*32*4,255);
  auto put = [&](int64_t previous) {
    return nb_tray_put(app,previous,pixels.data(),32,128,previous==0,u"Probe",5,u"NB",2,rows,sizeof(rows));
  };
  auto h = put(0);
#ifdef _WIN32
  if (!h && !FindWindowW(L"Shell_TrayWnd",nullptr)) {
    std::puts("TRAY_NO_EXPLORER");
    return;
  }
#endif
  assert(h && put(h) == h && put(0) == 0);
  double v[4]{};
#ifdef _WIN32
  HWND hwnd = reinterpret_cast<NbWinAppContext *>(app)->tray;
  assert(hwnd);
  NOTIFYICONDATAW info{};
  info.cbSize=sizeof(info);
  info.hWnd=hwnd;
  info.uID=1;
  assert(Shell_NotifyIconW(NIM_DELETE,&info));
  SendMessageW(hwnd, RegisterWindowMessageW(L"TaskbarCreated"), 0, 0);
  for (int i=0;i<50 && !v[2];i++) {
    SendMessageW(hwnd, WM_APP, 0, MAKELPARAM(NIN_SELECT,1));
    nb_tray_take(h,v);
    if (!v[2]) Sleep(20);
  }
#else
  id owner = (id)(void *)h;
  NSStatusItem *item = [owner valueForKey:@"item"];
  assert([item.button.title isEqual:@"NB"] && !item.button.image.isTemplate);
  NSMenu *menu = [owner valueForKey:@"menu"];
  assert([menu itemAtIndex:0].state == NSControlStateValueOn);
  [menu performActionForItemAtIndex:0];
  assert(nb_tray_take(h,v)==3 && v[0]==42);
  [item.button performClick:nil];
  assert(nb_tray_take(h,v)==1);
#endif
  assert(v[2]>0 && v[3]>0);
  nb_tray_drop(h);
  h=put(0);
  assert(h);
  nb_tray_drop(h);
  std::puts("TRAY_PASS");
}

int main(int argc, char **argv) {
  if (argc > 1 && std::string(argv[1]) == "proc-helper") return proc_test::helper(argc,argv);
  const char *runner = std::getenv("RUNNER_ENVIRONMENT");
  if (!runner || std::string(runner) != "github-hosted") return 77;
  if (!std::getenv("GITHUB_ACTIONS") || !std::getenv("RUNNER_TEMP")) return 77;
#ifdef _WIN32
  auto app = nb_host_app_create_warp();
#else
  auto app = nb_host_app_create();
#endif
  assert(app);
  auto q = nb_services_new(app);
  assert(q);
#ifdef _WIN32
  if (argc == 2 && std::string(argv[1]) == "oversize") {
    oversize(app, q);
    nb_services_close(q);
    nb_host_app_destroy(app);
    return 0;
  }
#else
  (void)argc;
  (void)argv;
#endif
  file_test::verify(fs::current_path() / "files");
  proc_test::verify(fs::absolute(argv[0]),fs::current_path() / "process");
  settings(app);
  machine(app);
  tray(app);
  wake(app, q, 1);
  // No live owner. Every adapter must reject the request before showing UI.
  ProbePanel panel{q, 11, app, 0, 0};
  nb_share(&panel, u"");
  expect("share/no-window", app, q, 11, -4);
  panel.ticket++;
  nb_alert(&panel, u"");
  expect("alert/no-window", app, q, 12, -4);
#ifndef _WIN32
  panel.ticket++;
  nb_sample(&panel, u"");
  expect("sample/no-window", app, q, 13, -4);
  panel.ticket++;
  nb_preview(&panel, u"");
  expect("preview/no-window", app, q, 14, -4);
#endif
  auto win = nb_host_window_create(app, nullptr, 0, 240, 200);
  assert(win);
  wake(app, q, 2);
  const char16_t config[] = u"NativeBit.Uninstalled.CI\0nb-test";
  assert(nb_notify_init(config, int(sizeof(config) / 2 - 1)) == 0);
  nb_host_window_show(win);
  poll(app, 0);
  for (int op : {0, 1, 2, 3}) {
    int code = nb_indicate(app, nb_host_window_id(win), op, op == 3 ? 0 : op == 1 ? 50 : 1);
    std::fprintf(stderr, "[indicators] op=%d code=0x%08X\n", op, unsigned(code));
    assert(!code);
  }
#ifdef _WIN32
  alert(app, q, win, 15, 1);
  alert(app, q, win, 16, 2);
  const auto root = fs::current_path().root_path();
  SHQUERYRBINFO bin{};
  bin.cbSize = sizeof(bin);
  HRESULT query = SHQueryRecycleBinW(root.c_str(), &bin);
  std::fprintf(stderr, "[services] shell_window=%d drive_type=%u recycle_query=0x%08X\n",
               GetShellWindow() != nullptr, GetDriveTypeW(root.c_str()), unsigned(query));
  int missing_code = HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND);
#else
  int missing_code = ENOENT;
#endif
  auto missing = (fs::current_path() / "missing.txt").u16string();
  nb_links_send(q, 7, 3, missing.data(), static_cast<int>(missing.size()));
  expect("reveal/missing", app, q, 7, missing_code);
  const char16_t broken[] = {u'/', 0xd800};
  nb_links_send(q, 8, 1, broken, 2);
  expect("open/invalid-utf16", app, q, 8, INT32_MIN);
  auto folder = fs::current_path() / "folder";
  fs::create_directory(folder);
  auto file = folder.u16string();
  nb_links_send(q, 6, 1, file.data(), static_cast<int>(file.size()));
  expect("open/folder", app, q, 6, 0);
  auto path = fs::current_path() / "test file.txt";
  std::ofstream(path) << "throwaway";
  auto s = path.u16string();
  nb_links_send(q, 3, 3, s.data(), static_cast<int>(s.size()));
  expect("reveal", app, q, 3, 0, false, seconds(30));
  assert(fs::exists(path));
  nb_links_send(q, 4, 4, s.data(), static_cast<int>(s.size()));
  expect("trash", app, q, 4, 0);
  assert(!fs::exists(path));
#ifdef _WIN32
  alert(app, q, win, 17, -1);
#else
  nb_host_window_destroy(win);
#endif
  nb_services_hold(q);
  nb_services_close(q);
  nb_host_app_destroy(app);
  std::thread late([=] { nb_services_done(q, 5, 1); });
  late.join();
}
