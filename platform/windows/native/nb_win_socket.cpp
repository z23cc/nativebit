#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <winhttp.h>
#include <condition_variable>
#include <deque>
#include <memory>
#include <string>
#include <thread>
#include "../../common/nb_services.h"
#include "../../common/nb_proxy.h"
#pragma comment(lib,"winhttp.lib")

namespace {
using Lock = std::unique_lock<std::mutex>;
struct Socket {
  NbProxy proxy{};
  std::mutex mutex;
  std::condition_variable cv;
  HINTERNET session=nullptr, conn=nullptr, req=nullptr, ws=nullptr;
  std::deque<std::pair<int,std::string>> sends;
  int kind=0, end=0, pending=0, ticket=0;
  int64_t queue=0;
  bool dirty=false, opened=false;
  std::string data, reason;
  ~Socket() { for (auto h:{ws,req,conn,session}) if (h) WinHttpCloseHandle(h); }
  void wake() {
    cv.notify_all();
    if (ticket) { nb_services_done(queue,ticket,0); ticket=0; dirty=false; }
    else dirty=true;
  }
  void finish(int code) { if (!end) { end=code; wake(); } }
  int connect(std::wstring s,int timeout) {
    auto i=s.find(L'\n'), j=s.find(L'\n',i+1);
    std::wstring url=L"http"+s.substr(2,i-2), head;
    if (s.size()>i+1 && j!=i+1) head=L"Sec-WebSocket-Protocol: "+s.substr(i+1,j-i-1)+L"\r\n";
    while (j!=s.npos) {
      i=j+1; j=s.find(L'\n',i); head+=s.substr(i,j-i)+L"\r\n";
    }
    URL_COMPONENTS u{}; u.dwStructSize=sizeof u;
    u.dwHostNameLength=u.dwUrlPathLength=u.dwExtraInfoLength=DWORD(-1);
    if (!WinHttpCrackUrl(url.c_str(),0,0,&u)) return -7;
    std::wstring host(u.lpszHostName,u.dwHostNameLength), path=L"/";
    if (u.dwUrlPathLength) path.assign(u.lpszUrlPath,u.dwUrlPathLength);
    if (u.dwExtraInfoLength) path.append(u.lpszExtraInfo,u.dwExtraInfoLength);
    session=WinHttpOpen(nullptr,proxy.mode ? WINHTTP_ACCESS_TYPE_NO_PROXY : WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,nullptr,nullptr,0);
    DWORD flags=u.nScheme==INTERNET_SCHEME_HTTPS ? WINHTTP_FLAG_SECURE : 0;
    DWORD off=WINHTTP_DISABLE_AUTHENTICATION|WINHTTP_DISABLE_COOKIES|WINHTTP_DISABLE_REDIRECTS;
    if (!session || !WinHttpSetTimeouts(session,timeout,timeout,timeout,timeout) ||
        !(conn=WinHttpConnect(session,host.c_str(),u.nPort,0)) ||
        !(req=WinHttpOpenRequest(conn,L"GET",path.c_str(),nullptr,nullptr,nullptr,flags)) ||
        !WinHttpSetOption(req,WINHTTP_OPTION_DISABLE_FEATURE,&off,sizeof off) ||
        !nb_win_route(req,&proxy,host) ||
        !WinHttpSetOption(req,WINHTTP_OPTION_UPGRADE_TO_WEB_SOCKET,nullptr,0) ||
        !WinHttpSendRequest(req,head.c_str(),DWORD(head.size()),nullptr,0,0,0) || !WinHttpReceiveResponse(req,nullptr))
      return GetLastError()==ERROR_WINHTTP_SECURE_FAILURE ? -6 : GetLastError()==ERROR_WINHTTP_TIMEOUT ? -2 : -5;
    DWORD status=0, n=sizeof status;
    if (!WinHttpQueryHeaders(req,WINHTTP_QUERY_STATUS_CODE|WINHTTP_QUERY_FLAG_NUMBER,nullptr,&status,&n,nullptr) ||
        status!=101) return status>=300 && status<400 ? -4 : -7;
    wchar_t proto[8193]; n=sizeof proto;
    if (WinHttpQueryHeaders(req,WINHTTP_QUERY_CUSTOM,L"Sec-WebSocket-Protocol",proto,&n,nullptr))
      for (DWORD p=0;p<n/2;++p) data+=char(proto[p]);
    // The upgrade must not inherit the handshake deadline for idle reads.
    if (!WinHttpSetTimeouts(req,timeout,timeout,30000,0)) return -5;
    ws=WinHttpWebSocketCompleteUpgrade(req,0);
    return ws ? 0 : -5;
  }
  void writer(int timeout) {
    Lock lock(mutex);
    if (!cv.wait_for(lock,std::chrono::milliseconds(timeout),[&]{return opened||end;})) finish(-2);
    if (!opened) return;
    while (!end) {
      cv.wait(lock,[&]{return end||!sends.empty();});
      if (end) break;
      auto msg=std::move(sends.front()); sends.pop_front();
      auto k=msg.first; auto &b=msg.second; auto n=DWORD(b.size());
      lock.unlock();
      DWORD error=k>=1000 ? WinHttpWebSocketShutdown(ws,USHORT(k),b.data(),n) :
        WinHttpWebSocketSend(ws,k==1 ? WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE :
          WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE,b.data(),n);
      lock.lock();
      if (k<1000) pending-=int(n);
      if (error) finish(-5);
      else if (k>=1000 && !cv.wait_for(lock,std::chrono::seconds(3),[&]{return end!=0;})) finish(-2);
    }
    lock.unlock();
    WinHttpWebSocketClose(ws,WINHTTP_WEB_SOCKET_SUCCESS_CLOSE_STATUS,nullptr,0);
  }
  void reader(std::wstring fields,int limit,int timeout) {
    int error=connect(std::move(fields),timeout);
    Lock lock(mutex);
    if (error || end) return finish(error);
    opened=true; kind=3; wake();
    char part[32768];
    while (!end) {
      cv.wait(lock,[&]{return !kind||end;});
      if (end) return;
      lock.unlock();
      WINHTTP_WEB_SOCKET_BUFFER_TYPE type{};
      DWORD n=0, rc=WinHttpWebSocketReceive(ws,part,sizeof part,&n,&type);
      lock.lock();
      if (rc || end) return finish(rc==ERROR_INVALID_DATA || rc==ERROR_WINHTTP_INVALID_SERVER_RESPONSE || rc==ERROR_NO_UNICODE_TRANSLATION ? -7 : -5);
      if (type==WINHTTP_WEB_SOCKET_CLOSE_BUFFER_TYPE) {
        USHORT code=0;
        if (WinHttpWebSocketQueryCloseStatus(ws,&code,part,sizeof part,&n)) return finish(-7);
        reason.assign(part,n); return finish(code ? code : 1005);
      }
      if (data.size()+n>size_t(limit)) return finish(-3);
      data.append(part,n);
      if (type==WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE || type==WINHTTP_WEB_SOCKET_BINARY_MESSAGE_BUFFER_TYPE) {
        kind=type==WINHTTP_WEB_SOCKET_UTF8_MESSAGE_BUFFER_TYPE ? 1 : 2; wake();
      }
    }
  }
};
using Ref=std::shared_ptr<Socket>;
}
extern "C" int64_t nb_ws_client(const wchar_t *s,int n,int limit,int timeout,const uint8_t *cfg,int size) {
  auto w=std::make_shared<Socket>();
  if (!nb_proxy_init(&w->proxy,cfg,size)) return 0;
  if (w->proxy.mode=='S') return -1;
  std::thread(&Socket::writer,w,timeout).detach();
  std::thread(&Socket::reader,w,std::wstring(s,n),limit,timeout).detach();
  return reinterpret_cast<int64_t>(new Ref(w));
}
#define WS auto w=*reinterpret_cast<Ref *>(h); Lock lock(w->mutex)
extern "C" void nb_ws_arm(int64_t h,int64_t q,int t) {
  WS; nb_services_hold(q); w->queue=q; w->ticket=t; if (w->dirty) w->wake();
}
extern "C" int nb_ws_head(int64_t h,int *n) {
  WS; *n=int((w->kind ? w->data : w->reason).size()); return w->kind ? w->kind : w->end;
}
extern "C" void nb_ws_copy(int64_t h,void *out) {
  WS; auto &b=w->kind ? w->data : w->reason; memcpy(out,b.data(),b.size());
}
extern "C" int nb_ws_control(int64_t h,int k,const char *b,int n) {
  WS;
  if (!k) return w->pending;
  if (k==-1) { w->end=-5; w->wake(); delete reinterpret_cast<Ref *>(h); return 0; }
  if (k==-2) { w->data.clear(); w->kind=0; w->cv.notify_all(); return 0; }
  if (w->end) return -1;
  if (k<1000 && w->sends.size()>=1024) return -9;
  w->sends.emplace_back(k,std::string(b,n));
  if (k<1000) w->pending+=n;
  w->cv.notify_all(); return 0;
}
