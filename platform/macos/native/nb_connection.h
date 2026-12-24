#pragma once
@import Network;

static dispatch_queue_t nb_net_queue(void) {
  return dispatch_queue_create("nativebit.connection", DISPATCH_QUEUE_SERIAL);
}

static inline bool nb_net_drained(nw_error_t error) {
  return error && nw_error_get_error_domain(error) == nw_error_domain_posix &&
      nw_error_get_error_code(error) == ENOTCONN;
}

static int nb_net_error(nw_error_t error) {
  if (error && nw_error_get_error_domain(error) == nw_error_domain_tls) return -6;
  if (error && nw_error_get_error_domain(error) == nw_error_domain_posix) {
    switch (nw_error_get_error_code(error)) {
      case EMSGSIZE: return -3;
      case EPROTO: return -7;
      case ETIMEDOUT: return -2;
    }
  }
  return -5;
}

static nw_connection_t nb_net_routed(nw_endpoint_t endpoint, bool tls, nw_protocol_options_t layer,
                                   dispatch_queue_t queue, bool keep_alive, nw_privacy_context_t privacy) {
  nw_parameters_t params = nw_parameters_create_secure_tcp(
      tls ? NW_PARAMETERS_DEFAULT_CONFIGURATION : NW_PARAMETERS_DISABLE_PROTOCOL,
      keep_alive ? ^(nw_protocol_options_t tcp) { nw_tcp_options_set_enable_keepalive(tcp, true); }
                 : NW_PARAMETERS_DEFAULT_CONFIGURATION);
  if (privacy) nw_parameters_set_privacy_context(params, privacy);
  if (layer)
    nw_protocol_stack_prepend_application_protocol(nw_parameters_copy_default_protocol_stack(params), layer);
  nw_connection_t conn = nw_connection_create(endpoint, params);
  if (conn) nw_connection_set_queue(conn, queue);
  return conn;
}

static inline nw_connection_t nb_net_tcp(nw_endpoint_t ep, bool tls, nw_protocol_options_t layer,
                                          dispatch_queue_t queue, bool keep_alive) {
  return nb_net_routed(ep, tls, layer, queue, keep_alive, nil);
}

static dispatch_time_t nb_net_deadline(int ms) {
  return dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC);
}

static inline void nb_net_after(dispatch_queue_t queue, int ms, dispatch_block_t action) {
  dispatch_after(nb_net_deadline(ms), queue, action);
}
