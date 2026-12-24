#pragma once
#include <gio/gio.h>
#include <memory>

// Main-context only. The caller owns the buffers until completion. Keeping
// the receiver alive also keeps its stream and cancellable alive after close.
template<class Owner>
struct Connection : std::enable_shared_from_this<Owner> {
  using Ref=std::shared_ptr<Owner>;
  GCancellable *cancel=g_cancellable_new();
  GIOStream *io=nullptr;
  ~Connection() { g_clear_object(&io); g_object_unref(cancel); }
  Ref *hold() { return new Ref(this->shared_from_this()); }
  static Ref take(void *p) { return *std::unique_ptr<Ref>(static_cast<Ref *>(p)); }
  void connect(const char *uri,int port,bool tls) {
    g_autoptr(GSocketClient) client=g_socket_client_new();
    g_socket_client_set_tls(client,tls);
    g_socket_client_connect_to_uri_async(client,uri,port,cancel,[](GObject *c,GAsyncResult *r,void *p) {
      auto self=take(p);
      g_autoptr(GError) error=nullptr;
      self->io=G_IO_STREAM(g_socket_client_connect_to_uri_finish(G_SOCKET_CLIENT(c),r,&error));
      self->connected(!error ? 0 : error->domain==G_TLS_ERROR ? -6 : -5);
    },hold());
  }
  void read(void *buffer,size_t size) {
    g_input_stream_read_async(g_io_stream_get_input_stream(io),buffer,size,G_PRIORITY_DEFAULT,cancel,
      [](GObject *s,GAsyncResult *r,void *p) {
        take(p)->received(g_input_stream_read_finish(G_INPUT_STREAM(s),r,nullptr));
      },hold());
  }
  void write(const void *bytes,size_t size) {
    g_output_stream_write_all_async(g_io_stream_get_output_stream(io),bytes,size,G_PRIORITY_DEFAULT,cancel,
      [](GObject *s,GAsyncResult *r,void *p) {
        take(p)->wrote(g_output_stream_write_all_finish(G_OUTPUT_STREAM(s),r,nullptr,nullptr));
      },hold());
  }
};
