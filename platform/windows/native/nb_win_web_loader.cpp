#include "nb_win_web.h"
#include <shlobj.h>
#include <filesystem>
#include <cstring>
#include <thread>

namespace {
namespace fs = std::filesystem;
using Open = HRESULT(WINAPI*)(LPCWSTR,LPCWSTR,ICoreWebView2EnvironmentOptions*,
                               ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler*);

struct Options final : ICoreWebView2EnvironmentOptions, ICoreWebView2EnvironmentOptions7 {
  LONG refs=1;
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs); }
  ULONG STDMETHODCALLTYPE Release() override {
    auto n=InterlockedDecrement(&refs);
    if (!n) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** p) override {
    if (iid==IID_IUnknown || iid==__uuidof(ICoreWebView2EnvironmentOptions))
      *p=static_cast<ICoreWebView2EnvironmentOptions*>(this);
    else if (iid==__uuidof(ICoreWebView2EnvironmentOptions7))
      *p=static_cast<ICoreWebView2EnvironmentOptions7*>(this);
    else { *p=nullptr; return E_NOINTERFACE; }
    AddRef();
    return S_OK;
  }
#define OPTION(type,input,key,val) \
  HRESULT STDMETHODCALLTYPE get_##key(type* v) override { *v=val; return S_OK; } \
  HRESULT STDMETHODCALLTYPE put_##key(input) override { return E_NOTIMPL; }
  OPTION(LPWSTR,LPCWSTR,AdditionalBrowserArguments,nullptr)
  OPTION(LPWSTR,LPCWSTR,Language,nullptr)
  HRESULT STDMETHODCALLTYPE get_TargetCompatibleBrowserVersion(LPWSTR* out) override {
    *out=static_cast<LPWSTR>(CoTaskMemAlloc(sizeof nb_wv2_target));
    if (!*out) return E_OUTOFMEMORY;
    std::memcpy(*out,nb_wv2_target,sizeof nb_wv2_target);
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE put_TargetCompatibleBrowserVersion(LPCWSTR) override { return E_NOTIMPL; }
  OPTION(BOOL,BOOL,AllowSingleSignOnUsingOSPrimaryAccount,FALSE)
  OPTION(COREWEBVIEW2_CHANNEL_SEARCH_KIND,COREWEBVIEW2_CHANNEL_SEARCH_KIND,ChannelSearchKind,
         COREWEBVIEW2_CHANNEL_SEARCH_KIND_MOST_STABLE)
  OPTION(COREWEBVIEW2_RELEASE_CHANNELS,COREWEBVIEW2_RELEASE_CHANNELS,ReleaseChannels,
         COREWEBVIEW2_RELEASE_CHANNELS_STABLE)
#undef OPTION
};
// An app that updates itself keeps the loader in its versioned folder, the last field of 30001.
fs::path loader(const fs::path& folder) {
  constexpr wchar_t name[]=L"WebView2Loader.dll";
  if (auto found=FindResourceW(nullptr,MAKEINTRESOURCEW(30001),MAKEINTRESOURCEW(10))) {
    std::wstring info(static_cast<const wchar_t*>(LockResource(LoadResource(nullptr,found))),
                      SizeofResource(nullptr,found)/sizeof(wchar_t));
    auto file=folder/info.substr(info.rfind(L'\0')+1)/name;
    std::error_code ec;
    if (info.find(L"\0assets-",0,8)!=info.npos && fs::exists(file,ec)) return file;
  }
  return folder/name;
}
void cleanup(fs::path path) {
  std::thread([path] {
    std::error_code ec;
    for (int i=0;i<6;++i) {
      fs::remove_all(path,ec);
      if (!ec) return;
      Sleep(250);
    }
  }).detach();
}
}
thread_local HRESULT nb_web_hr;
NbWebStatus nb_web_failure(HRESULT hr) {
  nb_web_hr=hr;
  return hr==HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND) ? RuntimeMissing : ApiUnavailable;
}

NbWebStatus nb_web_open(bool ephemeral, NbCreated ready) {
  nb_web_hr=S_OK;
  wchar_t exe[32768]{};
  DWORD n=GetModuleFileNameW(nullptr,exe,32768);
  if (!n || n>=32768) { nb_web_hr=HRESULT_FROM_WIN32(GetLastError()); return LoaderMissing; }
  auto dll=loader(fs::path(exe).parent_path());
  static HMODULE module=LoadLibraryExW(dll.c_str(),nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32|LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR);
  if (!module) { nb_web_hr=HRESULT_FROM_WIN32(GetLastError()); return LoaderMissing; }
  auto proc=GetProcAddress(module,"CreateCoreWebView2EnvironmentWithOptions");
  if (!proc) return nb_web_failure(HRESULT_FROM_WIN32(GetLastError()));
  Open open;
  std::memcpy(&open,&proc,sizeof open);
  LPWSTR folder=nullptr;
  nb_web_hr=SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&folder);
  if (FAILED(nb_web_hr)) return ProfileFailed;
  auto root=fs::path(nb_string(folder))/L"NativeBit"/L"Web";
  std::error_code ec;
  auto key=fs::canonical(exe,ec).wstring();
  if (ec) { nb_web_hr=HRESULT_FROM_WIN32(ec.value()); return ProfileFailed; }
  n=GetLongPathNameW(key.c_str(),exe,32768);
  if (!n || n>=32768) return nb_web_failure(HRESULT_FROM_WIN32(GetLastError()));
  key.assign(exe,n);
  if (!LCMapStringEx(LOCALE_NAME_INVARIANT,LCMAP_LOWERCASE,key.c_str(),-1,exe,32768,nullptr,nullptr,0))
    return nb_web_failure(HRESULT_FROM_WIN32(GetLastError()));
  uint64_t hash=14695981039346656037ULL;
  for (auto c:std::wstring(exe)) hash=(hash^c)*1099511628211ULL;
  wchar_t hex[18]{};
  swprintf_s(hex,18,L"-%016llx",static_cast<unsigned long long>(hash));
  auto path=root/(fs::path(exe).stem().wstring().substr(0,40)+hex);
  if (ephemeral) {
    GUID guid{};
    wchar_t name[40]{};
    if (FAILED(nb_web_hr=CoCreateGuid(&guid)) || !StringFromGUID2(guid,name,40)) return ProfileFailed;
    path=path.parent_path()/name;
  }
  // The environment can return its UDF before the first controller creates it.
  if (!fs::create_directories(path,ec) && (ec || ephemeral)) {
    nb_web_hr=ec ? HRESULT_FROM_WIN32(ec.value()) : HRESULT_FROM_WIN32(ERROR_ALREADY_EXISTS);
    return ProfileFailed;
  }
  ComPtr<ICoreWebView2EnvironmentOptions> options;
  options.Attach(new Options());
  auto handler=nb_handler<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
    [=](HRESULT hr,ICoreWebView2Environment* base) {
      ComPtr<NbEnvironment> env;
      LPWSTR actual=nullptr;
      NbWebStatus status=Available;
      std::error_code compare;
      if (FAILED(hr) || !base) status=nb_web_failure(hr);
      else if (FAILED(nb_web_hr=base->QueryInterface(IID_PPV_ARGS(&env)))) status=ApiUnavailable;
      else if (FAILED(nb_web_hr=env->get_UserDataFolder(&actual))) status=ApiUnavailable;
      else if (!fs::equivalent(path,nb_string(actual),compare)) {
        nb_web_hr=compare ? HRESULT_FROM_WIN32(compare.value()) : E_ACCESSDENIED;
        status=ProfileFailed;
      }
      auto subscription=std::make_shared<EventRegistrationToken>();
      bool watched=false;
      if (ephemeral) {
        auto onExit=nb_handler<ICoreWebView2BrowserProcessExitedEventHandler>([path,subscription,env](auto*,auto*) {
          env->remove_BrowserProcessExited(*subscription);
          cleanup(path);
          return S_OK;
        });
        watched=env && SUCCEEDED(nb_web_hr=env->add_BrowserProcessExited(onExit.Get(),subscription.get()));
        if (!watched && status==Available) status=ApiUnavailable;
      }
      const bool used=ready(status,status==Available ? env.Get() : nullptr);
      // No browser starts without a controller, so none would report its end.
      if (ephemeral && !used) {
        if (watched) env->remove_BrowserProcessExited(*subscription);
        cleanup(path);
      }
      return S_OK;
    });
  HRESULT hr=open(nullptr,path.c_str(),options.Get(),handler.Get());
  if (FAILED(hr) && ephemeral) cleanup(path);
  return FAILED(hr) ? nb_web_failure(hr) : Starting;
}
