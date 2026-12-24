#define _WIN32_WINNT 0x0A00
#include "nb_win_internal.h"
#include "../../common/nb_double_tap.h"
#include <shellapi.h>
#include <ocidl.h>
#include <netlistmgr.h>
#include <wtsapi32.h>
#include <wrl.h>
#include <deque>
#include <map>
#include <dwmapi.h>
#pragma comment(lib, "wtsapi32.lib")
#pragma comment(lib, "uuid.lib")
using namespace Microsoft::WRL;

namespace {
struct Changes : RuntimeClass<RuntimeClassFlags<ClassicCom>, INetworkListManagerEvents, INetworkCostManagerEvents> {
  std::atomic<HWND> target{nullptr};
  HRESULT changed() { if (auto hwnd = target.load()) PostMessageW(hwnd, WM_APP, 0, 0); return S_OK; }
  HRESULT STDMETHODCALLTYPE ConnectivityChanged(NLM_CONNECTIVITY) override { return changed(); }
  HRESULT STDMETHODCALLTYPE CostChanged(DWORD, NLM_SOCKADDR *) override { return changed(); }
  HRESULT STDMETHODCALLTYPE DataPlanStatusChanged(NLM_SOCKADDR *) override { return changed(); }
};
struct Machine {
  NbTap taps{};
  HHOOK keyboard=nullptr, mouse=nullptr;
  NbWinAppContext *app;
  std::deque<int> queue{7, 8, 9, 15};
  HANDLE low = CreateMemoryResourceNotification(LowMemoryResourceNotification), watch = nullptr;
  std::map<int, int> down;
  static void CALLBACK pressure(void *context, BOOLEAN) {
    PostMessageW(static_cast<HWND>(context), WM_APP+1, 0, 0);
  }
  void arm(HWND hwnd) {
    if (watch) UnregisterWaitEx(watch, INVALID_HANDLE_VALUE);
    watch = nullptr;
    if (low) RegisterWaitForSingleObject(&watch, low, pressure, hwnd, INFINITE, WT_EXECUTEONLYONCE);
  }
  HPOWERNOTIFY power[4]{};
  bool owns_com = SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED));
  ComPtr<INetworkListManager> network;
  ComPtr<Changes> changes = Make<Changes>();
  ComPtr<IConnectionPoint> subscriptions[2];
  DWORD cookie[2]{};
  void push(int code) {
    if (queue.size() < 256) queue.push_back(code);
    else if (queue.size() == 256) queue.push_back(10);
    nb_win_ledger_wake_ui(app);
  }
};
// Low-level callbacks run on the installing UI thread. Never consume a key.
thread_local Machine *tapOwner = nullptr;
LRESULT CALLBACK tapKey(int code, WPARAM message, LPARAM data) {
  if (code==HC_ACTION && tapOwner) {
    const auto &e=*reinterpret_cast<const KBDLLHOOKSTRUCT *>(data);
    int mod=0;
    switch (e.vkCode) {
      case VK_LSHIFT: case VK_RSHIFT: mod=1; break;
      case VK_LCONTROL: case VK_RCONTROL: mod=2; break;
      case VK_LMENU: case VK_RMENU: mod=3; break;
      case VK_LWIN: case VK_RWIN: mod=4; break;
    }
    int ticket=nb_tap_step(&tapOwner->taps,mod,!(e.flags&LLKHF_UP),e.time,GetDoubleClickTime());
    if (ticket) tapOwner->push(1024+ticket);
  }
  return CallNextHookEx(nullptr,code,message,data);
}
LRESULT CALLBACK tapButton(int code, WPARAM message, LPARAM data) {
  if (code==HC_ACTION && tapOwner && (message==WM_LBUTTONDOWN || message==WM_RBUTTONDOWN ||
      message==WM_MBUTTONDOWN || message==WM_XBUTTONDOWN)) tapOwner->taps.edges=0;
  return CallNextHookEx(nullptr,code,message,data);
}
void stopTaps(Machine *s) {
  if (tapOwner==s) tapOwner=nullptr;
  if (s->keyboard) UnhookWindowsHookEx(s->keyboard);
  if (s->mouse) UnhookWindowsHookEx(s->mouse);
  s->keyboard=s->mouse=nullptr;
}
int bindTap(Machine *s,int mod,int ticket) {
  if ((tapOwner && tapOwner!=s) || s->taps.tickets[mod]) return 1;
  if (!tapOwner) {
    auto module=GetModuleHandleW(nullptr);
    s->keyboard=SetWindowsHookExW(WH_KEYBOARD_LL,tapKey,module,0);
    s->mouse=SetWindowsHookExW(WH_MOUSE_LL,tapButton,module,0);
    if (!s->keyboard || !s->mouse) { stopTaps(s); return 2; }
    tapOwner=s;
  }
  s->taps.tickets[mod]=ticket;
  return 0;
}
LRESULT CALLBACK receive(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  auto *s = reinterpret_cast<Machine *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (!s) return DefWindowProcW(hwnd, msg, w, l);
  if (msg == WM_HOTKEY) {
    int ticket = static_cast<int>(w);
    s->push(1024 + ticket);
    // RegisterHotKey only sends down. Sample that key only while its chord is held.
    if (SetTimer(hwnd, 1, 16, nullptr)) s->down[ticket] = HIWORD(l);
    else s->push(65536 + ticket);
  }
  if (msg == WM_TIMER && w == 1) {
    for (auto it = s->down.begin(); it != s->down.end();) {
      if (GetAsyncKeyState(it->second) & 0x8000) ++it;
      else { s->push(65536 + it->first); it = s->down.erase(it); }
    }
    if (s->down.empty()) KillTimer(hwnd, 1);
  }
  if (msg == WM_APP+1) {
    s->push(11);
    SetTimer(hwnd, 2, 1000, nullptr);
  }
  if (msg == WM_TIMER && w == 2) {
    BOOL low = FALSE;
    if (s->low && QueryMemoryResourceNotification(s->low, &low) && !low) {
      KillTimer(hwnd, 2);
      s->arm(hwnd);
    }
  }
  if (msg == WM_DWMCOLORIZATIONCOLORCHANGED || msg == WM_SETTINGCHANGE) s->push(15);
  if (msg == WM_APP) s->push(8);
  if (msg == WM_INPUTLANGCHANGE) s->push(9);
  if (msg == WM_WTSSESSION_CHANGE) {
    if (w == WTS_SESSION_LOCK || w == WTS_CONSOLE_DISCONNECT || w == WTS_REMOTE_DISCONNECT) s->push(5);
    if (w == WTS_SESSION_UNLOCK || w == WTS_CONSOLE_CONNECT || w == WTS_REMOTE_CONNECT) s->push(6);
  }
  if (msg == WM_POWERBROADCAST) {
    if (w == PBT_APMSUSPEND) s->push(1);
    if (w == PBT_APMRESUMEAUTOMATIC) s->push(2);
    auto *setting = reinterpret_cast<POWERBROADCAST_SETTING *>(l);
    if (w == PBT_POWERSETTINGCHANGE && setting && setting->PowerSetting == GUID_CONSOLE_DISPLAY_STATE)
      s->push(setting->Data[0] ? 4 : 3);
    else s->push(7);
    return TRUE;
  }
  return DefWindowProcW(hwnd, msg, w, l);
}
}
extern "C" int64_t nb_machine_start(int64_t h) {
  auto *app = reinterpret_cast<NbWinAppContext *>(h);
  if (!app || app->machine) return 0;
  HWND hwnd = CreateWindowExW(0, L"STATIC", L"", WS_POPUP, 0,0,0,0,nullptr,nullptr,nullptr,nullptr);
  if (!hwnd) return 0;
  auto *s = new Machine();
  s->app = app;
  app->machine = hwnd;
  SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(s));
  SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(receive));
  s->arm(hwnd);
  WTSRegisterSessionNotification(hwnd, NOTIFY_FOR_THIS_SESSION);
  const GUID *settings[] = {&GUID_ACDC_POWER_SOURCE, &GUID_BATTERY_PERCENTAGE_REMAINING, &GUID_CONSOLE_DISPLAY_STATE, &GUID_POWER_SAVING_STATUS};
  for (int i=0; i<4; ++i) s->power[i] = RegisterPowerSettingNotification(hwnd, settings[i], DEVICE_NOTIFY_WINDOW_HANDLE);
  ComPtr<IConnectionPointContainer> container;
  if (SUCCEEDED(CoCreateInstance(CLSID_NetworkListManager, nullptr, CLSCTX_ALL, IID_PPV_ARGS(&s->network))) &&
      SUCCEEDED(s->network.As(&container)) && s->changes) {
    s->changes->target = hwnd;
    const IID ids[] = {__uuidof(INetworkListManagerEvents), __uuidof(INetworkCostManagerEvents)};
    for (int i=0; i<2; ++i) if (SUCCEEDED(container->FindConnectionPoint(ids[i], &s->subscriptions[i])))
      s->subscriptions[i]->Advise(static_cast<INetworkListManagerEvents *>(s->changes.Get()), &s->cookie[i]);
  }
  return reinterpret_cast<int64_t>(s);
}
extern "C" int nb_machine_next(Machine *s, wchar_t *buf, int cap) {
  if (s->queue.empty()) return 0;
  int code = s->queue.front();
  s->queue.pop_front();
  if (code == 15) {
    DWORD color;
    BOOL opaque;
    return SUCCEEDED(DwmGetColorizationColor(&color, &opaque)) ?
        0x1000000 | static_cast<int>(color & 0xffffff) : 13;
  }
  if (code == 7) {
    SYSTEM_POWER_STATUS p{};
    if (!GetSystemPowerStatus(&p)) return 10;
    return 256 | (p.ACLineStatus == 0 ? 128 : 0) | (p.SystemStatusFlag ? 512 : 0) |
           (p.BatteryLifePercent <= 100 && !(p.BatteryFlag & 128) ? p.BatteryLifePercent : 127);
  }
  if (code == 8) {
    VARIANT_BOOL online = VARIANT_FALSE;
    if (!s->network || FAILED(s->network->get_IsConnectedToInternet(&online))) return 10;
    ComPtr<INetworkCostManager> cost;
    DWORD c = 0;
    if (SUCCEEDED(s->network.As(&cost))) cost->GetCost(&c, nullptr);
    return 16 | (online ? 1 : 0) | (c ? 8 : 0) | ((c & 6) ? 2 : 0) | ((c & 0x70000) ? 4 : 0);
  }
  if (code != 9) return code;
  wchar_t id[KL_NAMELENGTH]{}, name[128]{};
  HKL layout = GetKeyboardLayout(0);
  GetKeyboardLayoutNameW(id);
  GetLocaleInfoW(LOWORD(reinterpret_cast<ULONG_PTR>(layout)), LOCALE_SLOCALIZEDDISPLAYNAME, name, 128);
  std::wstring text = std::wstring(id) + L"\n" + name;
  const UINT scans[] = {30,48,46,32,18,33,34,35,23,36,37,38,50,49,24,25,16,19,31,20,22,47,17,45,21,44,11,2,3,4,5,6,7,8,9,10};
  for (UINT scan : scans) {
    BYTE keys[256]{}; wchar_t out[8]{};
    int n = ToUnicodeEx(MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK_EX, layout), scan, keys, out, 8, 4, layout);
    text += L'\n';
    if (n) text.append(out, n < 0 ? 1 : n);
  }
  if (static_cast<int>(text.size()) > cap) return 10;
  memcpy(buf, text.data(), text.size()*2);
  return -static_cast<int>(text.size());
}
extern "C" void nb_machine_stop(Machine *s) {
  stopTaps(s);
  if (s->changes) s->changes->target = nullptr;
  for (int i=0; i<2; ++i) if (s->cookie[i]) s->subscriptions[i]->Unadvise(s->cookie[i]);
  for (auto p : s->power) if (p) UnregisterPowerSettingNotification(p);
  if (s->watch) UnregisterWaitEx(s->watch, INVALID_HANDLE_VALUE);
  if (s->low) CloseHandle(s->low);
  WTSUnRegisterSessionNotification(s->app->machine);
  DestroyWindow(s->app->machine);
  s->app->machine = nullptr;
  bool uninitialize = s->owns_com;
  delete s;
  if (uninitialize) CoUninitialize();
}
extern "C" int64_t nb_machine_hold(int display, const wchar_t *text, int n) {
  std::wstring reason(text, n);
  REASON_CONTEXT r{};
  r.Flags = POWER_REQUEST_CONTEXT_SIMPLE_STRING;
  r.Reason.SimpleReasonString = reason.data();
  HANDLE h = PowerCreateRequest(&r);
  if (h == INVALID_HANDLE_VALUE) return 0;
  if (!PowerSetRequest(h, display ? PowerRequestDisplayRequired : PowerRequestSystemRequired)) { CloseHandle(h); return 0; }
  return reinterpret_cast<int64_t>(h);
}
extern "C" void nb_machine_release(HANDLE h) { CloseHandle(h); }

extern "C" int nb_machine_bind(Machine *s, int ticket, uint32_t chord) {
  HWND hwnd = s->app->machine;
  if (int mod=nb_tap_modifier(chord)) return bindTap(s,mod,ticket);
  if (!chord && nb_tap_remove(&s->taps,ticket)) {
    if (!nb_tap_any(&s->taps)) stopTaps(s);
    return 0;
  }
  if (!chord) s->down.erase(ticket);
  if (!chord) return UnregisterHotKey(hwnd, ticket) ? 0 : -static_cast<int>(GetLastError());
  UINT key = chord >> 8, vk = 1;
  if ((chord & 240) == 16) {
    SHORT scan = VkKeyScanExW(static_cast<wchar_t>(key), GetKeyboardLayout(0));
    if (scan < 0 || HIBYTE(scan) != 0) return -ERROR_INVALID_PARAMETER;
    vk = LOBYTE(scan);
  } else {
    while (vk < 255 && nb_win_translate_vk(vk, 0) != key) ++vk;
    if (vk == 255) return -ERROR_INVALID_PARAMETER;
  }
  UINT mods = MOD_NOREPEAT | (chord & NB_MOD_SHIFT ? MOD_SHIFT : 0) | (chord & NB_MOD_CTRL ? MOD_CONTROL : 0) |
      (chord & NB_MOD_ALT ? MOD_ALT : 0) | (chord & NB_MOD_META ? MOD_WIN : 0);
  if (RegisterHotKey(hwnd, ticket, mods, vk)) return 0;
  DWORD error = GetLastError();
  return error == ERROR_HOTKEY_ALREADY_REGISTERED ? 1 : -static_cast<int>(error);
}

extern "C" int nb_machine_login(int op) {
  wchar_t path[MAX_PATH]{}, current[MAX_PATH + 1]{};
  DWORD n = GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (!n || n + 2 > MAX_PATH) return 3;
  if (op == 3) {
    auto result = ShellExecuteW(nullptr, L"open", L"ms-settings:startupapps", nullptr, nullptr, SW_SHOWNORMAL);
    if (reinterpret_cast<INT_PTR>(result) <= 32) return -ERROR_OPEN_FAILED;
  }
  const wchar_t *run = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
  const wchar_t *name = wcsrchr(path, L'\\');
  if (!name) return 3;
  ++name;
  std::wstring command = std::wstring(L"\"") + path + L"\"";
  DWORD bytes = sizeof(current);
  LONG status = RegGetValueW(HKEY_CURRENT_USER, run, name, RRF_RT_REG_SZ, nullptr, current, &bytes);
  bool on = status == ERROR_SUCCESS;
  if (!on && status != ERROR_FILE_NOT_FOUND) return -status;
  // Never replace or remove a different program with the same file name.
  if (on && command != current) return -ERROR_ALREADY_EXISTS;
  if (op == 2 && !on) {
    status = RegSetKeyValueW(HKEY_CURRENT_USER, run, name, REG_SZ, command.c_str(),
        static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
    return status == ERROR_SUCCESS ? 1 : -status;
  }
  if (op == 1 && on) return -RegDeleteKeyValueW(HKEY_CURRENT_USER, run, name);
  return on ? 1 : 0;
}

extern "C" int nb_machine_shell(int op, const wchar_t *, int, void *) {
  if (op != 3 && op != 4) return -1;
  std::wstring path(32768, 0);
  DWORD length = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!length || length >= path.size()) return 0;
  path.resize(length);
  if (op == 4) {
    DWORD attrs = GetFileAttributesW(path.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && !(attrs & FILE_ATTRIBUTE_DIRECTORY);
  }
  std::wstring command = L"\"" + path + L"\"";
  STARTUPINFOW start{};
  start.cb = sizeof(start);
  PROCESS_INFORMATION process{};
  if (!CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &start, &process)) return 0;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  return 1;
}
