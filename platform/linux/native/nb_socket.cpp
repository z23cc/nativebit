#include "nb_connection.h"
#include "../../common/nb_services.h"
#include <libsoup/soup.h>
#include <sys/random.h>
#include <deque>
#include <string>

namespace {
using Bytes=std::string;
static bool random_bytes(void *p,size_t n) {
  ssize_t got;
  do { got=getrandom(p,n,0); } while (got<0 && errno==EINTR);
  return got==ssize_t(n);
}
static bool valid(const Bytes &s) {
  // U+0000 is valid in a WebSocket message, even though GLib treats it as a terminator.
  for (size_t i=0;i<s.size();) {
    if (!g_utf8_validate(s.c_str()+i,-1,nullptr)) return false;
    i+=strlen(s.c_str()+i)+1;
  }
  return true;
}
struct Frame { Bytes wire; int pending; };
struct Socket : Connection<Socket> {
  int64_t queue=0;
  int ticket=0,limit=0,pending=0,kind=0,fragment=0,terminal=0,reply=0;
  guint timer=0;
  bool open=false,dirty=false,closing=false,reading=false,pong=false;
  std::deque<Frame> outgoing;
  Bytes accept,protocols,buffer,message,value,reason;
  char block[16384];

  void wake() {
    dirty=!ticket;
    if (ticket) nb_services_done(queue,ticket,0);
    ticket=0;
  }
  void finish(int result) {
    if (terminal) return;
    terminal=result;
    if (timer) { g_source_remove(timer); timer=0; }
    g_cancellable_cancel(cancel);
    if (io) g_io_stream_close_async(io,G_PRIORITY_DEFAULT,nullptr,nullptr,nullptr);
    wake();
  }
  void timeout(int ms) {
    if (timer) g_source_remove(timer);
    timer=g_timeout_add(ms,[](void *p)->gboolean {
      auto s=static_cast<Socket *>(p);
      s->timer=0;
      s->finish(-2);
      return G_SOURCE_REMOVE;
    },this);
  }
  bool start(char **lines,int ms) {
    g_autoptr(GUri) uri=g_uri_parse(lines[0],G_URI_FLAGS_ENCODED,nullptr);
    if (!uri || !g_uri_get_host(uri) || g_uri_get_userinfo(uri) || !lines[1]) return false;
    bool tls=!strcmp(g_uri_get_scheme(uri),"wss");
    int port=g_uri_get_port(uri);
    Bytes host=g_uri_get_host(uri);
    if (host.find(':')!=Bytes::npos) host="["+host+"]";
    if (port>=0) host+=":"+std::to_string(port);
    Bytes path=g_uri_get_path(uri);
    if (path.empty()) path="/";
    if (auto q=g_uri_get_query(uri)) path+="?"+Bytes(q);
    unsigned char nonce[16],digest[20];
    if (!random_bytes(nonce,sizeof nonce)) return false;
    g_autofree char *key=g_base64_encode(nonce,sizeof nonce);
    Bytes challenge=Bytes(key)+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
    g_autoptr(GChecksum) sum=g_checksum_new(G_CHECKSUM_SHA1);
    g_checksum_update(sum,(const guint8 *)challenge.data(),challenge.size());
    gsize size=sizeof digest;
    g_checksum_get_digest(sum,digest,&size);
    g_autofree char *encoded=g_base64_encode(digest,size);
    accept=encoded;
    Bytes request="GET "+path+" HTTP/1.1\r\nHost: "+host+"\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                  "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: "+key+"\r\n";
    protocols=lines[1];
    if (!protocols.empty()) request+="Sec-WebSocket-Protocol: "+protocols+"\r\n";
    for (int i=2;lines[i];++i) request+=Bytes(lines[i])+"\r\n";
    outgoing.push_back({request+"\r\n",0});
    timeout(ms);
    connect(((tls ? "https://" : "http://")+host+path).c_str(),tls ? 443 : 80,tls);
    return true;
  }
  void connected(int error) {
    if (terminal) return;
    if (error) return finish(error);
    send();
    pump();
  }
  void send() {
    auto &b=outgoing.front().wire;
    write(b.data(),b.size());
  }
  void wrote(bool ok) {
    if (terminal) return;
    if (!ok) return finish(-5);
    auto &f=outgoing.front();
    bool resumed=(uint8_t)f.wire[0]==0x8a;
    pending-=f.pending;
    outgoing.pop_front();
    if (!outgoing.empty()) send();
    else if (reply) return finish(reply);
    if (resumed) { pong=false; pump(); }
  }
  void frame(int op,Bytes data) {
    unsigned char key[4];
    if (!random_bytes(key,4)) return finish(-5);
    uint64_t n=data.size();
    int ext=n<126 ? 0 : n<=65535 ? 2 : 8;
    Bytes wire={char(128|op),char(128|(ext==8 ? 127 : ext==2 ? 126 : n))};
    for (int i=ext-1;i>=0;--i) wire+=char(n>>(8*i));
    wire.append((char *)key,4);
    for (size_t i=0;i<n;++i) data[i]^=key[i%4];
    int charge=op<8 ? int(n) : 0;
    pending+=charge;
    outgoing.push_back({wire+data,charge});
    if (outgoing.size()==1) send();
  }
  void close(int code,const Bytes &why,int result=0) {
    reply=result;
    reason=why;
    if (closing) {
      if (reply && outgoing.empty()) finish(reply);
      return;
    }
    closing=true;
    timeout(3000);
    frame(8,code==1005 ? Bytes{} : Bytes{char(code>>8),char(code)}+why);
  }
  void upgrade(size_t len) {
    g_autoptr(SoupMessageHeaders) h=soup_message_headers_new(SOUP_MESSAGE_HEADERS_RESPONSE);
    SoupHTTPVersion version;
    guint status;
    if (!soup_headers_parse_response(buffer.data(),len,h,&version,&status,nullptr)) return finish(-5);
    if (status!=101) return finish(status>=300 && status<400 ? -4 : -5);
    auto get=[&](const char *key) { return soup_message_headers_get_list(h,key); };
    if (version!=SOUP_HTTP_1_1 || !soup_message_headers_header_contains(h,"Connection","Upgrade") ||
        !soup_message_headers_header_contains(h,"Upgrade","websocket") || get("Sec-WebSocket-Extensions") ||
        !get("Sec-WebSocket-Accept") || get("Sec-WebSocket-Accept")!=accept) return finish(-5);
    if (auto protocol=get("Sec-WebSocket-Protocol")) {
      g_auto(GStrv) choices=g_strsplit(protocols.c_str(),", ",-1);
      if (!g_strv_contains(choices,protocol)) return finish(-5);
      value=protocol;
    }
    g_source_remove(timer);
    timer=0;
    buffer.erase(0,len);
    open=true;
    kind=3;
    wake();
  }
  void received(gssize n) {
    if (terminal) return;
    if (n<=0) return finish(-5);
    reading=false;
    buffer.append(block,n);
    pump();
  }
  void pump() {
    if (reading || terminal || kind || reply || pong) return;
    if (!open) {
      auto pos=buffer.find("\r\n\r\n");
      if ((pos==Bytes::npos ? buffer.size() : pos+4)>65536) return finish(-3);
      if (pos!=Bytes::npos) return upgrade(pos+4);
    }
    while (open && buffer.size()>=2) {
      auto p=(const uint8_t *)buffer.data();
      int op=p[0]&15;
      bool final=p[0]&128;
      int tag=p[1]&127;
      if ((p[0]&112) || (p[1]&128) || (op>=8 && (!final || tag>125 || op>10)) ||
          (op<8 && (op>2 || ((op==0)!=(fragment!=0))))) return close(1002,"",-7);
      size_t ext=tag==127 ? 8 : tag==126 ? 2 : 0;
      if (buffer.size()<ext+2) break;
      uint64_t size=ext ? 0 : tag;
      for (size_t i=0;i<ext;i++) size=(size<<8)|p[2+i];
      if ((ext==8 && (size<65536 || size>>63)) || (ext==2 && size<126)) return close(1002,"",-7);
      if (op<8 && size>limit-message.size()) return close(1009,"",-3);
      if (buffer.size()<2+ext+size) break;
      auto data=buffer.substr(2+ext,size);
      buffer.erase(0,2+ext+size);
      if (op==9) { pong=true; return frame(10,data); }
      if (op==10) continue;
      if (op==8) {
        if (size==1) return close(1002,"",-7);
        if (!size) return close(1005,"",1005);
        int code=(uint8_t(data[0])<<8)|uint8_t(data[1]);
        if (code<1000 || code==1004 || code==1005 || code==1006 ||
            (code>1014 && code<3000) || code>=5000) return close(1002,"",-7);
        data.erase(0,2);
        if (!valid(data)) return close(1007,"",-7);
        return close(code,data,code);
      }
      if (op) fragment=op;
      message+=data;
      if (final) {
        if (fragment==1 && !valid(message)) return close(1007,"",-7);
        kind=fragment;
        fragment=0;
        value.swap(message);
        return wake();
      }
    }
    reading=true;
    read(block,sizeof block);
  }
};
using Ref=std::shared_ptr<Socket>;
}
extern "C" int64_t nb_ws_open(const uint16_t *request,int n,int limit,int timeout) {
  g_autofree char *text=g_utf16_to_utf8(request,n,nullptr,nullptr,nullptr);
  if (!text) return 0;
  g_auto(GStrv) lines=g_strsplit(text,"\n",-1);
  auto s=std::make_shared<Socket>();
  s->limit=limit;
  return s->start(lines,timeout) ? reinterpret_cast<int64_t>(new Ref(s)) : 0;
}
extern "C" int64_t nb_ws_client(const uint16_t *s,int n,int limit,int timeout,const uint8_t *,int size) {
  return size ? -1 : nb_ws_open(s,n,limit,timeout);
}
extern "C" void nb_ws_arm(int64_t h,int64_t queue,int ticket) {
  auto &s=**reinterpret_cast<Ref *>(h);
  nb_services_hold(queue);
  s.queue=queue;
  s.ticket=ticket;
  if (s.dirty) s.wake();
}
extern "C" int nb_ws_head(int64_t h,int *size) {
  auto &s=**reinterpret_cast<Ref *>(h);
  *size=int((s.kind ? s.value : s.reason).size());
  return s.kind ? s.kind : s.terminal;
}
extern "C" void nb_ws_copy(int64_t h,void *out) {
  auto &s=**reinterpret_cast<Ref *>(h);
  auto &data=s.kind ? s.value : s.reason;
  memcpy(out,data.data(),data.size());
}
extern "C" int nb_ws_control(int64_t h,int k,const char *data,int n) {
  auto &s=**reinterpret_cast<Ref *>(h);
  if (k==-1) {
    s.finish(-5);
    if (s.ticket) s.wake();
    delete reinterpret_cast<Ref *>(h);
    return 0;
  }
  if (!k) return s.pending;
  if (k==-2) {
    s.kind=0;
    s.value.clear();
    s.pump();
    return 0;
  }
  if (s.terminal || s.closing || !s.open) return -1;
  if (k>=1000) s.close(k,Bytes(data,n));
  else {
    if (s.outgoing.size()>=1024) return -9;
    s.frame(k,Bytes(data,n));
  }
  return 0;
}
