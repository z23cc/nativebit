#define _WIN32_WINNT 0x0A00
#include "../../common/nb_panels.h"
#include <shobjidl.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.ApplicationModel.DataTransfer.h>
#include <winrt/Windows.Storage.h>
#pragma comment(lib, "windowsapp.lib")
using namespace winrt::Windows::ApplicationModel::DataTransfer;
using namespace winrt::Windows::Storage;

static winrt::Windows::Foundation::IAsyncAction provide(DataRequest request, std::wstring s) {
  auto wait = request.GetDeferral();
  try {
    auto data = request.Data();
    auto p = s.c_str();
    for (int i=0;i<4;++i) p+=wcslen(p)+1;
    wchar_t kind = *p;
    p+=2;
    data.Properties().Title(L"Share");
    if (kind==L't') data.SetText(p);
    else if (kind==L'u') data.SetWebLink(winrt::Windows::Foundation::Uri(p));
    else {
      auto items = winrt::single_threaded_vector<IStorageItem>();
      for (;p<s.c_str()+s.size();p+=wcslen(p)+1) {
        auto file = co_await StorageFile::GetFileFromPathAsync(p);
        items.Append(file.as<IStorageItem>());
      }
      data.SetStorageItems(items,true);
    }
  } catch (...) { request.FailWithDisplayText(L"Could not share this item."); }
  wait.Complete();
}

extern "C" void nb_share(const NbPanel *c, const wchar_t *s) {
  int64_t q=c->queue; int t=(int)c->ticket;
  nb_services_hold(q);
  HWND hwnd = panelWindow(c->app,(uint32_t)c->window);
  if (!hwnd) return nb_services_done(q,t,-4);
  try {
    auto interop = winrt::get_activation_factory<DataTransferManager,IDataTransferManagerInterop>();
    DataTransferManager manager{nullptr};
    winrt::check_hresult(interop->GetForWindow(hwnd,winrt::guid_of<DataTransferManager>(),winrt::put_abi(manager)));
    static DataTransferManager::DataRequested_revoker listener;
    listener = manager.DataRequested(winrt::auto_revoke,[value=std::wstring(s,c->length)](auto const&,DataRequestedEventArgs const& event) {
      (void)provide(event.Request(),value);
      listener.revoke();
    });
    winrt::check_hresult(interop->ShowShareUIForWindow(hwnd));
    nb_services_done(q,t,0);
  } catch (...) { nb_services_done(q,t,winrt::to_hresult().value); }
}
