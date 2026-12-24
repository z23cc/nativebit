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

static int submit(int op, const std::wstring &s) {
  if (op == 3) { remove_notice(s); return 1; }
  if (op == 4) { while (!live.empty()) remove_notice(*live.begin()); return 1; }
  auto notifier = ToastNotificationManager::CreateToastNotifier(identity);
  if (notifier.Setting() != NotificationSetting::Enabled) return 2;
  if (op != 2) return 1;
  std::vector<std::wstring> fields;
  for (size_t i = 0; i <= s.size();) {
    auto end = s.find(L'\0', i);
    fields.push_back(s.substr(i, end-i));
    if (end == s.npos) break;
    i = end+1;
  }
  XmlDocument xml;
  xml.LoadXml(L"<toast activationType='protocol'><visual><binding template='ToastGeneric'/></visual></toast>");
  auto toast = xml.DocumentElement();
  const auto launch = protocol + fields[0];
  toast.SetAttribute(L"launch", launch);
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
  ToastNotification note(xml);
  note.Group(L"NativeBit");
  note.Tag(fields[0]);
  if (std::wstring_view(note.Tag()) != std::wstring_view(fields[0])) return E_INVALIDARG;
  notifier.Show(note);
  live.insert(fields[0]);
  return 1;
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
  identity.clear();
  if (uninit) RoUninitialize();
}
