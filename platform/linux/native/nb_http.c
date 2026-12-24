#include <libsoup/soup.h>
#define NB_HTTP_IMPLEMENTATION
#include "../../common/nb_upload.h"

// A fresh stream per hop reads the same positional upload plan. libsoup can
// poll regular files on the main context without a per-request worker.
typedef struct {
  GInputStream parent;
  NbUpload *source;
  NbHttpSlot *slot;
  GSource *ready;
  int offset;
} NbReader;
typedef GInputStreamClass NbReaderClass;

static gboolean readable(GPollableInputStream *stream) {
  NbReader *r = (NbReader *)stream;
  if (!r->source->generated) return TRUE;
  NbHttpSlot *s = r->slot;
  if (!s->have) http_pull(s, NULL, 0);
  return !s->asking;
}
static GSource *reader_source(GPollableInputStream *stream, GCancellable *cancel) {
  NbReader *r = (NbReader *)stream;
  GSource *idle = g_timeout_source_new(0);
  g_clear_pointer(&r->ready, g_source_unref);
  r->ready = g_source_ref(idle);
  if (!readable(stream)) g_source_set_ready_time(idle, -1);
  GSource *source = g_pollable_source_new_full(stream, idle, cancel);
  g_source_unref(idle);
  return source;
}
static void pollable_init(GPollableInputStreamInterface *iface) {
  iface->is_readable = readable;
  iface->create_source = reader_source;
}
G_DEFINE_TYPE_WITH_CODE(NbReader, nb_reader, G_TYPE_INPUT_STREAM,
    G_IMPLEMENT_INTERFACE(G_TYPE_POLLABLE_INPUT_STREAM, pollable_init))

static gssize reader_read(GInputStream *stream, void *dst, gsize size, GCancellable *cancel, GError **error) {
  NbReader *r = (NbReader *)stream;
  if (g_cancellable_set_error_if_cancelled(cancel, error)) return -1;
  if (r->source->generated) {
    int n = http_pull(r->slot, dst, MIN(size, 65536));
    if (n < 0) g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_WOULD_BLOCK, "Waiting");
    return n;
  }
  if (r->offset == r->source->length) return 0;
  uint8_t small[64];
  int n = nb_up_read(r->source, r->offset, size < 32 ? small : dst, size < 32 ? 64 : MIN(size, HTTP_BLOCK));
  if (n <= 0) {
    g_set_error_literal(error, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT, "Invalid upload");
    return -1;
  }
  if (size < 32) {
    n = MIN((int)size, n);
    memcpy(dst, small, n);
  }
  r->offset += n;
  return n;
}
static void nb_reader_init(NbReader *r) { (void)r; }
static void reader_free(GObject *obj) {
  NbReader *r = (NbReader *)obj;
  g_clear_pointer(&r->ready, g_source_unref);
  G_OBJECT_CLASS(nb_reader_parent_class)->finalize(obj);
}
static void nb_reader_class_init(NbReaderClass *cls) {
  cls->read_fn = reader_read;
  G_OBJECT_CLASS(cls)->finalize = reader_free;
}

typedef struct {
  NbHttpSlot *slot;
  GCancellable *cancel;
  SoupMessage *message;
  NbReader *reader;
  SoupMessageHeaders *fields;
  GInputStream *stream;
  GBytes *payload;
  NbUpload *source;
  int length;
  guint timer;
  bool pending;
} Job;

static void http_copy_block(void *owner, size_t off, size_t size, uint8_t *out) {
  memcpy(out, (const uint8_t *)g_bytes_get_data(owner, NULL) + off, size);
}
static void http_drop_block(void *owner) { g_bytes_unref(owner); }
static void http_session_close(void *session) { g_object_unref(session); }

static void clear_request(Job *w) {
  g_clear_object(&w->reader);
  if (w->message) g_signal_handlers_disconnect_by_data(w->message, w);
  g_clear_object(&w->stream);
  g_clear_object(&w->message);
}

// Exactly one send or read can still own a callback. Cancellation during
// backpressure has no callback to wait for, so release the slot immediately.
static void finish(Job *w, int code) {
  NbHttpSlot *s = w->slot;
  http_end(s, code);
  if (w->pending) {
    g_cancellable_cancel(w->cancel);
    return;
  }
  s->work = NULL;
  if (w->timer) g_source_remove(w->timer);
  clear_request(w);
  g_object_unref(w->cancel);
  soup_message_headers_unref(w->fields);
  nb_up_free(w->source);
  g_bytes_unref(w->payload);
  g_free(w);
  http_release(s);
}

static void schedule(Job *w);
static gboolean expired(gpointer data) {
  Job *w = data;
  int code = http_timeout(w->slot, http_now());
  w->timer = 0;
  if (code) finish(w, code);
  else schedule(w);
  return G_SOURCE_REMOVE;
}

static void schedule(Job *w) {
  NbHttpSlot *s = w->slot;
  int64_t when = (s->paused || s->asking) ? s->deadline : MIN(s->due, s->deadline);
  if (w->timer) g_source_remove(w->timer);
  w->timer = when == INT64_MAX ? 0 : g_timeout_add(MAX(0, when - http_now()), expired, w);
}

static void http_unpark(NbHttpSlot *s) {
  Job *w = s->work;
  if (w && w->reader && w->reader->ready) g_source_set_ready_time(w->reader->ready, 0);
  if (w && !s->cancelled && !s->end) schedule(w);
}
static void receive(Job *w);
static void http_control(NbHttpSlot *s, bool cancel) {
  Job *w = s->work;
  if (!w) return;
  if (cancel) return finish(w, HTTP_NETWORK);
  schedule(w);
  if (!s->paused) receive(w);
}

static int failure(const GError *e) {
  if (e->domain == G_TLS_ERROR) return HTTP_TLS;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_PROXY_AUTH_FAILED) ||
      g_error_matches(e, G_IO_ERROR, G_IO_ERROR_PROXY_NEED_AUTH)) return HTTP_PROXY_AUTH;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_INVALID_ARGUMENT)) return HTTP_INVALID;
  if (g_error_matches(e, G_IO_ERROR, G_IO_ERROR_INVALID_DATA)) return HTTP_PROTOCOL;
  if (e->domain == SOUP_SESSION_ERROR) return HTTP_PROTOCOL;
  return HTTP_NETWORK;
}

static void received(GObject *stream, GAsyncResult *res, gpointer data) {
  Job *w = data;
  NbHttpSlot *s = w->slot;
  GError *error = NULL;
  GBytes *bytes = g_input_stream_read_bytes_finish(G_INPUT_STREAM(stream), res, &error);
  w->pending = false;
  int code = http_timeout(s, http_now());
  if (error || code || s->cancelled || s->end || !g_bytes_get_size(bytes)) {
    if (!code) code = error ? failure(error) :
        s->expected >= 0 && s->downloaded != s->expected ? HTTP_NETWORK : HTTP_DONE;
    g_clear_pointer(&bytes, g_bytes_unref);
    g_clear_error(&error);
    return finish(w, code);
  }
  http_append(s, bytes, g_bytes_get_size(bytes));
  if (s->end) return finish(w, s->end);
  if (!s->paused) receive(w);
}

static void receive(Job *w) {
  w->pending = true;
  g_input_stream_read_bytes_async(w->stream, MIN(HTTP_BLOCK, HTTP_WINDOW - w->slot->count),
                                  G_PRIORITY_DEFAULT, w->cancel, received, w);
}

static bool valid(GUri *uri) {
  return uri && g_uri_get_host(uri) && *g_uri_get_host(uri) && !g_uri_get_userinfo(uri) &&
    (!strcmp(g_uri_get_scheme(uri), "https") || !strcmp(g_uri_get_scheme(uri), "http"));
}

static void send_request(Job *w, SoupMessage *message);
static int follow(Job *w, const char *location, int status) {
  NbHttpSlot *s = w->slot;
  if (!location || !*location || strchr(location, '\\')) return HTTP_REDIRECT;
  GUri *a = soup_message_get_uri(w->message);
  GUri *b = g_uri_parse_relative(a, location, SOUP_HTTP_URI_FLAGS, NULL);
  if (!valid(b)) {
    g_clear_pointer(&b, g_uri_unref);
    return HTTP_REDIRECT;
  }
  const char *method = soup_message_get_method(w->message);
  bool tls = !strcmp(g_uri_get_scheme(a), "https"), secure = !strcmp(g_uri_get_scheme(b), "https");
  bool same = tls == secure && g_uri_get_port(a) == g_uri_get_port(b) &&
      !g_ascii_strcasecmp(g_uri_get_host(a), g_uri_get_host(b));
  int action = nb_redirect(status, s->hops, tls, secure, same, method, w->length, s->upload_left);
  if (action >= 0 && !(action & HTTP_GET) && w->length && w->source && w->source->once)
    action = HTTP_REDIRECT;
  SoupMessage *next = action < 0 ? NULL : soup_message_new_from_uri(action & HTTP_GET ? "GET" : method, b);
  g_uri_unref(b);
  if (!next) return action < 0 ? action : HTTP_REDIRECT;
  SoupMessageHeaders *kept = soup_message_headers_new(SOUP_MESSAGE_HEADERS_REQUEST);
  SoupMessageHeadersIter it;
  const char *key, *value;
  soup_message_headers_iter_init(&it, w->fields);
  while (soup_message_headers_iter_next(&it, &key, &value))
    if (nb_keep_header(action, key)) soup_message_headers_append(kept, key, value);
  soup_message_headers_unref(w->fields);
  w->fields = kept;
  if (action & HTTP_GET) w->length = 0;
  s->upload_total += w->length;
  s->hops--;
  clear_request(w);
  send_request(w, next);
  return 0;
}

static int headers(Job *w) {
  NbHttpSlot *s = w->slot;
  int status = soup_message_get_status(w->message);
  if (status == 407 && s->port->proxy.mode == 'H') return HTTP_PROXY_AUTH;
  if (status < 200 || status > 599) return HTTP_PROTOCOL;
  SoupMessageHeaders *fields = soup_message_get_response_headers(w->message);
  bool encoded = soup_message_headers_get_one(fields, "Content-Encoding") != NULL;
  if (encoded && soup_message_headers_get_one(w->fields, "Accept-Encoding")) return HTTP_PROTOCOL;
  // libsoup silently drops invalid field names. A nonempty HTTP/1 field
  // section that yielded no fields cannot be treated as a valid empty one.
  bool any = false;
  g_autoptr(GString) head = g_string_new(NULL);
  SoupMessageHeadersIter it;
  const char *key, *value;
  soup_message_headers_iter_init(&it, fields);
  while (soup_message_headers_iter_next(&it, &key, &value)) {
    any = true;
    if (!g_ascii_strcasecmp(key, "Set-Cookie")) continue;
    size_t cost = strlen(key) + strlen(value) + 4;
    if (cost > (size_t)s->head_limit) return HTTP_LIMIT;
    s->head_limit -= cost;
    if (strpbrk(key, " \t\r\n:") || strpbrk(value, "\r\n")) return HTTP_PROTOCOL;
    g_string_append_printf(head, "%s:%s\n", key, value);
  }
  if (!any && soup_message_get_http_version(w->message) < SOUP_HTTP_2_0) {
    SoupMessageMetrics *metrics = soup_message_get_metrics(w->message);
    const char *reason = soup_message_get_reason_phrase(w->message);
    if (soup_message_metrics_get_response_header_bytes_received(metrics) >
        17 + (reason ? strlen(reason) : 0)) return HTTP_PROTOCOL;
  }
  int64_t size = soup_message_headers_get_encoding(fields) == SOUP_ENCODING_CONTENT_LENGTH ?
      soup_message_headers_get_content_length(fields) : -1;
  s->due = http_now() + s->idle;
  if (nb_is_redirect(status) && s->hops != HTTP_MANUAL) {
    if (s->limit >= 0 && size > 0) {
      if (size > s->limit) return HTTP_LIMIT;
      s->limit -= size;
    }
    return follow(w, soup_message_headers_get_one(fields, "Location"), status);
  }
  if (!encoded && status != 304) s->expected = size;
  if (s->limit >= 0 && s->expected > s->limit) return HTTP_LIMIT;
  s->status = status;
  s->header_size = head->len;
  s->headers = (uint8_t *)g_string_free(g_steal_pointer(&head), FALSE);
  http_ready(s);
  receive(w);
  return 0;
}

static void sent(GObject *session, GAsyncResult *res, gpointer data) {
  Job *w = data;
  NbHttpSlot *s = w->slot;
  GError *error = NULL;
  w->stream = soup_session_send_finish(SOUP_SESSION(session), res, &error);
  w->pending = false;
  int code = http_timeout(s, http_now());
  if (!code && !nb_up_same(w->source)) code = HTTP_INVALID;
  if (!code && error) code = failure(error);
  g_clear_error(&error);
  if (code || s->end || s->cancelled) return finish(w, code);
  http_stop_source(s);
  code = headers(w);
  if (code) finish(w, code);
}

static void wrote(SoupMessage *message, guint size, gpointer data) {
  (void)message;
  NbHttpSlot *s = ((Job *)data)->slot;
  s->uploaded += size;
  s->progress = true;
  s->due = http_now() + s->idle;
  http_ready(s);
}

static gboolean proxy_login(SoupMessage *message, SoupAuth *auth, gboolean retry, gpointer data) {
  Job *w = data;
  NbProxy *p = &w->slot->port->proxy;
  if (retry || !soup_auth_is_for_proxy(auth)) return FALSE;
  if (w->source && w->source->once && w->length) {
    http_end(w->slot, HTTP_REDIRECT);
    return FALSE;
  }
  soup_auth_authenticate(auth, p->user, p->password);
  (void)message;
  return TRUE;
}

// libsoup clears the body when authentication restarts a request.
static void set_body(SoupMessage *message, gpointer data) {
  Job *w = data;
  NbHttpSlot *s = w->slot;
  if (w->reader && w->source->once) http_end(s, HTTP_REDIRECT);
  if (w->length > s->upload_left) http_end(s, HTTP_LIMIT);
  if (s->end || s->cancelled) { g_cancellable_cancel(w->cancel); return; }
  g_clear_object(&w->reader);
  if (w->length && w->source) {
    NbReader *reader = w->reader = g_object_new(nb_reader_get_type(), NULL);
    reader->slot = s;
    if (w->source->generated) {
      http_begin_source(s, w->length);
      soup_message_headers_set_expectations(soup_message_get_request_headers(message), SOUP_EXPECTATION_CONTINUE);
    }
    reader->source = w->source;
    soup_message_set_request_body(message, NULL, G_INPUT_STREAM(reader), w->length);
  } else if (w->length) soup_message_set_request_body_from_bytes(message, NULL, w->payload);
  if (w->length > 0) s->upload_left -= w->length;
}

static void send_request(Job *w, SoupMessage *message) {
  NbHttpSlot *s = w->slot;
  w->message = message;
  g_signal_connect(message, "wrote-body-data", G_CALLBACK(wrote), w);
  soup_message_add_flags(message, SOUP_MESSAGE_NO_REDIRECT | SOUP_MESSAGE_COLLECT_METRICS);
  SoupMessageHeaders *dest = soup_message_get_request_headers(message);
  SoupMessageHeadersIter it;
  const char *key, *value;
  soup_message_headers_iter_init(&it, w->fields);
  while (soup_message_headers_iter_next(&it, &key, &value))
    soup_message_headers_append(dest, key, value);
  if (w->length) {
    g_signal_connect(message, "restarted", G_CALLBACK(set_body), w);
    set_body(message, w);
  }
  w->pending = true;
  NbHttpPort *port = s->port;
  bool direct = nb_direct(&port->proxy, g_uri_get_host(soup_message_get_uri(message)));
  if (!direct && port->proxy.mode == 'H' && *port->proxy.user)
    g_signal_connect(message, "authenticate", G_CALLBACK(proxy_login), w);
  soup_session_send_async(direct && port->direct ? port->direct : port->session, message, G_PRIORITY_DEFAULT, w->cancel, sent, w);
}

static SoupSession *client(GProxyResolver *resolver, bool authenticate) {
  SoupSession *session = soup_session_new();
  soup_session_set_timeout(session, 0);
  if (!authenticate) soup_session_remove_feature_by_type(session, SOUP_TYPE_AUTH_MANAGER);
  if (resolver) soup_session_set_proxy_resolver(session, resolver);
  return session;
}

int64_t nb_http_client(const uint8_t *bytes, int size) {
  NbHttpPort *p = calloc(1, sizeof(*p));
  if (!p) return 0;
  p->refs = 1;
  NbProxy *proxy = &p->proxy;
  if (!nb_proxy_init(proxy, bytes, size)) { free(p); return 0; }
  g_autoptr(GProxyResolver) direct = g_simple_proxy_resolver_new(NULL, NULL);
  if (!proxy->host) p->session = client(proxy->mode ? direct : NULL, false);
  else {
    bool socks = proxy->mode == 'S';
    bool login = socks && *proxy->user;
    g_autofree char *address = g_uri_join_with_user(G_URI_FLAGS_NONE, socks ? "socks5" : "http",
        login ? proxy->user : NULL, login ? proxy->password : NULL, NULL,
        proxy->host, atoi(proxy->port), "", NULL, NULL);
    g_autoptr(GProxyResolver) resolver = g_simple_proxy_resolver_new(address, NULL);
    p->session = client(resolver, !socks && *proxy->user);
    if (*proxy->bypass) p->direct = client(direct, false);
  }
  return (int64_t)(uintptr_t)p;
}

int64_t nb_http_start(int64_t handle, const uint8_t *text, int32_t size, const uint8_t *body,
                      int32_t length, int32_t limit, int32_t head_limit, int32_t idle,
                      int32_t total, int32_t redirects, int32_t upload) {
  NbHttpSlot *s = http_slot((NbHttpPort *)(uintptr_t)handle, limit, head_limit, idle, total);
  if (!s) return 0;
  Job *w = s->work = g_new0(Job, 1);
  w->slot = s;
  w->cancel = g_cancellable_new();
  w->fields = soup_message_headers_new(SOUP_MESSAGE_HEADERS_REQUEST);
  w->payload = g_bytes_new(body, abs(length));
  g_autofree char *wire = g_strndup((const char *)text, size);
  g_auto(GStrv) lines = g_strsplit(wire, "\n", -1);
  g_autoptr(GUri) uri = lines[0] && lines[1] ? g_uri_parse(lines[1], SOUP_HTTP_URI_FLAGS, NULL) : NULL;
  int error = valid(uri) ? 0 : HTTP_INVALID;
  for (int i = 2; !error && lines[i] && *lines[i]; i++) {
    char *colon = strchr(lines[i], ':');
    if (!colon) { error = HTTP_INVALID; break; }
    *colon = 0;
    soup_message_headers_append(w->fields, lines[i], colon + 1);
  }
  if (!error && length < 0) {
    error = nb_up_open(&w->source, g_bytes_get_data(w->payload, NULL), -length, upload);
    if (!error && w->source->delimiter[0]) {
      g_autofree char *type = g_strconcat("multipart/form-data; boundary=", w->source->delimiter + 2, NULL);
      soup_message_headers_replace(w->fields, "Content-Type", type);
    }
  }
  if (error) finish(w, error);
  else {
    s->hops = redirects;
    s->upload_left = upload;
    s->upload_total = w->length = w->source ? w->source->length : length;
    schedule(w);
    send_request(w, soup_message_new_from_uri(lines[0], uri));
  }
  return (int64_t)(uintptr_t)s;
}
