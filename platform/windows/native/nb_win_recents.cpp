#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <propsys.h>
#include <propkey.h>
#pragma comment(lib, "propsys.lib")
#include <wrl.h>
#include <cstdint>
#include <string>

using Microsoft::WRL::ComPtr;
namespace {
struct Session {
  HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  PWSTR id = nullptr;
  Session() { GetCurrentProcessExplicitAppUserModelID(&id); }
  ~Session() {
    CoTaskMemFree(id);
    if (SUCCEEDED(hr)) CoUninitialize();
  }
};

bool append(IObjectCollection *tasks, const wchar_t *exe, UINT id, const char *text, int len) {
  std::wstring title(len, 0);
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, len, title.data(), len);
  if (!size || !id) return false;
  title.resize(size);
  std::wstring args = L"--nb-task " + std::to_wstring(id);
  PROPVARIANT name{};
  name.vt = VT_LPWSTR;
  name.pwszVal = title.data();
  ComPtr<IShellLinkW> link;
  ComPtr<IPropertyStore> props;
  return SUCCEEDED(CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&link))) &&
      SUCCEEDED(link->SetPath(exe)) && SUCCEEDED(link->SetArguments(args.c_str())) &&
      SUCCEEDED(link->SetIconLocation(exe, 0)) && SUCCEEDED(link.As(&props)) &&
      SUCCEEDED(props->SetValue(PKEY_Title, name)) && SUCCEEDED(props->Commit()) &&
      SUCCEEDED(tasks->AddObject(link.Get()));
}

bool build(ICustomDestinationList *list, const BYTE *p, int len) {
  wchar_t exe[MAX_PATH]{};
  DWORD n = GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (!n || n >= MAX_PATH || len < 24) return false;
  ComPtr<IObjectCollection> tasks;
  if (FAILED(CoCreateInstance(CLSID_EnumerableObjectCollection, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&tasks)))) return false;
  // NBMN validated by the same encoder as the menu bar. The shell only
  // supports flat tasks and receives an id, never the title as an argument.
  auto word = [](const BYTE *b) -> UINT { return b[0] | (b[1] << 8); };
  const BYTE *end = p + len;
  for (p += 24; p != end; ) {
    if (end-p < 16 || p[8] || (p[9] & 0x31) != 1) return false;
    UINT id = word(p) | (word(p+2) << 16);
    int title = static_cast<int>(word(p+12)), key = static_cast<int>(word(p+14));
    p += 16;
    if (end-p < title + key || !append(tasks.Get(), exe, id, reinterpret_cast<const char *>(p), title))
      return false;
    p += title + key;
  }
  if (len > 24 && FAILED(list->AddUserTasks(tasks.Get()))) return false;
  HRESULT recent = list->AppendKnownCategory(KDC_RECENT);
  return SUCCEEDED(recent) || recent == E_ACCESSDENIED;
}
}

extern "C" int nb_tasks(int64_t, const BYTE *p, int len) {
  Session session;
  ComPtr<ICustomDestinationList> list;
  ComPtr<IObjectArray> removed;
  UINT slots;
  if (FAILED(CoCreateInstance(CLSID_DestinationList, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&list))) ||
      (session.id && FAILED(list->SetAppID(session.id))) ||
      FAILED(list->BeginList(&slots, IID_PPV_ARGS(&removed)))) return 0;
  if (build(list.Get(), p, len) && SUCCEEDED(list->CommitList())) return 1;
  list->AbortList();
  return 0;
}

extern "C" int nb_recent(const wchar_t *path, int n) {
  Session session;
  if (n) {
    std::wstring file(path, n);
    if (n < 3 || !(path[1] == L':' || (path[0] == L'\\' && path[1] == L'\\'))) return 0;
    if (session.id) {
      ComPtr<IShellItem> item;
      if (FAILED(SHCreateItemFromParsingName(file.c_str(), nullptr, IID_PPV_ARGS(&item)))) return 0;
      SHARDAPPIDINFO info{item.Get(), session.id};
      SHAddToRecentDocs(SHARD_APPIDINFO, &info);
    } else SHAddToRecentDocs(SHARD_PATHW, file.c_str());
    return 1;
  }
  // SHAddToRecentDocs(NULL) would erase other applications' history.
  ComPtr<IApplicationDestinations> dest;
  return SUCCEEDED(CoCreateInstance(CLSID_ApplicationDestinations, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&dest))) &&
         (!session.id || SUCCEEDED(dest->SetAppID(session.id))) && SUCCEEDED(dest->RemoveAllDestinations());
}
