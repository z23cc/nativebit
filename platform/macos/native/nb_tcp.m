@import Foundation;
#import "nb_connection.h"
#include "../../common/nb_tcp.h"

// One queue owns the two outstanding service tickets. A framer handles only
// plaintext negotiation, before Network.framework starts its TLS handshake.
@interface NbTcp : NSObject {
@public
  dispatch_queue_t queue;
  nw_connection_t conn;
  nw_framer_t preamble;
  dispatch_source_t timers[2];
  int64_t bus;
  int tickets[2], failure;
  BOOL eof, ready;
  nw_error_t afterChunk;
  NSData *chunk;
  NSUInteger remaining;
}
@property(copy) void (^readPlain)(int);
@end

@implementation NbTcp
- (void)complete:(int)i code:(int)code {
  if (!tickets[i]) return;
  dispatch_source_cancel(timers[i]);
  timers[i] = nil;
  int ticket = tickets[i];
  tickets[i] = 0;
  nb_services_done(bus, ticket, code);
}
- (void)stop:(int)error {
  if (!failure) failure = error;
  if (conn) nw_connection_cancel(conn);
  conn = nil;
  preamble = nil;
  self.readPlain = nil;
  [self complete:0 code:failure];
  [self complete:1 code:failure];
}
- (void)fail:(nw_error_t)e {
  [self stop:nb_net_error(e)];
}
- (nw_protocol_options_t)negotiation {
  __weak NbTcp *weak = self;
  nw_protocol_definition_t def = nw_framer_create_definition("nb.starttls", 0,
      ^nw_framer_start_result_t(nw_framer_t f) {
    NbTcp *s = weak;
    if (!s) return nw_framer_start_result_ready;
    // Both callbacks and explicit reads below run on the framer's own queue.
    __block size_t requested = 0;
    void (^parse)(nw_framer_t) = ^(nw_framer_t framer) {
      if (!requested) return;
      nw_framer_parse_input(framer, 1, requested, NULL, ^size_t(uint8_t *p, size_t len, bool last) {
        if (len || last) {
          requested = 0;
          NSData *data = [NSData dataWithBytes:p length:len];
          dispatch_async(s->queue, ^{
            if (s->failure) return;
            s->chunk = data;
            s->eof = !len;
            [s complete:0 code:(int)len];
          });
        }
        return len;
      });
    };
    nw_framer_set_input_handler(f, ^size_t(nw_framer_t framer) { parse(framer); return 1; });
    nw_framer_pass_through_output(f);
    dispatch_async(s->queue, ^{
      if (s->failure) return;
      if (s->preamble) { [s stop:NB_TCP_NETWORK]; return; }
      s->preamble = f;
      s->remaining = 65536;
      s.readPlain = ^(int n) {
        nw_framer_async(f, ^{ requested = n; parse(f); });
      };
      [s complete:1 code:0];
    });
    return nw_framer_start_result_will_mark_ready;
  });
  return nw_framer_create_options(def);
}
@end

int64_t nb_tcp_new(const char *host, int port, int mode, int keep_alive) {
  NbTcp *s = [NbTcp new];
  s->queue = nb_net_queue();
  char service[8];
  snprintf(service, sizeof(service), "%d", port);
  nw_endpoint_t address = nw_endpoint_create_host(host, service);
  if (!address) return 0;
  s->conn = nb_net_tcp(address, mode == 1, mode == 2 ? [s negotiation] : nil, s->queue, keep_alive);
  if (!s->conn) return 0;
  __weak NbTcp *weak = s;
  nw_connection_set_state_changed_handler(s->conn, ^(nw_connection_state_t state, nw_error_t error) {
    NbTcp *socket = weak;
    if (!socket) return;
    // After a local FIN even a failed path can still have queued bytes and
    // an orderly EOF. Once ready, only the I/O completions settle tickets.
    if (socket->ready) return;
    if (state == nw_connection_state_ready) {
      socket->ready = YES;
      [socket complete:1 code:0];
    }
    if (state == nw_connection_state_failed || state == nw_connection_state_waiting) {
      if (error) [socket fail:error]; else [socket stop:NB_TCP_NETWORK];
    }
  });
  return (int64_t)(__bridge_retained void *)s;
}

void nb_tcp_start(int64_t h, int op, const uint8_t *bytes, int n, int ms, int64_t bus, int ticket) {
  NbTcp *s = (__bridge NbTcp *)(void *)h;
  NSData *payload = op == TCP_WRITE_BYTES ? [NSData dataWithBytes:bytes length:n] : nil;
  nb_services_hold(bus);
  dispatch_async(s->queue, ^{
    if (s->failure) { nb_services_done(bus,ticket,s->failure); return; }
    int i = op != TCP_READ_BYTES;
    s->bus = bus;
    s->tickets[i] = ticket;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, s->queue);
    s->timers[i] = timer;
    dispatch_source_set_timer(timer, nb_net_deadline(ms),
                              DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(timer, ^{
      if (s->tickets[i] == ticket) [s stop:NB_TCP_TIMEOUT];
    });
    dispatch_resume(timer);
    if (op == TCP_OPEN) { nw_connection_start(s->conn); return; }
    nw_framer_t f = s->preamble;
    if (f) {
      if (op == TCP_READ_BYTES) { s.readPlain(n); return; }
      if (op == TCP_UPGRADE) {
        s->preamble = nil;
        s.readPlain = nil;
        nw_framer_async(f, ^{
          if (!nw_framer_prepend_application_protocol(f, nw_tls_create_options())) {
            dispatch_async(s->queue, ^{ [s stop:NB_TCP_TLS]; });
            return;
          }
          nw_framer_pass_through_input(f);
          nw_framer_mark_ready(f);
        });
        return;
      }
      if ((NSUInteger)n > s->remaining) { [s stop:NB_TCP_NETWORK]; return; }
      s->remaining -= n;
      nw_framer_async(f, ^{
        nw_framer_write_output(f, payload.bytes, n);
        dispatch_async(s->queue, ^{ [s complete:1 code:0]; });
      });
    } else if (op == TCP_READ_BYTES) {
      if (s->afterChunk) { [s fail:s->afterChunk]; return; }
      if (s->eof) { [s complete:0 code:0]; return; }
      nw_connection_receive(s->conn, 1, n, ^(dispatch_data_t data, nw_content_context_t ctx,
                                             bool last, nw_error_t err) {
        if (err && (!data || !dispatch_data_get_size(data))) { [s fail:err]; return; }
        s->afterChunk = err;
        s->eof = last && (!ctx || nw_content_context_get_is_final(ctx));
        s->chunk = (NSData *)data;
        [s complete:0 code:(int)s->chunk.length];
      });
    } else {
      dispatch_data_t data = payload ? dispatch_data_create(payload.bytes, n, s->queue, DISPATCH_DATA_DESTRUCTOR_DEFAULT) : nil;
      nw_content_context_t ctx = op == TCP_FINISH ? NW_CONNECTION_FINAL_MESSAGE_CONTEXT : NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT;
      nw_connection_send(s->conn, data, ctx, true, ^(nw_error_t err) {
        if (err) [s fail:err]; else [s complete:1 code:0];
      });
    }
  });
}

void nb_tcp_copy(int64_t h, uint8_t *dst, int n) {
  NbTcp *s = (__bridge NbTcp *)(void *)h;
  [s->chunk getBytes:dst length:n];
}

void nb_tcp_close(int64_t h) {
  NbTcp *s = (__bridge_transfer NbTcp *)(void *)h;
  dispatch_async(s->queue, ^{ [s stop:NB_TCP_NETWORK]; });
}
