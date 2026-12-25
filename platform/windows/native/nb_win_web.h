#pragma once
#include "nb_win_views.h"
#include "nb_wv2_api.h"
#include <functional>
#include <string>
using Microsoft::WRL::ComPtr;

template<class I, class F, class M = decltype(&I::Invoke)> struct NbWebHandler;
template<class I, class F, class... A>
struct NbWebHandler<I,F,HRESULT(STDMETHODCALLTYPE I::*)(A...)> final : I {
  LONG refs = 1;
  F fn;
  explicit NbWebHandler(F f) : fn(std::move(f)) {}
  ULONG STDMETHODCALLTYPE AddRef() override { return InterlockedIncrement(&refs); }
  ULONG STDMETHODCALLTYPE Release() override {
    auto n = InterlockedDecrement(&refs);
    if (!n) delete this;
    return n;
  }
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override {
    *out = nullptr;
    if (iid != IID_IUnknown && iid != __uuidof(I)) return E_NOINTERFACE;
    *out = static_cast<I*>(this);
    AddRef();
    return S_OK;
  }
  HRESULT STDMETHODCALLTYPE Invoke(A... args) override { return fn(args...); }
};
template<class I, class F> ComPtr<I> nb_handler(F f) {
  ComPtr<I> result;
  result.Attach(new NbWebHandler<I,F>(std::move(f)));
  return result;
}
inline std::wstring nb_string(LPWSTR s) {
  std::wstring value = s ? s : L"";
  CoTaskMemFree(s);
  return value;
}
inline int nb_utf8(const std::wstring& s,char* out) {
  return WideCharToMultiByte(CP_UTF8,0,s.c_str(),int(s.size()),out,65536,nullptr,nullptr);
}
enum NbWebStatus { Starting, Available, LoaderMissing, RuntimeMissing, ApiUnavailable, ProfileFailed, PageFailed };
using NbEnvironment = ICoreWebView2Environment10;
using NbCreated = std::function<bool(NbWebStatus,NbEnvironment*)>; // True once a controller is on its way.
extern thread_local HRESULT nb_web_hr;
NbWebStatus nb_web_failure(HRESULT);
NbWebStatus nb_web_open(bool ephemeral, NbCreated ready);

#include "nb_win_web_state.h"
#define WV_TRY(expr) do { HRESULT code_=(expr); if (FAILED(code_)) return code_; } while (0)
struct NbWebFile;
struct NbWeb final : NbViewContent, NbWebState, std::enable_shared_from_this<NbWeb> {
  NbWinWindowContext* win;
  ComPtr<NbEnvironment> env;
  ComPtr<ICoreWebView2CompositionController2> visual;
  ComPtr<ICoreWebView2Controller> ctl;
  ComPtr<ICoreWebView2_27> web;
  ComPtr<ICoreWebView2Settings6> settings;
  int options=0; // The bits of WebPage::switches.
  NbWebStatus status=Starting;
  bool closing=false, asleep=true, dirty=false, ended=false;
  int tab=0, readiness=-1, open=0;
  static inline int forced=0;
  explicit NbWeb(NbWinWindowContext* w) : win(w) {}
  void wake() { if (!closing) nb_win_window_notify_surface_changed(win->app); }
  void changed() { dirty=true; wake(); }
  void start(int);
  HRESULT install();
  HRESULT policy();
  HRESULT bind(IUnknown* v) override { return visual ? visual->put_RootVisualTarget(v) : S_OK; }
  HRESULT bounds(RECT r) override { return ctl ? ctl->put_Bounds(r) : S_OK; }
  void focus(int) override;
  void mouse(UINT,WPARAM,POINT,float) override;
  void sleep(bool) override;
  HWND ax=nullptr;
  HWND ax_window(bool) override;
  void ax_changed() { PostMessageW(win->hwnd,NB_AX_REFRESH,0,0); }
  void update();
  void close() override;
  void timer() override;
  void finish();
  W fragment; // Moves within the document. The command of the app goes on.
  int orders=0;
  std::vector<W> reported; // Addresses that ended as a download, but WebView2 has not said so yet.
  std::vector<std::shared_ptr<NbWebFile>> downloads; // Only for an app that takes them.
  int numbers=0;
  int parting=0; // Cancelled downloads that WebView2 has not let go of.
  uint64_t until=0;
  W late; // Ended without a status, which can still come.
  void report(const W& at) {
    if (reported.size()>7) reported.erase(reported.begin());
    reported.push_back(at);
  }
  void download(ICoreWebView2DownloadStartingEventArgs*);
  void drop(NbWebFile&);
  bool command_file(int,int,bool,const W&);
  int next_file(int*,char*);
  std::vector<std::pair<int,std::string>> answers; // The number of a question and what came of it.
  size_t passed=0; // Bytes of the first answer that are on their way.
  std::vector<std::pair<uint64_t,int>> clocks; // When a question has waited long enough.
  void ask(int,int,const W&);
  void reply(int,const W&);
  bool skips=false; // The history has entries of the view itself.
  BOOL back=FALSE, forward=FALSE;
  struct Held {
    ComPtr<ICoreWebView2WebResourceRequestedEventArgs> request;
    ComPtr<ICoreWebView2Deferral> token;
  };
  std::vector<Held> holds;
  void settle(bool);
  void act(int);
  bool arm();
  void publish();
  HRESULT history(int);
  bool run(int,int,int,const W&);
  int next(int*,char*);
};
