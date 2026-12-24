#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <roapi.h>
#include <initguid.h>
#include <shlobj.h>
#include <propkey.h>
#include <propvarutil.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Data.Xml.Dom.h>
#include <winrt/Windows.UI.Notifications.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <set>
#include <string_view>
#include <vector>
#include "../../common/nb_services.h"
#pragma comment(lib, "windowsapp.lib")
#pragma comment(lib, "propsys.lib")

using namespace winrt::Windows::UI::Notifications;
using namespace winrt::Windows::Data::Xml::Dom;
static std::wstring identity, protocol;
static std::set<std::wstring> live;
static bool uninit;
static std::wstring shortcut, delivered;
static GUID activator;

static winrt::com_ptr<IShellLinkW> shell_link() {
  winrt::com_ptr<IShellLinkW> link;
  winrt::check_hresult(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(link.put())));
  return link;
}

static void discard_shortcut() {
  if (shortcut.empty()) return;
  try {
    auto link = shell_link();
    winrt::check_hresult(link.as<IPersistFile>()->Load(shortcut.c_str(), STGM_READ));
    PROPVARIANT value{};
    winrt::check_hresult(link.as<IPropertyStore>()->GetValue(PKEY_AppUserModel_ToastActivatorCLSID, &value));
    bool ours = value.vt == VT_CLSID && IsEqualGUID(*value.puuid, activator);
    PropVariantClear(&value);
    if (ours) {
      DeleteFileW(shortcut.c_str());
      SHChangeNotify(SHCNE_DELETE, SHCNF_PATHW, shortcut.c_str(), nullptr);
    }
  } catch (...) {}
  shortcut.clear();
}

static int create_shortcut(const std::wstring &id, const std::wstring &dir) {
  wchar_t path[MAX_PATH]{};
  DWORD n = GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (!n || n >= MAX_PATH) return E_FAIL;
  auto link = shell_link();
  winrt::check_hresult(link->SetPath(path));
  auto props = link.as<IPropertyStore>();
  PROPVARIANT value{};
  winrt::check_hresult(InitPropVariantFromString(id.c_str(), &value));
  HRESULT hr = props->SetValue(PKEY_AppUserModel_ID, value);
  PropVariantClear(&value);
  winrt::check_hresult(hr);
  GUID guid{};
  winrt::check_hresult(CoCreateGuid(&guid));
  winrt::check_hresult(InitPropVariantFromCLSID(guid, &value));
  hr = props->SetValue(PKEY_AppUserModel_ToastActivatorCLSID, value);
  PropVariantClear(&value);
  winrt::check_hresult(hr);
  winrt::check_hresult(props->Commit());
  std::wstring file = dir + L"\\" + id + L".lnk";
  wchar_t temp[MAX_PATH]{};
  auto persist = link.as<IPersistFile>();
  if (!GetTempFileNameW(dir.c_str(), L"nbd", 0, temp)) return E_FAIL;
  hr = persist->Save(temp, FALSE);
  if (FAILED(hr) || !MoveFileW(temp, file.c_str())) {
    DeleteFileW(temp);
    return FAILED(hr) ? hr : -3;
  }
  shortcut.swap(file);
  activator = guid;
  SHChangeNotify(SHCNE_CREATE, SHCNF_PATHW, shortcut.c_str(), nullptr);
  return 1;
}

extern "C" int nb_notify_develop(const wchar_t *s, int n) {
  if (!identity.empty()) return -3;
  if (n <= 0 || n > 100) return -2;
  std::wstring id(s, n);
  if (id.find_first_not_of(L"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_") != id.npos) return -2;
  id = L"NativeBit.Dev." + id;
  HRESULT hr = RoInitialize(RO_INIT_SINGLETHREADED);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) return hr;
  uninit = SUCCEEDED(hr);
  wchar_t path[MAX_PATH]{};
  int result = E_FAIL;
  try {
    if (SUCCEEDED(SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr, 0, path)))
      result = create_shortcut(id, path);
  } catch (...) { result = winrt::to_hresult().value; }
  if (result == 1) identity.swap(id);
  else if (uninit) { RoUninitialize(); uninit = false; }
  return result;
}

extern "C" int nb_notify_ids(wchar_t *buf, int cap) {
  if (cap <= 0 || delivered.size() > static_cast<size_t>(cap)) return 0;
  int n = static_cast<int>(delivered.size());
  memcpy(buf, delivered.data(), delivered.size()*sizeof(wchar_t));
  delivered.clear();
  return n;
}

static bool installed(const std::wstring &id, const std::wstring &scheme) {
  wchar_t path[MAX_PATH], target[MAX_PATH], exe[MAX_PATH];
  if (FAILED(SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr, 0, path))) return false;
  winrt::com_ptr<IShellLinkW> link;
  winrt::check_hresult(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(link.put())));
  auto file = std::wstring(path) + L"\\" + id + L".lnk";
  if (FAILED(link.as<IPersistFile>()->Load(file.c_str(), STGM_READ)) ||
      FAILED(link->GetPath(target, MAX_PATH, nullptr, SLGP_RAWPATH)) ||
      !GetModuleFileNameW(nullptr, exe, MAX_PATH) || _wcsicmp(exe, target)) return false;
  std::wstring key = scheme + L"\\shell\\open\\command";
  wchar_t command[2 * MAX_PATH];
  DWORD bytes = sizeof command;
  if (RegGetValueW(HKEY_CLASSES_ROOT, key.c_str(), nullptr, RRF_RT_REG_SZ, nullptr, command, &bytes) ||
      _wcsicmp(command, (std::wstring(L"\"") + exe + L"\" --nb-url \"%1\"").c_str())) return false;
  auto props = link.as<IPropertyStore>();
  PROPVARIANT value{};
  if (FAILED(props->GetValue(PKEY_AppUserModel_ID, &value))) return false;
  bool matched = value.vt == VT_LPWSTR && id == value.pwszVal;
  PropVariantClear(&value);
  if (!matched || FAILED(props->GetValue(PKEY_AppUserModel_ToastActivatorCLSID, &value))) return false;
  bool stub = value.vt == VT_CLSID;
  PropVariantClear(&value);
  return stub;
}

extern "C" int nb_notify_init(const wchar_t *config, int n) {
  if (!identity.empty()) return -1;
  std::wstring s(config, n);
  auto i = s.find(L'\0');
  if (!i || i > 128 || i + 1 >= s.size() || s.find(L'\0', i+1) != s.npos) return 0;
  auto id = s.substr(0, i), scheme = s.substr(i+1);
  if (id.find_first_not_of(L"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-_") != id.npos ||
      scheme.find_first_not_of(L"abcdefghijklmnopqrstuvwxyz0123456789+.-") != scheme.npos) return 0;
  HRESULT hr = RoInitialize(RO_INIT_SINGLETHREADED);
  if (FAILED(hr) && hr != RPC_E_CHANGED_MODE) return -1;
  uninit = SUCCEEDED(hr);
  try {
    if (installed(id, scheme)) {
      identity = id;
      protocol = scheme + L":nb-toast/";
      return 1;
    }
  } catch (...) {}
  if (uninit) RoUninitialize();
  return 0;
}

static void remove_notice(const std::wstring &id) {
  ToastNotificationManager::History().Remove(id, L"NativeBit", identity);
  live.erase(id);
}

static XmlDocument content(const std::wstring &, bool);
static int submit(int op, const std::wstring &s) {
  if (op == 3) { remove_notice(s); return 1; }
  if (op == 4) { while (!live.empty()) remove_notice(*live.begin()); return 1; }
  if (op == 7) {
    ToastNotificationManager::History().RemoveGroup(L"NativeBit", identity);
    live.clear();
    return 1;
  }
  if (op == 8) {
    QUERY_USER_NOTIFICATION_STATE state{};
    HRESULT hr = SHQueryUserNotificationState(&state);
    if (FAILED(hr)) return hr;
    return state == QUNS_ACCEPTS_NOTIFICATIONS ? 1 : 2;
  }
  if (op == 9) {
    delivered.clear();
    for (auto const &note : ToastNotificationManager::History().GetHistory(identity)) {
      if (note.Group() != L"NativeBit") continue;
      if (!delivered.empty()) delivered += L'\n';
      delivered += note.Tag().c_str();
      if (delivered.size() > 65536) { delivered.clear(); return -2; }
    }
    return 1;
  }
  auto notifier = ToastNotificationManager::CreateToastNotifier(identity);
  if (notifier.Setting() != NotificationSetting::Enabled) return 2;
  if (op != 2 && op != 6) return 1;
  auto xml = content(s, op == 6);
  if (!xml) return 3;
  ToastNotification note(xml);
  auto id = s.substr(0,s.find(L'\0'));
  note.Group(L"NativeBit");
  note.Tag(id);
  if (std::wstring_view(note.Tag()) != std::wstring_view(id)) return E_INVALIDARG;
  notifier.Show(note);
  live.insert(id);
  return 1;
}

static XmlDocument content(const std::wstring &s, bool silent) {
  std::vector<std::wstring> fields;
  for (size_t i = 0; i <= s.size();) {
    auto end = s.find(L'\0', i);
    fields.push_back(s.substr(i, end-i));
    if (end == s.npos) break;
    i = end+1;
  }
  XmlDocument xml;
  if (protocol.empty() && fields.size() > 3) return nullptr;
  xml.LoadXml(L"<toast><visual><binding template='ToastGeneric'/></visual></toast>");
  auto toast = xml.DocumentElement();
  const auto launch = protocol + fields[0];
  if (!protocol.empty()) {
    toast.SetAttribute(L"activationType", L"protocol");
    toast.SetAttribute(L"launch", launch);
  }
  if (silent) {
    auto audio = xml.CreateElement(L"audio");
    audio.SetAttribute(L"silent", L"true");
    toast.AppendChild(audio);
  }
  auto binding = xml.SelectSingleNode(L"//binding");
  for (int i : {1, 2}) {
    auto text = xml.CreateElement(L"text");
    text.AppendChild(xml.CreateTextNode(fields[i]));
    binding.AppendChild(text);
  }
  if (fields.size() > 3) {
    auto actions = xml.CreateElement(L"actions");
    for (size_t i = 3; i < fields.size(); i += 3) {
      auto button = xml.CreateElement(L"action");
      button.SetAttribute(L"activationType", L"protocol");
      button.SetAttribute(L"content", fields[i+2]);
      button.SetAttribute(L"arguments", launch + L"/" + fields[i+1]);
      actions.AppendChild(button);
    }
    toast.AppendChild(actions);
  }
  return xml;
}

extern "C" void nb_notify_send(int64_t q, int ticket, int op, const wchar_t *s, int n) {
  nb_services_hold(q);
  int code;
  try { code = submit(op, std::wstring(s,n)); }
  catch (...) { code = winrt::to_hresult().value; }
  nb_services_done(q, ticket, code);
}

extern "C" void nb_notify_close() {
  for (auto &id : live) {
    try { ToastNotificationManager::History().Remove(id, L"NativeBit", identity); } catch (...) {}
  }
  live.clear();
  discard_shortcut();
  protocol.clear();
  delivered.clear();
  identity.clear();
  if (uninit) RoUninitialize();
}
