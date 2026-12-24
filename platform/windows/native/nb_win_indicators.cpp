#include "nb_win_internal.h"
#include <shobjidl.h>
#include <wrl.h>

static HICON badge(int count) {
  BITMAPINFO info{};
  info.bmiHeader = {sizeof(BITMAPINFOHEADER), 32, -32, 1, 32, BI_RGB};
  void *data;
  HDC dc = CreateCompatibleDC(nullptr);
  HBITMAP image = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
  HBITMAP mask = CreateBitmap(32, 32, 1, 1, nullptr);
  HICON icon = nullptr;
  if (dc && image && mask) {
    ZeroMemory(data, 32 * 32 * 4);
    auto font = CreateFontW(-18,0,0,0,FW_BOLD,0,0,0,DEFAULT_CHARSET,0,0,0,0,L"Segoe UI");
    auto old = SelectObject(dc, image), prev = SelectObject(dc, font);
    RECT r{0,0,32,32};
    SetBkMode(dc, TRANSPARENT);
    SetTextColor(dc, RGB(255,255,255));
    DrawTextW(dc, count > 99 ? L"99+" : std::to_wstring(count).c_str(), -1, &r,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE);
    GdiFlush();
    auto *pixels = static_cast<DWORD *>(data);
    for (int i = 0; i < 1024; ++i) {
      int x = i%32-16, y = i/32-16;
      pixels[i] = x*x+y*y > 256 ? 0 : pixels[i] ? 0xffffffff : 0xffbf2434;
    }
    SelectObject(dc, prev);
    SelectObject(dc, old);
    DeleteObject(font);
    ICONINFO ii{TRUE,0,0,mask,image};
    icon = CreateIconIndirect(&ii);
  }
  DeleteObject(image);
  DeleteObject(mask);
  DeleteDC(dc);
  return icon;
}

extern "C" int nb_indicate(int64_t handle, uint32_t window, int op, int n) {
  auto *app = reinterpret_cast<NbWinAppContext *>(handle);
  HWND hwnd = nullptr;
  if (!app) return E_HANDLE;
  {
    NbWinSrwReadGuard guard(&app->windows_lock);
    for (auto &entry : app->windows)
      if ((!window || entry.first == window) && entry.second->hwnd) { hwnd = entry.second->hwnd; break; }
  }
  if (!hwnd) return E_HANDLE;
  if (op == 2 || op == 3) {
    FLASHWINFO info{sizeof info,hwnd,DWORD(n ? FLASHW_TRAY | FLASHW_TIMERNOFG : FLASHW_STOP),3,0};
    FlashWindowEx(&info);
    if (op == 2) return 0;
  }
  Microsoft::WRL::ComPtr<ITaskbarList3> task;
  HRESULT hr = CoCreateInstance(CLSID_TaskbarList,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&task));
  if (SUCCEEDED(hr)) hr = task->HrInit();
  if (FAILED(hr)) return hr;
  if (op == 0 || op == 3) {
    auto icon = n ? badge(n) : nullptr;
    if (n && !icon) return E_FAIL;
    hr = task->SetOverlayIcon(hwnd,icon,L"");
    if (icon) DestroyIcon(icon);
  }
  if (op == 1 || op == 3)
    hr = op == 3 || n < 0 ? task->SetProgressState(hwnd,TBPF_NOPROGRESS) : task->SetProgressValue(hwnd,n,100);
  return SUCCEEDED(hr) ? 0 : hr;
}
