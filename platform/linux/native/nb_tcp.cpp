#include "../../common/nb_tcp.h"
#include "nb_connection.h"
#include <string>

namespace {
struct Tcp : Connection<Tcp> {
  std::string host,output;
  int port,mode,failure=0;
  bool keep;
  uint8_t input[16384];
  struct Slot { int64_t queue; int ticket; guint timer; } slots[2]{};

  void complete(int i,int result) {
    auto &s=slots[i];
    if (!s.ticket) return;
    if (s.timer) g_source_remove(s.timer);
    nb_services_done(s.queue,s.ticket,result);
    s={};
  }
  void stop(int error) {
    if (failure) return;
    failure=error;
    g_cancellable_cancel(cancel);
    if (io) g_io_stream_close_async(io,G_PRIORITY_DEFAULT,nullptr,nullptr,nullptr);
    complete(0,error);
    complete(1,error);
  }
  void connected(int error) {
    if (failure) return;
    if (error) return stop(error);
    auto socket=g_socket_connection_get_socket(G_SOCKET_CONNECTION(io));
    g_socket_set_keepalive(socket,keep);
    complete(1,0);
  }
  void received(gssize n) {
    if (n<0) stop(NB_TCP_NETWORK);
    else complete(0,n);
  }
  void wrote(bool ok) {
    if (!ok) stop(NB_TCP_NETWORK);
    else complete(1,0);
  }
  void upgrade() {
    // No buffered plaintext reader. Any extra bytes must go through the TLS handshake.
    g_autoptr(GSocketConnectable) peer=g_network_address_new(host.c_str(),port);
    auto tls=g_tls_client_connection_new(io,peer,nullptr);
    if (!tls) return stop(NB_TCP_TLS);
    g_object_unref(io);
    io=tls;
    mode=1;
    g_tls_connection_handshake_async(G_TLS_CONNECTION(io),G_PRIORITY_DEFAULT,cancel,
      [](GObject *o,GAsyncResult *r,void *p) {
        auto t=take(p);
        if (g_tls_connection_handshake_finish(G_TLS_CONNECTION(o),r,nullptr)) t->complete(1,0);
        else t->stop(NB_TCP_TLS);
      },hold());
  }
  void start(int op,const uint8_t *bytes,int n) {
    if (op==TCP_OPEN) {
      g_autofree char *uri=g_uri_join(G_URI_FLAGS_NONE,"tcp",nullptr,host.c_str(),port,"",nullptr,nullptr);
      return connect(uri,port,mode==1);
    }
    if (!io) return stop(NB_TCP_NETWORK);
    if (op==TCP_UPGRADE) return upgrade();
    if (op==TCP_FINISH) {
      if (!mode) return wrote(g_socket_shutdown(g_socket_connection_get_socket(G_SOCKET_CONNECTION(io)),
                                               false,true,nullptr));
      g_output_stream_close_async(g_io_stream_get_output_stream(io),G_PRIORITY_DEFAULT,cancel,
        [](GObject *s,GAsyncResult *r,void *p) {
          take(p)->wrote(g_output_stream_close_finish(G_OUTPUT_STREAM(s),r,nullptr));
        },hold());
      return;
    }
    if (n<1 || n>16384) return stop(NB_TCP_NETWORK);
    if (op==TCP_READ_BYTES) return read(input,n);
    output.assign(reinterpret_cast<const char *>(bytes),n);
    write(output.data(),n);
  }
};
using TcpRef=std::shared_ptr<Tcp>;
}

int64_t nb_tcp_new(const char *host,int port,int mode,int keep) {
  auto t=std::make_shared<Tcp>();
  t->host=host; t->port=port; t->mode=mode; t->keep=keep;
  return reinterpret_cast<int64_t>(new TcpRef(t));
}
void nb_tcp_start(int64_t h,int op,const uint8_t *data,int n,int ms,int64_t q,int ticket) {
  auto &t=**reinterpret_cast<TcpRef *>(h);
  nb_services_hold(q);
  auto &slot=t.slots[op!=TCP_READ_BYTES];
  if (t.failure || slot.ticket) return nb_services_done(q,ticket,t.failure ? t.failure : NB_TCP_NETWORK);
  slot={q,ticket,g_timeout_add(ms,[](void *p)->gboolean {
    auto t=static_cast<Tcp *>(p);
    t->stop(NB_TCP_TIMEOUT);
    return G_SOURCE_REMOVE;
  },&t)};
  t.start(op,data,n);
}
void nb_tcp_copy(int64_t h,uint8_t *out,int n) {
  if (n>0 && n<=16384) memcpy(out,(*reinterpret_cast<TcpRef *>(h))->input,n);
}
void nb_tcp_close(int64_t h) {
  std::unique_ptr<TcpRef> t(reinterpret_cast<TcpRef *>(h));
  (*t)->stop(NB_TCP_NETWORK);
}
