#include "nb_win_web.h"
#include <cstdio>
#include <filesystem>

int main(int argc, char** argv) {
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
  NbWebStatus status = Starting;
  std::wstring profile;
  bool real = argc > 1, priv = real && !strcmp(argv[1],"private");
  if (nb_web_failure(HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND)) != RuntimeMissing ||
      nb_web_failure(E_INVALIDARG) != ApiUnavailable) return 2;
  HWND window=CreateWindowW(L"STATIC",L"Profile",WS_OVERLAPPEDWINDOW,0,0,80,80,nullptr,nullptr,nullptr,nullptr);
  bool closed=false;
  ComPtr<ICoreWebView2Controller> ctl;
  auto result = nb_web_open(priv, [&](NbWebStatus ready, NbEnvironment* env) {
    status = ready;
    LPWSTR path = nullptr;
    if (!env) return false;
    if (SUCCEEDED(env->get_UserDataFolder(&path))) profile = nb_string(path);
    ComPtr<ICoreWebView2ControllerOptions> opts;
    auto made=nb_handler<ICoreWebView2CreateCoreWebView2CompositionControllerCompletedHandler>(
      [&](HRESULT hr, ICoreWebView2CompositionController* v) {
        nb_web_hr=v ? v->QueryInterface(IID_PPV_ARGS(&ctl)) : hr;
        return S_OK;
      });
    if (FAILED(nb_web_hr=env->CreateCoreWebView2ControllerOptions(&opts)) ||
        FAILED(nb_web_hr=opts->put_IsInPrivateModeEnabled(priv)) ||
        FAILED(nb_web_hr=env->CreateCoreWebView2CompositionControllerWithOptions(window,opts.Get(),made.Get())))
      status=ApiUnavailable;
    return status==Available;
  });
  if (real && result == Starting) {
    auto deadline = GetTickCount64() + 30000;
    while (GetTickCount64() < deadline) {
      MSG msg;
      while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
      }
      if (ctl) {
        closed=SUCCEEDED(ctl->Close());
        ctl.Reset();
      }
      if (status>Available || FAILED(nb_web_hr)) break;
      if (closed && (!priv || profile.empty() || !std::filesystem::exists(profile))) break;
      MsgWaitForMultipleObjects(0, nullptr, FALSE, 10, QS_ALLINPUT);
    }
  }
  printf("WV2 loader start=%d ready=%d hr=%08lx private=%d profile=%ls\n", result, status,
         nb_web_hr, priv, profile.c_str());
  DestroyWindow(window);
  CoUninitialize();
  if (real ? !closed || status != Available || profile.empty() || std::filesystem::exists(profile)==priv
           : result != LoaderMissing || status != Starting)
    return 1;
  puts("WIN_LOADER_TEST_PASS");
}
