#include "../../common/nb_panels.h"
#include <commctrl.h>
#include <objbase.h>
#include <memory>

namespace {
constexpr auto pending = L"NativeBit.PendingAlert";
struct Alert {
  HWND owner;
  int64_t queue; int ticket;
  std::wstring text;
  bool live() const { return GetPropW(owner,pending)==this && GetWindowLongPtrW(owner,GWLP_USERDATA); }
};

// Scope v6 to this STA. The packaged EXE need not have a manifest.
int show(Alert &job) {
  wchar_t path[MAX_PATH];
  auto shell = GetModuleHandleW(L"shell32.dll");
  if (!shell || !GetModuleFileNameW(shell,path,MAX_PATH)) return -2;
  ACTCTXW spec{sizeof(ACTCTXW), ACTCTX_FLAG_RESOURCE_NAME_VALID, path};
  spec.lpResourceName = MAKEINTRESOURCEW(124);
  HANDLE ctx = CreateActCtxW(&spec);
  if (ctx == INVALID_HANDLE_VALUE) return -2;
  ULONG_PTR cookie = 0;
  if (!ActivateActCtx(ctx,&cookie)) { ReleaseActCtx(ctx); return -2; }
  auto lib = LoadLibraryExW(L"comctl32.dll",nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32);
  auto proc = lib ? GetProcAddress(lib,"TaskDialogIndirect") : nullptr;
  decltype(&TaskDialogIndirect) dialog;
  memcpy(&dialog,&proc,sizeof dialog);
  TASKDIALOGCONFIG box{sizeof(TASKDIALOGCONFIG)};
  box.hwndParent = job.owner;
  box.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_CALLBACK_TIMER;
  box.lpCallbackData = reinterpret_cast<LONG_PTR>(&job);
  box.pfCallback = [](HWND hwnd, UINT msg, WPARAM, LPARAM, LONG_PTR data) -> HRESULT {
    if (msg==TDN_TIMER && !reinterpret_cast<Alert *>(data)->live())
      PostMessageW(hwnd,WM_CLOSE,0,0);
    return S_OK;
  };
  auto s = job.text.c_str();
  PCWSTR icons[] = {TD_INFORMATION_ICON, TD_WARNING_ICON, TD_ERROR_ICON};
  box.pszMainIcon = icons[s[0]-L'0'];
  box.nDefaultButton = 10+s[2]-L'0';
  box.pszMainInstruction = s+6;
  box.pszContent = box.pszMainInstruction+wcslen(box.pszMainInstruction)+1;
  TASKDIALOG_BUTTON buttons[3]{}; box.pButtons = buttons;
  for (auto p = box.pszContent+wcslen(box.pszContent)+1; p<s+job.text.size() && box.cButtons<3; p+=wcslen(p)+1) {
    buttons[box.cButtons] = {10+int(box.cButtons),p};
    ++box.cButtons;
  }
  int result = 0;
  HRESULT hr = dialog && job.live() ? dialog(&box,&result,nullptr,nullptr) : E_NOTIMPL;
  if (lib) FreeLibrary(lib);
  DeactivateActCtx(0,cookie);
  ReleaseActCtx(ctx);
  if (FAILED(hr)) return hr==E_NOTIMPL ? -2 : int(hr);
  return result==IDCANCEL ? int(s[4]-L'0') : result-10;
}

DWORD WINAPI run(void *raw) {
  std::unique_ptr<Alert> job(static_cast<Alert *>(raw));
  HRESULT hr = CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
  int code = FAILED(hr) ? int(hr) : show(*job);
  if (SUCCEEDED(hr)) CoUninitialize();
  if (!job->live() || RemovePropW(job->owner,pending)!=job.get()) code = -1;
  nb_services_done(job->queue,job->ticket,code);
  return 0;
}
}

extern "C" void nb_alert(const NbPanel *c, const wchar_t *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  HWND owner = panelWindow(c->app,(uint32_t)c->window);
  if (!owner) return nb_services_done(q,t,-4);
  if (GetPropW(owner,pending)) return nb_services_done(q,t,-3);
  auto job = new Alert{owner,q,t,std::wstring(s,c->length)};
  if (SetPropW(owner,pending,job)) {
    HANDLE thread = CreateThread(nullptr,0,run,job,0,nullptr);
    if (thread) { CloseHandle(thread); return; }
    RemovePropW(owner,pending);
  }
  delete job;
  nb_services_done(q,t,int(E_FAIL));
}
