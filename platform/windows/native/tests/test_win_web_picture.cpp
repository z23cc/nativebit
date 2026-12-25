// Link the real adapter in this test object so only the test can inspect its DOM.
#define nb_web_attach attach_under_test
#include "../nb_win_web_view.cpp"
#undef nb_web_attach
#include <algorithm>
#include <atomic>
#include <cstdio>
#include <dwmapi.h>
#include <filesystem>
#include <shlobj.h>
#include <uiautomation.h>

static std::weak_ptr<NbWeb> observed;
extern "C" int64_t nb_web_attach(int64_t h,uint64_t id,uint64_t packed,int priv) {
  auto handle=attach_under_test(h,id,packed,priv);
  observed=*reinterpret_cast<std::shared_ptr<NbWeb>*>(handle);
  return handle;
}
static int observationStatus,readGeneration,commitGeneration,hiddenKind;
static std::wstring observedAddress;
static std::unordered_map<UINT64,std::wstring> requested;
// Ask every shown document for its own address at its commit, not after the page has settled.
static int judged,wrong,gaps;
static std::wstring waiting;
static void judge(NbWeb& page,UINT64 id) {
  if (!waiting.empty() && requested[id].find(L"/two?")!=std::wstring::npos) ++gaps;
  if (page.doc.id!=id || page.doc.url.empty()) return;
  LPWSTR raw=nullptr;
  page.web->get_Source(&raw);
  printf("JUDGE %llu waiting=%ls source=%ls\n",id,waiting.c_str(),nb_string(raw).c_str());
  const auto url=page.doc.url;
  const int generation=page.doc.generation;
  page.web->ExecuteScript(L"location.href",nb_handler<ICoreWebView2ExecuteScriptCompletedHandler>([url,generation](HRESULT,LPCWSTR data) {
    auto p=observed.lock();
    // A document that is closing answers "null", which is no address.
    if (!p || !data || !wcscmp(data,L"null") || p->doc.generation!=generation || p->doc.url!=url) return S_OK;
    ++judged;
    if (L"\""+url+L"\""!=data) { ++wrong; printf("FALSE ADDRESS %ls shows %ls\n",url.c_str(),data); }
    return S_OK;
  }).Get());
}
static void observe(NbWeb& page) {
  static bool wired=false;
  if (wired) return;
  wired=true;
  EventRegistrationToken t{};
  page.web->add_NavigationStarting(nb_handler<ICoreWebView2NavigationStartingEventHandler>([](auto*,auto* event) {
    UINT64 id=0;
    LPWSTR raw=nullptr;
    event->get_NavigationId(&id);
    event->get_Uri(&raw);
    requested[id]=nb_string(raw);
    printf("START %llu %.100ls\n",id,requested[id].c_str());
    return S_OK;
  }).Get(),&t);
  page.web->add_ContentLoading(nb_handler<ICoreWebView2ContentLoadingEventHandler>([](auto*,auto* event) {
    UINT64 id=0;
    BOOL bad=FALSE;
    event->get_NavigationId(&id);
    event->get_IsErrorPage(&bad);
    auto& path=requested[id];
    ++commitGeneration;
    if (path!=L"about:blank") {
      bool reset=false;
      for (auto dropped : {L"/reset",L"/setup",L"/either"}) reset=reset || path.find(dropped)!=std::wstring::npos;
      hiddenKind=bad && reset ? 3 : -1;
    }
    printf("COMMIT %llu gen=%d error=%d %.100ls\n",id,commitGeneration,int(bad),path.c_str());
    if (auto p=observed.lock()) judge(*p,id);
    return S_OK;
  }).Get(),&t);
  page.web->add_SourceChanged(nb_handler<ICoreWebView2SourceChangedEventHandler>([](auto*,auto* event) {
    BOOL fresh=TRUE;
    event->get_IsNewDocument(&fresh);
    auto p=observed.lock();
    if (fresh || !p || waiting.empty()) return S_OK;
    ++gaps;
    if (p->doc.url==waiting) { ++wrong; printf("FALSE ADDRESS after a change in the document %ls\n",waiting.c_str()); }
    return S_OK;
  }).Get(),&t);
  page.web->add_DownloadStarting(nb_handler<ICoreWebView2DownloadStartingEventHandler>([](auto*,auto* event) {
    ComPtr<ICoreWebView2DownloadOperation> op;
    LPWSTR raw=nullptr;
    event->get_DownloadOperation(&op);
    event->get_ResultFilePath(&raw);
    INT64 bytes=0;
    op->get_BytesReceived(&bytes);
    printf("DOWNLOAD op=%p bytes=%lld path=%ls\n",static_cast<void*>(op.Get()),bytes,nb_string(raw).c_str());
    fflush(stdout);
    return S_OK;
  }).Get(),&t);
  page.web->add_PermissionRequested(nb_handler<ICoreWebView2PermissionRequestedEventHandler>([](auto*,auto* event) {
    COREWEBVIEW2_PERMISSION_KIND kind{};
    event->get_PermissionKind(&kind);
    printf("PERMISSION %d\n",int(kind));
    return S_OK;
  }).Get(),&t);
  page.web->add_NavigationCompleted(nb_handler<ICoreWebView2NavigationCompletedEventHandler>([](auto*,auto* event) {
    UINT64 id=0;
    COREWEBVIEW2_WEB_ERROR_STATUS failure{};
    event->get_NavigationId(&id);
    event->get_WebErrorStatus(&failure);
    printf("END %llu status=%d\n",id,int(failure));
    return S_OK;
  }).Get(),&t);
}
extern "C" int page_eval(const wchar_t* code,int len,int compare) {
  auto p=observed.lock();
  if (!p || !p->web || p->closing) return -1;
  if (compare==4) { observe(*p); return 0; }
  if (compare==2) return observationStatus;
  // A new refusal supersedes the last error, even without another document.
  if (compare==5) { hiddenKind=2; return 0; }
  std::wstring text(code,size_t(len));
  if (!compare) return SUCCEEDED(p->web->ExecuteScript(text.c_str(),nullptr)) ? 1 : -1;
  if (compare==3) {
    if (readGeneration!=commitGeneration) return 4;
    if (observationStatus>1) return text.empty() ? observationStatus : -1;
    if (observationStatus==1 && observedAddress==L"\""+text+L"\"") return 1;
    printf("SCREEN generation=%d address=%ls expected=%ls\n",commitGeneration,observedAddress.c_str(),text.c_str());
    return -1;
  }
  readGeneration=commitGeneration;
  BOOL visible=FALSE,muted=FALSE;
  p->ctl->get_IsVisible(&visible);
  p->web->get_IsMuted(&muted);
  if (p->blocked) return observationStatus=(!visible && muted && !p->open) ? hiddenKind : -1;
  if (!visible || muted || p->open) return observationStatus=-1;
  observationStatus=0;
  auto callback=nb_handler<ICoreWebView2ExecuteScriptCompletedHandler>([](HRESULT hr,LPCWSTR data) {
    observedAddress=data ? data : L"";
    observationStatus=SUCCEEDED(hr) ? 1 : -1;
    return S_OK;
  });
  if (FAILED(p->web->ExecuteScript(L"location.href",callback.Get()))) observationStatus=-1;
  return observationStatus;
}
// What the steps of a question answer in this runtime. The product keeps an error to itself.
static void step(NbWeb& page,const wchar_t* name,std::wstring params,std::function<void(std::wstring)> next) {
  page.web->CallDevToolsProtocolMethod(name,params.c_str(),nb_handler<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
    [name,next](HRESULT hr,LPCWSTR data) {
      const std::wstring text=data ? data : L"";
      printf("STEP %ls hr=%08lx %.600ls\n",name,static_cast<unsigned long>(hr),text.c_str());
      fflush(stdout);
      if (SUCCEEDED(hr) && next) next(text);
      return S_OK;
    }).Get());
}
extern "C" void page_steps() {
  auto p=observed.lock();
  if (!p || !p->web) return;
  step(*p,L"Page.getFrameTree",L"{}",[](std::wstring tree) {
    const size_t at=tree.find(L"\"id\":\"",tree.find(L"\"frame\":{"));
    auto q=observed.lock();
    if (!q || at==std::wstring::npos) return;
    step(*q,L"Page.createIsolatedWorld",L"{\"frameId\":\""+tree.substr(at+6,tree.find(L'"',at+6)-at-6)+L"\"}",[](std::wstring world) {
      const size_t from=world.find(L':');
      auto r=observed.lock();
      if (!r || from==std::wstring::npos) return;
      step(*r,L"Runtime.evaluate",L"{\"expression\":\"let = ;\",\"contextId\":"+world.substr(from+1),nullptr);
    });
  });
}
// Hold the window thread, then run an app command in the same turn, before any queued event.
// Operation 0 only holds. The text names the address that waits from now on.
extern "C" int page_rush(const wchar_t* text,int len,int op,int ms) {
  auto p=observed.lock();
  if (!p) return -1;
  Sleep(DWORD(ms));
  waiting.assign(text,size_t(len));
  if (!op) return 0;
  static char buffer[196608];
  int meta[6]{};
  if (!p->run(op,0,0,op==1 ? waiting : std::wstring())) return -1;
  int event=p->next(meta,buffer);
  // The page reads the state again on its next turn.
  p->changed();
  if (event>=2 && event<=5) p->pending.asked=false;
  return event;
}
extern "C" int page_count(int kind) {
  auto p=observed.lock();
  BOOL on=FALSE;
  // What the real view says: 4 its scripts are off, 5 a swipe navigates.
  if (kind>3) {
    if (!p || !p->settings || FAILED(kind==4 ? p->settings->get_IsScriptEnabled(&on) :
                                     p->settings->get_IsSwipeNavigationEnabled(&on))) return -1;
    return kind==4 ? !on : on;
  }
  return kind==0 ? wrong : kind==1 ? gaps : kind==2 ? judged : p && p->owed();
}
// Private pages that close before WebView2 has answered. Counts the folders they leave behind.
extern "C" int page_private(int count) {
  auto p=observed.lock();
  if (!p) return -1;
  for (int i=0;i<count;++i) {
    auto page=std::make_shared<NbWeb>(p->win);
    page->start(2);
    page->close();
  }
  LPWSTR raw=nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&raw))) return -1;
  int left=0;
  std::error_code code;
  for (auto& entry : std::filesystem::directory_iterator(std::filesystem::path(nb_string(raw))/L"NativeBit"/L"Web",code))
    if (entry.path().filename().wstring()[0]==L'{') ++left;
  return code ? -1 : left;
}
// 0 lists a folder, 1 reads a file, 2 its mark of the web, 3 makes a file, 4 a folder,
// 5 lists what the system's download folder holds, 6 names the folder for the files of the test.
extern "C" int page_file(int op,const wchar_t* text,int len,wchar_t* out,int cap) {
  namespace fs=std::filesystem;
  std::wstring path(text,size_t(len)),answer;
  std::error_code code;
  LPWSTR raw=nullptr;
  if (op==5 && SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Downloads,0,nullptr,&raw))) path=nb_string(raw);
  if (op==0 || op==5) {
    std::vector<std::wstring> names;
    for (auto& entry : fs::directory_iterator(path,code)) names.push_back(entry.path().filename().wstring());
    std::sort(names.begin(),names.end());
    for (auto& name : names) answer+=(answer.empty() ? L"" : L"\n")+name;
  }
  if (op==1 || op==2) {
    HANDLE file=CreateFileW((path+(op==2 ? L":Zone.Identifier" : L"")).c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,
                            OPEN_EXISTING,0,nullptr);
    std::string data(400000,'\0');
    DWORD n=0;
    if (file==INVALID_HANDLE_VALUE) data="!none";
    else { ReadFile(file,data.data(),DWORD(data.size()),&n,nullptr); CloseHandle(file); data.resize(n); }
    answer.assign(data.begin(),data.end());
  }
  if (op==3) {
    HANDLE file=CreateFileW(path.c_str(),GENERIC_WRITE,0,nullptr,CREATE_ALWAYS,0,nullptr);
    DWORD n=0;
    WriteFile(file,"old",3,&n,nullptr);
    CloseHandle(file);
  }
  if (op==4) CreateDirectoryW(path.c_str(),nullptr);
  if (op==6) { answer.resize(1000); answer.resize(GetEnvironmentVariableW(L"NB_PAGE_FOLDER",answer.data(),1000)); }
  const int n=std::min(int(answer.size()),cap);
  std::copy_n(answer.data(),n,out);
  return n;
}
extern "C" int page_click() {
  auto p=observed.lock();
  if (!p) return -1;
  p->mouse(WM_LBUTTONDOWN,MK_LBUTTON,{65,65},1);
  p->mouse(WM_LBUTTONUP,0,{65,65},1);
  return 1;
}

extern "C" int page_pixel() {
  HWND w=FindWindowW(nullptr,L"NativeBit WebPage");
  if (!w) return -1;
  POINT pt{115,120};
  ClientToScreen(w,&pt);
  HDC dc=GetDC(nullptr);
  COLORREF color=GetPixel(dc,pt.x,pt.y);
  ReleaseDC(nullptr,dc);
  static COLORREF last=CLR_INVALID;
  if (last!=color) {
    printf("SCREEN %02x%02x%02x\n",unsigned(GetRValue(color)),unsigned(GetGValue(color)),unsigned(GetBValue(color)));
    if (auto p=observed.lock())
      printf("DOCUMENT id=%llu local=%llu generation=%d pending=%llu blocked=%d error=%d open=%d\n",
             p->doc.id,p->local,p->doc.generation,p->pending.id,int(p->blocked),p->error,p->open);
    last=color;
  }
  return int(RGB(GetBValue(color),GetGValue(color),GetRValue(color)));
}

// The requests held right now. Negative once a close gave up on a navigation.
extern "C" int page_holds() {
  auto p=observed.lock();
  return NbWeb::forced ? -1 : (p ? p->open : 0);
}

static std::atomic<int> axResult{0};
// Name every child window, so one failed run says which link of the chain is missing.
static void list_windows(NbWeb& page) {
  ComPtr<IUnknown> own;
  HRESULT hr=page.visual->get_AutomationProvider(&own);
  printf("UIA page provider=%08lx found=%d\n",hr,int(own!=nullptr));
  EnumChildWindows(page.win->hwnd,[](HWND child,LPARAM data)->BOOL {
    auto& env=*reinterpret_cast<NbEnvironment*>(data);
    wchar_t name[128]{};
    GetClassNameW(child,name,128);
    ComPtr<IUnknown> provider;
    HRESULT found=env.GetAutomationProviderForWindow(child,&provider);
    RECT r{};
    GetWindowRect(child,&r);
    printf("UIA child=%p class=%ls provider=%08lx found=%d visible=%d rect=(%ld,%ld,%ld,%ld)\n",static_cast<void*>(child),
           name,found,int(provider!=nullptr),int(IsWindowVisible(child)),r.left,r.top,r.right,r.bottom);
    return TRUE;
  },reinterpret_cast<LPARAM>(page.env.Get()));
}
// 1 finds the button of the guide, 2 and 3 look for the document that the worker answered with.
// 4 is 1 on a runtime whose windows we cannot join: the page is there once and nothing crashes.
static int axKind;
static bool axWalked;
// Walk down from our window like a screen reader, then ask for the button by its place.
static bool find_content(HWND parent) {
  const CLSID automation{0xff48dba4,0x60ef,0x4201,{0xaa,0x87,0x54,0x10,0x3e,0xef,0x59,0x4e}};
  ComPtr<IUIAutomation> client;
  ComPtr<IUIAutomationElement> root,group,button,hit;
  if (FAILED(CoCreateInstance(automation,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&client))) ||
      FAILED(client->ElementFromHandle(parent,&root)) || !root) return false;
  auto named=[&](IUIAutomationElement* base,const wchar_t* name,IUIAutomationElement** out) {
    VARIANT label{};
    label.vt=VT_BSTR;
    label.bstrVal=SysAllocString(name);
    ComPtr<IUIAutomationCondition> query;
    HRESULT hr=client->CreatePropertyCondition(UIA_NamePropertyId,label,&query);
    VariantClear(&label);
    if (SUCCEEDED(hr)) hr=base->FindFirst(TreeScope_Descendants,query.Get(),out);
    printf("UIA %ls result=%08lx found=%d\n",name,hr,int(*out!=nullptr));
    return SUCCEEDED(hr) && *out;
  };
  if (axKind==2 || axKind==3) return named(root.Get(),L"WORKER",&hit);
  if (!named(root.Get(),L"Guide",&group) || !named(group.Get(),L"Read more",&button)) return false;
  axWalked=true;
  CONTROLTYPEID type=0;
  RECT box{};
  if (FAILED(button->get_CurrentControlType(&type)) || FAILED(button->get_CurrentBoundingRectangle(&box))) return false;
  const POINT at{(box.left+box.right)/2,(box.top+box.bottom)/2};
  HRESULT hr;
  bool same;
  // Chromium answers from its last asynchronous hit test, so an answer can belong to the query
  // before. It does so without our window too. Ask again, and accept nothing but the button.
  for (const auto end=GetTickCount64()+2000;;Sleep(100)) {
    BSTR text=nullptr;
    hr=client->ElementFromPoint(at,&hit);
    if (hit) hit->get_CurrentName(&text);
    same=text && !wcscmp(text,L"Read more");
    SysFreeString(text);
    if (same || axKind==4 || GetTickCount64()>=end) break;
  }
  // The page must be in the tree once, and not where the menu or the round corner is on top.
  int copies=0;
  VARIANT label{};
  label.vt=VT_BSTR;
  label.bstrVal=SysAllocString(L"Read more");
  ComPtr<IUIAutomationCondition> query;
  ComPtr<IUIAutomationElementArray> all;
  if (SUCCEEDED(client->CreatePropertyCondition(UIA_NamePropertyId,label,&query)) &&
      SUCCEEDED(root->FindAll(TreeScope_Descendants,query.Get(),&all)) && all) all->get_Length(&copies);
  VariantClear(&label);
  auto page_at=[&](POINT pt) {
    ComPtr<IUIAutomationElement> found;
    BSTR kind=nullptr;
    ClientToScreen(parent,&pt);
    if (SUCCEEDED(client->ElementFromPoint(pt,&found)) && found) found->get_CurrentFrameworkId(&kind);
    bool page=kind && !wcscmp(kind,L"Chrome");
    SysFreeString(kind);
    return page;
  };
  bool open=page_at({20,40}) && page_at({340,190}), closed=!page_at({276,108}) && !page_at({2,2}) && !page_at({180,206}) &&
                                                            !page_at({100,214});
  printf("UIA button type=%d box=(%ld,%ld,%ld,%ld) at_point=%08lx same=%d copies=%d open=%d closed=%d\n",type,box.left,
         box.top,box.right,box.bottom,hr,int(same),copies,int(open),int(closed));
  return type==UIA_ButtonControlTypeId && copies==1 && (axKind==4 || (same && open && closed));
}
static DWORD WINAPI ax_client(void* w) {
  if (FAILED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))) { axResult=-1; return 0; }
  HWND top=static_cast<HWND>(w);
  auto find=[&](DWORD ms) {
    // Chromium builds the page's tree only after the first request for it. Wait for no more than that.
    const auto end=GetTickCount64()+ms;
    bool found;
    axWalked=false;
    while (!(found=find_content(top)) && !axWalked && GetTickCount64()<end) Sleep(250);
    return found;
  };
  bool ok=find(axKind==2 ? 2500 : 8000);
  // UIA has its own way to a point, and whether it wins depends on where the window is.
  if (axKind==1)
    for (POINT at : {POINT{0,0},POINT{40,40},POINT{130,70},POINT{400,300}}) {
      ok=ok && SetWindowPos(top,nullptr,at.x,at.y,0,0,SWP_NOSIZE|SWP_NOZORDER|SWP_NOACTIVATE);
      Sleep(400);
      ok=ok && find(5000);
    }
  CoUninitialize();
  axResult=ok ? 1 : -1;
  return 0;
}
extern "C" int page_ax(int start) {
  if (!start) return axResult.load();
  auto p=observed.lock();
  if (!p || !p->visual) return -1;
  axKind=start;
  axResult=0;
  list_windows(*p);
  HWND shell=p->ax_window(false);
  printf("UIA linked=%p\n",static_cast<void*>(shell));
  if (start==4) {
    // Break the pair on the side that only we read. UIA itself enters the page through the other one.
    auto page=shell ? static_cast<HWND>(GetPropW(shell,L"CrossProcessChildHWND")) : nullptr;
    if (!page || !RemovePropW(page,L"CrossProcessParentHWND")) return -1;
    RemovePropW(shell,L"UIA_WindowVisibilityOverridden");
    SendMessageW(p->win->hwnd,NB_AX_REFRESH,0,0);
    // Our refresh sets it again whenever it can join the windows.
    if (GetPropW(shell,L"UIA_WindowVisibilityOverridden")) return -1;
  }
  HANDLE thread=CreateThread(nullptr,0,ax_client,p->win->hwnd,0,nullptr);
  if (!thread) return -1;
  CloseHandle(thread);
  return 0;
}

// Read the composed screen, keep it as a picture and check the pixels that prove clip, order and scroll.
extern "C" int page_capture(int scrolled) {
  HWND w=FindWindowW(nullptr,L"NativeBit WebPage");
  POINT origin{};
  if (!w || !ClientToScreen(w,&origin)) return -1;
  constexpr LONG width=392,height=230;
  BITMAPINFO info{};
  auto& b=info.bmiHeader;
  b.biSize=sizeof(b); b.biWidth=width; b.biHeight=-height; b.biPlanes=1; b.biBitCount=32;
  HDC screen=GetDC(nullptr),dc=CreateCompatibleDC(screen);
  void* data=nullptr;
  HBITMAP image=CreateDIBSection(screen,&info,DIB_RGB_COLORS,&data,nullptr,0);
  if (!image) return -1;
  auto old=SelectObject(dc,image);
  DwmFlush();
  BitBlt(dc,0,0,width,height,screen,origin.x,origin.y,SRCCOPY|CAPTUREBLT);
  GdiFlush();
  auto pixel=[&](int x,int y){ return static_cast<unsigned*>(data)[width*y+x]&0xffffffu; };
  const unsigned bg=pixel(380,180),corner=pixel(2,2),low=pixel(357,203),inside=pixel(18,43),menu=pixel(330,80),
                 below=pixel(100,214);
  printf("PICTURE scrolled=%d bg=%06x corner=%06x low=%06x inside=%06x menu=%06x below=%06x\n",scrolled,bg,corner,
         low,inside,menu,below);
  BITMAPFILEHEADER bmp{};
  bmp.bfType=0x4d42;
  bmp.bfOffBits=sizeof(bmp)+sizeof(b);
  bmp.bfSize=bmp.bfOffBits+width*height*4;
  HANDLE file=CreateFileW(scrolled ? L"_build/windows/page-scroll.bmp" : L"_build/windows/page-top.bmp",
                          GENERIC_WRITE,0,nullptr,CREATE_ALWAYS,0,nullptr);
  DWORD written;
  bool ok=WriteFile(file,&bmp,sizeof(bmp),&written,nullptr) && WriteFile(file,&b,sizeof(b),&written,nullptr) &&
          WriteFile(file,data,width*height*4,&written,nullptr);
  CloseHandle(file);
  SelectObject(dc,old); DeleteObject(image); DeleteDC(dc); ReleaseDC(nullptr,screen);
  return ok && bg==0x1e304a && corner==bg && low==bg && below==bg && inside==(scrolled ? 0xf6eee1u : 0x21675cu) &&
         menu!=inside && menu!=0x10253a && menu!=bg;
}
