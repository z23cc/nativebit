// Manual P4.1 fixture. Use a system edit control as the second IME client.
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

namespace {
DWORD workbench_pid;
HWND edit;

HWND workbench_window() {
  HWND hwnd = nullptr;
  while ((hwnd = FindWindowExW(nullptr, hwnd, L"NativeBitWin32Window", nullptr)) != nullptr) {
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == workbench_pid) return hwnd;
  }
  return nullptr;
}

void report(HWND window) {
  HWND workbench = workbench_window();
  GUITHREADINFO gui = {};
  gui.cbSize = sizeof(gui);
  const HWND focused = GetGUIThreadInfo(0, &gui) ? gui.hwndFocus : nullptr;
  const UINT dpi = workbench ? GetDpiForWindow(workbench) : 0U;
  const UINT edit_dpi = GetDpiForWindow(window);
  const HMONITOR monitor = workbench ? MonitorFromWindow(workbench, MONITOR_DEFAULTTONULL) : nullptr;
  const HWND owner = focused == workbench || focused == edit ? focused : nullptr;
  static HWND last_owner;
  static HMONITOR last_monitor;
  static UINT last_dpi, last_edit_dpi;
  if (last_owner == owner && last_monitor == monitor && last_dpi == dpi && last_edit_dpi == edit_dpi)
    return;
  last_owner = owner;
  last_monitor = monitor;
  last_dpi = dpi;
  last_edit_dpi = edit_dpi;
  MONITORINFOEXA info = {};
  info.cbSize = sizeof(info);
  const char *display = monitor && GetMonitorInfoA(monitor, &info) ? info.szDevice : "-";
  printf("FOCUS_PROBE focus=%s workbench_dpi=%u edit_dpi=%u monitor=%s\n",
         !owner ? "other" : owner == edit ? "edit" : "workbench", dpi, edit_dpi, display);
  fflush(stdout);
}

LRESULT CALLBACK window_proc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_CREATE:
      edit = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", L"",
                             WS_CHILD | WS_VISIBLE | WS_VSCROLL | ES_MULTILINE | ES_AUTOVSCROLL,
                             0, 0, 0, 0, hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
      return edit ? 0 : -1;
    case WM_SIZE:
      MoveWindow(edit, 0, 0, LOWORD(lp), HIWORD(lp), TRUE);
      return 0;
    case WM_SETFOCUS:
      SetFocus(edit);
      return 0;
    case WM_TIMER:
      report(hwnd);
      return 0;
    case WM_DPICHANGED: {
      const RECT &r = *reinterpret_cast<const RECT *>(lp);
      SetWindowPos(hwnd, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    case WM_DESTROY:
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}
}  // namespace

int main(int argc, char **argv) {
  if (argc != 2) return 1;
  workbench_pid = strtoul(argv[1], nullptr, 10);
  if (!workbench_pid) return 1;
  if (!SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)) return 1;
  WNDCLASSW wc = {};
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpfnWndProc = window_proc;
  wc.lpszClassName = L"NativeBitFocusProbe";
  if (!RegisterClassW(&wc)) return 1;
  HWND window = CreateWindowExW(0, wc.lpszClassName, L"NativeBit focus probe - K2",
                                WS_OVERLAPPEDWINDOW | WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT,
                                480, 320, nullptr, nullptr, wc.hInstance, nullptr);
  if (!window) return 1;
  // The other process can move between displays without activating this window.
  if (!SetTimer(window, 1, 100, nullptr)) return 1;
  MSG msg;
  BOOL status;
  while ((status = GetMessageW(&msg, nullptr, 0, 0)) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  return status == -1 ? 1 : 0;
}
