#import <Foundation/Foundation.h>
#import "nb_connection.h"
#include "../../common/nb_proxy.h"
#include "../../common/nb_services.h"

@interface NBSocket : NSObject {
@public
  nw_connection_t conn;
  dispatch_queue_t io;
  int64_t queue;
  int ticket, kind, end, pending, count;
  BOOL dirty, opened;
  NSData *value, *reason;
}
@end

@implementation NBSocket
- (void)wake {
  if (ticket) {
    nb_services_done(queue, ticket, 0);
    ticket = 0;
    dirty = NO;
  } else dirty = YES;
}

- (void)finish:(int)code reason:(NSData *)data {
  @synchronized(self) {
    if (end) return;
    end = code;
    reason = data;
    [self wake];
  }
}

- (void)state:(nw_connection_state_t)state error:(nw_error_t)e {
  // The protocol replies to a peer close itself. ENOTCONN can arrive
  // before the buffered messages and close frame reach the next receive.
  if (opened && nb_net_drained(e)) return;
  if (state == nw_connection_state_failed || (state == nw_connection_state_waiting && e))
    return [self finish:nb_net_error(e) reason:nil];
  if (state != nw_connection_state_ready) return;
  nw_protocol_metadata_t m = nw_connection_copy_protocol_metadata(conn, nw_protocol_copy_ws_definition());
  nw_ws_response_t response = m ? nw_ws_metadata_copy_server_response(m) : nil;
  const char *p = response ? nw_ws_response_get_selected_subprotocol(response) : NULL;
  @synchronized(self) {
    if (end || opened) return;
    opened = YES;
    kind = 3;
    value = p ? [NSData dataWithBytes:p length:strlen(p)] : nil;
    [self wake];
  }
}

- (void)send:(int)k data:(dispatch_data_t)d length:(int)n {
  nw_content_context_t ctx = nw_content_context_create("message");
  nw_protocol_metadata_t m = nw_ws_create_metadata(k >= 1000 ? nw_ws_opcode_close
                                                   : k == 2  ? nw_ws_opcode_binary
                                                             : nw_ws_opcode_text);
  if (k >= 1000) nw_ws_metadata_set_close_code(m, k);
  nw_content_context_set_metadata_for_protocol(ctx, m);
  nw_connection_send(conn, d, ctx, true, ^(nw_error_t e) {
    @synchronized(self) {
      if (k < 1000) {
        self->pending -= n;
        self->count--;
      }
      if (e) [self finish:nb_net_error(e) reason:nil];
    }
  });
}

- (void)read {
  nw_connection_receive_message(
      conn, ^(dispatch_data_t d, nw_content_context_t ctx, bool complete, nw_error_t e) {
        nw_protocol_metadata_t m =
            ctx ? nw_content_context_copy_protocol_metadata(ctx, nw_protocol_copy_ws_definition()) : nil;
        if (!m || !complete || (e && !nb_net_drained(e))) return [self finish:nb_net_error(e) reason:nil];
        nw_ws_opcode_t op = nw_ws_metadata_get_opcode(m);
        @synchronized(self) {
          if (self->end) return;
          if (op == nw_ws_opcode_close) {
            int code = nw_ws_metadata_get_close_code(m);
            [self finish:code ?: 1005 reason:(NSData *)d];
          } else if (op == nw_ws_opcode_text || op == nw_ws_opcode_binary) {
            self->kind = op == nw_ws_opcode_text ? 1 : 2;
            self->value = (NSData *)d;
            [self wake];
          } else [self read];
        }
      });
}
@end

int64_t nb_ws_client(const unichar *s, int n, int limit, int timeout, const uint8_t *bytes, int size) {
  NSString *request = [[NSString alloc] initWithCharacters:s length:n];
  NSArray<NSString *> *lines = [request componentsSeparatedByString:@"\n"];
  NSURL *url = [NSURL URLWithString:lines[0]];
  if (!url.host.length || url.user || url.password) return 0;
  nw_endpoint_t ep = nw_endpoint_create_url(url.absoluteString.UTF8String);
  if (!ep) return 0;
  nw_protocol_options_t ws = nw_ws_create_options(nw_ws_version_13);
  nw_ws_options_set_maximum_message_size(ws, limit);
  nw_ws_options_set_auto_reply_ping(ws, true);
  if (lines[1].length)
    for (NSString *p in [lines[1] componentsSeparatedByString:@", "])
      nw_ws_options_add_subprotocol(ws, p.UTF8String);
  for (NSUInteger i = 2; i < lines.count; i++) {
    NSUInteger j = [lines[i] rangeOfString:@":"].location;
    nw_ws_options_add_additional_header(ws, [lines[i] substringToIndex:j].UTF8String,
                                        [lines[i] substringFromIndex:j + 1].UTF8String);
  }
  NBSocket *w = [NBSocket new];
  w->io = nb_net_queue();
  nw_privacy_context_t privacy = nil;
  if (size) {
    NbProxy p = {0};
    if (!nb_proxy_init(&p, bytes, size) || nb_direct(&p, url.host.UTF8String) || nb_loopback(url.host.UTF8String)) return -1;
    if (@available(macOS 14, *)) {
      nw_proxy_config_t proxy = nb_proxy_config(&p);
      privacy = nw_privacy_context_create("nativebit.ws");
      if (!proxy || !privacy) return 0;
      nw_privacy_context_add_proxy(privacy, proxy);
    } else return -1;
  }
  w->conn = nb_net_routed(ep, [url.scheme.lowercaseString isEqual:@"wss"], ws, w->io, false, privacy);
  if (!w->conn) return 0;
  __weak NBSocket *weak = w;
  nw_connection_set_state_changed_handler(w->conn, ^(nw_connection_state_t state, nw_error_t e) {
    [weak state:state error:e];
  });
  nb_net_after(w->io, timeout, ^{
    NBSocket *v = weak;
    if (v) @synchronized(v) {
      if (!v->opened) [v finish:-2 reason:nil];
    }
  });
  nw_connection_start(w->conn);
  return (int64_t)CFBridgingRetain(w);
}
#define WS NBSocket *w=(__bridge NBSocket *)(void *)h; @synchronized(w)
void nb_ws_arm(int64_t h,int64_t q,int t) {
  WS { nb_services_hold(q); w->queue=q; w->ticket=t; if (w->dirty) [w wake]; }
}
int nb_ws_head(int64_t h,int *size) {
  WS { *size=(int)(w->kind ? w->value : w->reason).length; return w->kind ?: w->end; }
}
void nb_ws_copy(int64_t h,void *out) {
  WS { NSData *d=w->kind ? w->value : w->reason; [d getBytes:out length:d.length]; }
}
int nb_ws_control(int64_t h, int k, const void *b, int n) {
  WS {
    if (!k) return w->pending;
    if (k == -1) {
      w->end = -5;
      [w wake];
      nw_connection_cancel(w->conn);
      CFRelease((CFTypeRef)h);
      return 0;
    }
    if (k == -2) {
      w->kind = 0;
      w->value = nil;
      if (!w->end) [w read];
      return 0;
    }
    if (w->end) return -1;
    if (k >= 1000) {
      __weak NBSocket *weak = w;
      nb_net_after(w->io, 3000, ^{
        [weak finish:-2 reason:nil];
      });
    } else {
      if (w->count >= 1024) return -9;
      w->pending += n;
      w->count++;
    }
    dispatch_data_t data = dispatch_data_create(b, n, NULL, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    [w send:k data:data length:n];
    return 0;
  }
}
