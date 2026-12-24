#define NOMINMAX
#define _WIN32_WINNT 0x0A00
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wrl.h>
#include <string>
#include <thread>
#include "../../common/nb_services.h"

using namespace Microsoft::WRL;

static HRESULT last_failure() {
  DWORD error = GetLastError();
  return error ? HRESULT_FROM_WIN32(error) : E_FAIL;
}

static int perform(int action, const wchar_t *path) {
  if (!WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, path, -1, nullptr, 0, nullptr, nullptr) ||
      (action == 0 && wcschr(path, L'"'))) return INT32_MIN;
  if (action != 0) {
    if (!(PathIsUNCW(path) || (PathGetDriveNumberW(path) >= 0 && (path[2] == L'\\' || path[2] == L'/')))) return INT32_MIN;
    if (GetFileAttributesW(path) == INVALID_FILE_ATTRIBUTES) return last_failure();
    if (action == 3) {
      PIDLIST_ABSOLUTE id = nullptr;
      HRESULT hr = SHParseDisplayName(path, nullptr, &id, 0, nullptr);
      if (FAILED(hr)) return hr;
      hr = SHOpenFolderAndSelectItems(id, 0, nullptr, 0);
      CoTaskMemFree(id);
      return SUCCEEDED(hr) ? 0 : hr;
    }
    if (action == 4) {
      // DeleteItem may permanently delete an oversized item even with recycle flags.
      ComPtr<IShellItem> bin, item, folder, recycled;
      ComPtr<ITransferSource> source;
      HRESULT hr = SHGetKnownFolderItem(FOLDERID_RecycleBinFolder, KF_FLAG_DEFAULT, nullptr, IID_PPV_ARGS(&bin));
      if (SUCCEEDED(hr)) hr = SHCreateItemFromParsingName(path, nullptr, IID_PPV_ARGS(&item));
      if (SUCCEEDED(hr)) hr = item->GetParent(&folder);
      if (SUCCEEDED(hr)) hr = folder->BindToHandler(nullptr, BHID_Transfer, IID_PPV_ARGS(&source));
      if (SUCCEEDED(hr)) hr = source->RecycleItem(item.Get(), bin.Get(), TSF_NORMAL, &recycled);
      if (FAILED(hr)) return hr;
      return recycled ? 0 : E_UNEXPECTED;
    }
  }
  SHELLEXECUTEINFOW info{};
  info.cbSize = sizeof(info);
  info.fMask = SEE_MASK_NOASYNC | SEE_MASK_FLAG_NO_UI;
  info.lpVerb = L"open";
  info.lpFile = path;
  info.nShow = SW_SHOWNORMAL;
  return ShellExecuteExW(&info) ? 0 : last_failure();
}

extern "C" void nb_links_send(int64_t queue, int32_t ticket, int action, const wchar_t *text, int length) {
  nb_services_hold(queue);
  try {
    std::thread([queue, ticket, action, value = std::wstring(text, length)] {
      HRESULT code = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
      if (SUCCEEDED(code)) {
        code = perform(action, value.c_str());
        CoUninitialize();
      }
      nb_services_done(queue, ticket, code);
    }).detach();
  } catch (...) {
    nb_services_done(queue, ticket, E_FAIL);
  }
}
