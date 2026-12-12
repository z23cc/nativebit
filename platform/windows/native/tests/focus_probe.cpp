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

void report(HWND window, const char *event) {
  HWND workbench = workbench_window();
  printf("FOCUS_PROBE %s workbench_dpi=%u edit_dpi=%u\n", event,
         workbench ? GetDpiForWindow(workbench) : 0U, GetDpiForWindow(window));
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
    case WM_ACTIVATE:
      report(hwnd, LOWORD(wp) == WA_INACTIVE ? "edit-deactivated" : "edit-activated");
      break;
    case WM_DPICHANGED: {
      const RECT &r = *reinterpret_cast<const RECT *>(lp);
      SetWindowPos(hwnd, nullptr, r.left, r.top, r.right - r.left, r.bottom - r.top,
                   SWP_NOZORDER | SWP_NOACTIVATE);
      report(hwnd, "edit-dpi-changed");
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
  MSG msg;
  BOOL status;
  while ((status = GetMessageW(&msg, nullptr, 0, 0)) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
  return status == -1 ? 1 : 0;
}
