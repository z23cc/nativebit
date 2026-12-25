#include "nb_win_web.h"
#include <algorithm>
#include <cassert>
#include <utility>

namespace {
using W = std::wstring;
// NavigateToString exposes an engine-generated data URL to NavigationStarting.
// Authorize exactly the sanitized bytes rather than granting the data scheme.
W inline_uri(const W& text) {
  int n=WideCharToMultiByte(CP_UTF8,0,text.data(),int(text.size()),nullptr,0,nullptr,nullptr);
  if (n<=0 || n>1572800) return {};
  std::string bytes(n,'\0');
  WideCharToMultiByte(CP_UTF8,0,text.data(),int(text.size()),bytes.data(),n,nullptr,nullptr);
  constexpr wchar_t alphabet[]=L"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  W result=L"data:text/html;charset=utf-8;base64,";
  const size_t prefix=result.size();
  unsigned bits=0, count=0;
  for (char c:bytes) {
    bits=(bits<<8)|static_cast<unsigned char>(c);
    count+=8;
    while (count>=6) {
      count-=6;
      result+=alphabet[(bits>>count)&63];
    }
  }
  if (count) result+=alphabet[(bits<<(6-count))&63];
  while ((result.size()-prefix)%4) result+=L'=';
  return result;
}
W source(ICoreWebView2* web) {
  LPWSTR s=nullptr;
  web->get_Source(&s);
  return nb_string(s);
}
void deny(NbWeb& p,ICoreWebView2WebResourceRequestedEventArgs* a) {
  ComPtr<ICoreWebView2WebResourceResponse> r;
  if (FAILED(p.env->CreateWebResourceResponse(nullptr,204,L"No Content",L"Cache-Control: no-store",&r))
      || FAILED(a->put_Response(r.Get()))) p.web->Stop();
}
thread_local std::unordered_map<UINT_PTR,std::shared_ptr<NbWeb>> draining;
void CALLBACK drain(HWND,UINT,UINT_PTR key,DWORD) {
  auto i=draining.find(key);
  if (i==draining.end()) return;
  auto page=i->second;
  if ((page->pending.id || page->parting) && GetTickCount64()<page->until) return;
  KillTimer(nullptr,key);
  draining.erase(i);
  page->finish();
}
}

void NbWeb::settle(bool yes) {
  for (auto& h : std::exchange(holds,{})) {
    if (!yes) deny(*this,h.request.Get());
    h.token->Complete();
    --open;
  }
}
void NbWeb::finish() {
  assert(open==0);
  if (pending.id) ++forced;
  if (ctl) ctl->Close();
  web.Reset(); visual.Reset(); ctl.Reset(); settings.Reset(); env.Reset();
}
void NbWeb::close() {
  if (closing) return;
  closing=blocked=true;
  KillTimer(win->hwnd,reinterpret_cast<UINT_PTR>(this));
  if (ctl) ctl->put_IsVisible(FALSE);
  if (visual) visual->put_RootVisualTarget(nullptr);
  if (web) {
    web->put_IsMuted(TRUE);
    settle(false);
    web->Stop();
  }
  for (auto& file : std::exchange(downloads,{})) drop(*file);
  // Complete only queues the answer. Closing now can still release a real GET.
  if (pending.id || parting) {
    until=GetTickCount64()+2000;
    if (auto key=SetTimer(nullptr,0,20,drain)) { draining[key]=shared_from_this(); return; }
  }
  finish();
}
// Do in WebView2 what the state has decided.
void NbWeb::act(int todo) {
  if (todo&(Refuse|Release)) settle((todo&Release)!=0);
  if (web) {
    if (hidden && !blocked) { blocked=true; update(); }
    if (todo&(Halt|Blank)) web->Stop();
    if (todo&Blank) { skips=true; web->Navigate(L"about:blank"); }
    if (todo&Show) publish();
  }
  arm();
  changed();
}
bool NbWeb::arm() {
  const auto key=reinterpret_cast<UINT_PTR>(this);
  const uint64_t now=GetTickCount64();
  uint64_t at=due();
  for (auto& c : clocks) if (!at || c.first<at) at=c.first;
  if (!at) { KillTimer(win->hwnd,key); return true; }
  return SetTimer(win->hwnd,key,at>now ? UINT(at-now) : 1,nullptr)!=0;
}
void NbWeb::timer() {
  if (closing || (!due() && clocks.empty())) return;
  const uint64_t now=GetTickCount64();
  const size_t before=clocks.size();
  for (size_t i=before; i--;) if (now>=clocks[i].first) {
    reply(clocks[i].second,L"t");
    clocks.erase(clocks.begin()+ptrdiff_t(i));
  }
  if (before && clocks.empty()) update();
  if (due() && now>=due()) act(expire());
  else arm();
}
void NbWeb::reply(int id,const W& s) {
  const int size=int(s.size()), n=WideCharToMultiByte(CP_UTF8,0,s.data(),size,nullptr,0,nullptr,nullptr);
  std::string bytes(size_t(n),'\0');
  WideCharToMultiByte(CP_UTF8,0,s.data(),size,bytes.data(),n,nullptr,nullptr);
  answers.emplace_back(id,std::move(bytes));
  wake();
}
// One step of a question: the name of a DevTools method, a line break, its parameters. The adapter
// reads the answer and takes the next step. An empty one means that the document is gone.
void NbWeb::ask(int id,int n,const W& text) {
  const size_t cut=text.find(L'\n');
  if (asleep) web->Resume();
  if (doc.generation!=n || blocked || doc.url.empty() ||
      FAILED(web->CallDevToolsProtocolMethod(text.substr(0,cut).c_str(),text.c_str()+cut+1,
        nb_handler<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
        [weak=weak_from_this(),id](HRESULT hr,LPCWSTR out)->HRESULT {
          auto p=weak.lock();
          if (p && !p->closing) p->reply(id,SUCCEEDED(hr) && out ? out : L"");
          return S_OK;
        }).Get()))) reply(id,{});
}
// Back and Forward leave out the inline and empty documents, as WebKit does. Step 0 only looks.
HRESULT NbWeb::history(int step) {
  if (!skips) {
    // Without a target there would be no event that ends the command.
    BOOL can=FALSE;
    if (step<0) web->get_CanGoBack(&can);
    else web->get_CanGoForward(&can);
    if (can) return step<0 ? web->GoBack() : web->GoForward();
    command={};
    act(rest());
    return S_OK;
  }
  return web->CallDevToolsProtocolMethod(L"Page.getNavigationHistory",L"{}",
    nb_handler<ICoreWebView2CallDevToolsProtocolMethodCompletedHandler>(
    [weak=weak_from_this(),step,turn=orders](HRESULT hr,LPCWSTR text)->HRESULT {
      auto p=weak.lock();
      if (!p || p->closing) return S_OK;
      const W list=SUCCEEDED(hr) && text ? text : L"";
      if (!step) {
        p->back=entry(list,-1)!=0; p->forward=entry(list,1)!=0;
        p->changed();
      } else if (turn==p->orders) {
        const int id=entry(list,step);
        const W to=L"{\"entryId\":"+std::to_wstring(id)+L"}";
        if (!id || FAILED(p->web->CallDevToolsProtocolMethod(L"Page.navigateToHistoryEntry",to.c_str(),nullptr))) {
          p->command={};
          p->act(p->rest());
        }
      }
      return S_OK;
    }).Get());
}
void NbWeb::publish() {
  blocked=false;
  LPWSTR str=nullptr;
  if (SUCCEEDED(web->get_DocumentTitle(&str))) doc.title=nb_string(str);
  changed();
  update();
  ax_changed();
}
HRESULT NbWeb::policy() {
  ComPtr<ICoreWebView2Settings> base;
  WV_TRY(web->get_Settings(&base));
  WV_TRY(base.As(&settings));
  // A swipe is on by default. It is a navigation of the page and is asked as one.
  WV_TRY(settings->put_IsSwipeNavigationEnabled((options&8)!=0));
  WV_TRY(settings->put_IsScriptEnabled(!(options&4)));
  WV_TRY(settings->put_IsWebMessageEnabled(FALSE));
  WV_TRY(settings->put_AreHostObjectsAllowed(FALSE));
  WV_TRY(settings->put_AreDefaultContextMenusEnabled(FALSE));
  WV_TRY(settings->put_AreDevToolsEnabled(FALSE));
  WV_TRY(settings->put_AreDefaultScriptDialogsEnabled(FALSE));
  WV_TRY(settings->put_IsBuiltInErrorPageEnabled(FALSE));
  // Until the app names a place the bytes wait here and not in the folder of the user.
  ComPtr<ICoreWebView2Profile> profile;
  LPWSTR raw=nullptr;
  WV_TRY(web->get_Profile(&profile));
  WV_TRY(env->get_UserDataFolder(&raw));
  WV_TRY(profile->put_DefaultDownloadFolderPath((nb_string(raw)+L"\\Downloads").c_str()));
  WV_TRY(web->AddWebResourceRequestedFilterWithRequestSourceKinds(L"*",
    COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT,COREWEBVIEW2_WEB_RESOURCE_REQUEST_SOURCE_KINDS_DOCUMENT));
  EventRegistrationToken t{};
  auto weak=weak_from_this();
#define ON(name,...) WV_TRY(web->add_##name(nb_handler<ICoreWebView2##name##EventHandler>( \
    [weak](auto*,auto* a)->HRESULT { auto p=weak.lock(); if (!p) return S_OK; __VA_ARGS__; return S_OK; }).Get(),&t))
  ON(NavigationStarting,
    UINT64 id=0;
    BOOL redirected=FALSE;
    LPWSTR raw=nullptr;
    if (p->closing || FAILED(a->get_NavigationId(&id)) || FAILED(a->get_Uri(&raw))) return a->put_Cancel(TRUE);
    W u=nb_string(raw);
    a->get_IsRedirected(&redirected);
    ComPtr<ICoreWebView2NavigationStartingEventArgs3> ex;
    COREWEBVIEW2_NAVIGATION_KIND k=COREWEBVIEW2_NAVIGATION_KIND_NEW_DOCUMENT;
    if (SUCCEEDED(a->QueryInterface(IID_PPV_ARGS(&ex)))) ex->get_NavigationKind(&k);
    p->late.clear();
    int todo=p->NbWebState::start(id,u,k==COREWEBVIEW2_NAVIGATION_KIND_BACK_OR_FORWARD ? History :
      k==COREWEBVIEW2_NAVIGATION_KIND_RELOAD ? Again : Fresh,redirected!=FALSE,GetTickCount64());
    if (!(todo&Cancel) && p->pending.id==id &&
        (FAILED(p->settings->put_IsScriptEnabled(p->local!=id && !(p->options&4))) || !p->arm())) todo|=p->end(5)|Cancel;
    p->act(todo);
    if (todo&Cancel) return a->put_Cancel(TRUE);
  );
  ON(WebResourceRequested,
    ComPtr<ICoreWebView2WebResourceRequest> req;
    LPWSTR raw=nullptr;
    LPWSTR verb=nullptr;
    if (p->closing || FAILED(a->get_Request(&req)) || FAILED(req->get_Uri(&raw))) {
      deny(*p,a); return S_OK;
    }
    W u=nb_string(raw);
    req->get_Method(&verb);
    int todo=p->request(u,nb_string(verb)==L"GET",GetTickCount64());
    // A redirect brings along what was set before, so every other request loses it.
    ComPtr<ICoreWebView2HttpRequestHeaders> head;
    if (!p->command.headers.empty() && FAILED(req->get_Headers(&head))) { deny(*p,a); return S_OK; }
    for (const auto& [name,value] : p->command.headers) {
      if (todo&Stamp) head->SetHeader(name.c_str(),value.c_str());
      else head->RemoveHeader(name.c_str());
    }
    if (todo&Hold) {
      Held h;
      h.request=a;
      if (p->holds.size()>=32 || FAILED(a->GetDeferral(&h.token))) { deny(*p,a); return S_OK; }
      p->holds.push_back(h); ++p->open;
      p->arm();
      p->wake();
    } else if (todo&Refuse) deny(*p,a);
  );
  ON(ContentLoading,
    if (p->closing) return S_OK;
    UINT64 id=0;
    BOOL bad=FALSE;
    a->get_NavigationId(&id); a->get_IsErrorPage(&bad);
    p->act(p->commit(id,source(p->web.Get()),bad!=FALSE));
  );
  ON(NavigationCompleted,
    UINT64 id=0; a->get_NavigationId(&id);
    // A new renderer can replace its window after the commit.
    if (!p->closing) p->ax_changed();
    const bool match=id && id==p->pending.id;
    if (p->closing) { if (match) p->pending={}; return S_OK; }
    if (id!=p->doc.id) {
      const int http=match ? p->pending.http : 0;
      COREWEBVIEW2_WEB_ERROR_STATUS e{};
      a->get_WebErrorStatus(&e);
      // DownloadStarting comes later, up to 125 ms in a trace, and can meet the next page.
      bool file=e==COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_ABORTED && http/100==2 && http!=204 && http!=205;
      if (match && !http && e==COREWEBVIEW2_WEB_ERROR_STATUS_CONNECTION_ABORTED) p->late=address(p->pending.url);
      if (file) p->report(address(p->pending.url));
      p->act(p->complete(id,e==COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED ? 6 :
        http==204 || http==205 ? 7 : file ? 3 : 5));
    }
  );
  // NavigationCompleted has no status for a 204 or a download. A script of the page can ask
  // for the same address, but it cannot set this header.
  ON(WebResourceResponseReceived,
    ComPtr<ICoreWebView2WebResourceRequest> req;
    ComPtr<ICoreWebView2WebResourceResponseView> res;
    ComPtr<ICoreWebView2HttpRequestHeaders> head;
    LPWSTR raw=nullptr;
    LPWSTR dest=nullptr;
    const W want=p->pending.id ? address(p->pending.url) : p->late;
    int code=0;
    if (want.empty() || FAILED(a->get_Request(&req)) || FAILED(req->get_Uri(&raw))) return S_OK;
    if (address(nb_string(raw))!=want || FAILED(req->get_Headers(&head)) ||
        FAILED(head->GetHeader(L"Sec-Fetch-Dest",&dest)) || nb_string(dest)!=L"document" ||
        FAILED(a->get_Response(&res)) || FAILED(res->get_StatusCode(&code))) return S_OK;
    if (p->pending.id) { p->pending.http=code; return S_OK; }
    p->late.clear();
    if (code/100!=2) return S_OK;
    const bool none=code==204 || code==205;
    if (!none) p->report(want);
    if (p->error==5) { p->error=none ? 7 : 3; p->changed(); }
  );
  ON(SourceChanged,
    BOOL fresh=TRUE; a->get_IsNewDocument(&fresh);
    if (!p->closing && !fresh) p->act(p->moved(source(p->web.Get())));
  );
  ON(DocumentTitleChanged,
    (void)a;
    if (!p->closing && !p->blocked) {
      LPWSTR raw=nullptr;
      if (SUCCEEDED(p->web->get_DocumentTitle(&raw))) p->doc.title=nb_string(raw);
      p->changed();
    }
  );
  ON(HistoryChanged,(void)a; if (p->skips && !p->closing) p->history(0); p->changed());
  ON(NewWindowRequested,a->put_Handled(TRUE); p->error=2; p->changed());
  ON(DownloadStarting,
    p->download(a);
  );
  ON(LaunchingExternalUriScheme,a->put_Cancel(TRUE); p->error=4; p->changed());
  ON(PermissionRequested,
    COREWEBVIEW2_PERMISSION_KIND k{};
    a->get_PermissionKind(&k);
    // The second download without a click. The app is asked about each one.
    // The profile must not keep the answer: other pages and later runs share it.
    ComPtr<ICoreWebView2PermissionRequestedEventArgs3> once;
    const bool ok=SUCCEEDED(a->QueryInterface(IID_PPV_ARGS(&once))) && SUCCEEDED(once->put_SavesInProfile(FALSE)) &&
      (p->options&16) && k==COREWEBVIEW2_PERMISSION_KIND_MULTIPLE_AUTOMATIC_DOWNLOADS;
    a->put_State(ok ? COREWEBVIEW2_PERMISSION_STATE_ALLOW : COREWEBVIEW2_PERMISSION_STATE_DENY);
  );
  ON(ScreenCaptureStarting,a->put_Cancel(TRUE));
  ON(ProcessFailed,
    COREWEBVIEW2_PROCESS_FAILED_KIND k{};
    a->get_ProcessFailedKind(&k);
    if (k<=COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED) { p->ended=true; p->wake(); }
  );
#undef ON
  return S_OK;
}

bool NbWeb::run(int op,int n,int token,const W& text) {
  if (closing || ended || status>Available) return false;
  if (op>=11 && op<=13) return command_file(op,n,token!=0,text);
  if (op==14) { if (status==Available) ask(token,n,text); return true; }
  if (op==15) { clocks.emplace_back(GetTickCount64()+uint64_t(n),token); arm(); return true; }
  if (op==8) {
    timer();
    if (serial!=token || !pending.id || pending.allowed) return false;
    act(answer(n,GetTickCount64()));
    return true;
  }
  if (op==9) {
    reported.erase(std::remove(reported.begin(),reported.end(),address(text)),reported.end());
    act(refuse(text,n));
    return true;
  }
  fragment=op==10 ? text : W{};
  if (op==10) { wake(); return true; }
  ++orders;
  if (op==7) { act(stop(n ? n : 6)); return true; }
  // A load has the address, and a line for each header.
  const size_t cut=op==Load ? text.find(L'\n') : W::npos;
  std::vector<std::pair<W,W>> headers;
  for (size_t at=cut; at!=W::npos;) {
    const size_t next_line=text.find(L'\n',at+1), colon=text.find(L':',at);
    headers.emplace_back(text.substr(at+1,colon-at-1),
                         text.substr(colon+1,next_line==W::npos ? next_line : next_line-colon-1));
    at=next_line;
  }
  W target=op!=Inline ? text.substr(0,cut) : text.size()<1048576 ? inline_uri(text) : W{};
  if (op==Inline && target.empty()) { error=5; changed(); return false; }
  // The last command waits for the next dispatch boundary.
  order(op,target);
  command.headers=std::move(headers);
  changed();
  return true;
}
int NbWeb::next(int* m,char* buf) {
  if (closing) return 0;
  if (ended) return 1;
  const bool ready=(!asleep || blocked) && status==Available;
  if (ready && !fragment.empty() && FAILED(web->Navigate(std::exchange(fragment,W{}).c_str()))) {
    error=5; changed();
  }
  if (ready && owed() && !command.sent) {
    act(send(GetTickCount64()));
    if (command.op==Inline) skips=true;
    if (FAILED(load() ? web->Navigate(command.url.c_str()) : command.op==Reload ? web->Reload() :
               history(command.op==Back ? -1 : 1))) act(stop(5));
  }
  timer();
  int phase=status==Available && blocked ? int(Starting) : int(status);
  if (phase!=readiness) { m[0]=readiness=phase; return 11; }
  if (tab) { m[0]=std::exchange(tab,0); return 12; }
  auto copy=[&](const W& s) {
    int len=nb_utf8(s,buf);
    buf+=len;
    return len;
  };
  if (dirty) {
    dirty=false;
    if (web && !skips) { web->get_CanGoBack(&back); web->get_CanGoForward(&forward); }
    m[0]=doc.generation;
    m[1]=error;
    // A load runs from the command on, not only from its start.
    const bool waits=!pending.id && load() && owed();
    m[2]=(pending.id || waits ? 1 : 0)|(back ? 2 : 0)|(forward ? 4 : 0);
    m[3]=blocked ? 0 : copy(doc.url); m[4]=blocked ? 0 : copy(doc.title);
    m[5]=waits && command.op==Load ? copy(command.url) : pending.id==local ? 0 : copy(pending.url);
    return 9;
  }
  if (int file=next_file(m,buf)) return file;
  if (!answers.empty()) {
    const auto& [id,bytes]=answers.front();
    const size_t n=std::min<size_t>(bytes.size()-passed,196608);
    memcpy(buf,bytes.data()+passed,n);
    passed+=n;
    m[0]=id; m[1]=passed<bytes.size(); m[3]=0; m[4]=int(n);
    if (!m[1]) { passed=0; answers.erase(answers.begin()); }
    return 16;
  }
  if (!pending.id || pending.asked || pending.allowed) return 0;
  pending.asked=true;
  m[1]=serial;
  m[3]=copy(pending.url);
  return pending.kind;
}
extern "C" int nb_web_next(int64_t handle,int* meta,char* text) {
  return (*reinterpret_cast<std::shared_ptr<NbWeb>*>(handle))->next(meta,text);
}
extern "C" int nb_web_command(int64_t handle,int op,int n,int token,const wchar_t* text,int len) {
  return (*reinterpret_cast<std::shared_ptr<NbWeb>*>(handle))->run(op,n,token,W(text,size_t(len)));
}
