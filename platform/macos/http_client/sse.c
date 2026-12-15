#include <moonbit.h>
#include <curl/curl.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Server-sent events over libcurl, under http.c's thread contract: only the UI
// thread touches MoonBit memory, the background GCD thread only ever touches
// this C heap. The handle and the background task each own one reference, so
// disconnecting never waits for a socket.
//
// Lines are split on \n and one trailing \r is dropped, with a CR that ends a
// chunk remembered so the \n opening the next chunk is swallowed. Bytes stay
// raw until MoonBit decodes a whole field, so a multi-byte character can never
// be cut in half.

#define SSE_SLOTS 64
#define SSE_EVENT_MAX (64 * 1024)
#define SSE_REASON_MAX 128

enum { SSE_IDLE = 0, SSE_CONNECTING = 1, SSE_OPEN = 2, SSE_CLOSED = 3 };

// A field value is absent while bytes is NULL; an empty value still allocates.
typedef struct {
  char *bytes;
  int32_t size;
} Field;

typedef struct {
  Field id, name, data;
} Event;

typedef struct {
  atomic_int refs, cancelled, state, overflowed;
  pthread_mutex_t lock;
  Event *queue[SSE_SLOTS];
  int head, count;
  // Written once by the background thread before it stores SSE_CLOSED, which
  // is the only state under which the UI thread reads it.
  char reason[SSE_REASON_MAX];
  // Parser state, reached from the background thread alone.
  unsigned char line[SSE_EVENT_MAX];
  int32_t line_size, frame_size;
  int after_cr, skipping, has_data;
  Field id, name;
  char *data;
  int32_t data_size, data_cap;
  char *request;
  char url[];
} Stream;

static atomic_int sse_live;

static void field_clear(Field *field) {
  free(field->bytes);
  field->bytes = NULL;
  field->size = 0;
}

static void event_free(Event *event) {
  field_clear(&event->id);
  field_clear(&event->name);
  field_clear(&event->data);
  free(event);
}

static void stream_destroy(Stream *s) {
  for (int i = 0; i < s->count; i++) event_free(s->queue[(s->head + i) % SSE_SLOTS]);
  field_clear(&s->id);
  field_clear(&s->name);
  free(s->data);
  pthread_mutex_destroy(&s->lock);
  atomic_fetch_sub(&sse_live, 1);
  free(s);
}

static void stream_drop(Stream *s) {
  if (atomic_fetch_sub(&s->refs, 1) == 1) stream_destroy(s);
}

// Give up on the frame being parsed and wait for its blank line. Buffers are
// released at once so a hostile stream cannot hold 64 KiB per dropped frame.
static void overflow(Stream *s) {
  atomic_store(&s->overflowed, 1);
  s->skipping = 1;
  s->has_data = 0;
  s->frame_size = 0;
  s->line_size = 0;
  field_clear(&s->id);
  field_clear(&s->name);
  free(s->data);
  s->data = NULL;
  s->data_size = 0;
  s->data_cap = 0;
}

static void set_field(Stream *s, Field *field, const unsigned char *value, int32_t size) {
  char *copy = malloc((size_t)size + 1);
  if (!copy) {
    overflow(s);
    return;
  }
  memcpy(copy, value, (size_t)size);
  copy[size] = 0;
  s->frame_size -= field->size;
  free(field->bytes);
  field->bytes = copy;
  field->size = size;
  s->frame_size += size;
  if (s->frame_size > SSE_EVENT_MAX) overflow(s);
}

// Each data field contributes its value and a newline; the last newline is
// dropped when the frame is dispatched.
static void append_data(Stream *s, const unsigned char *value, int32_t size) {
  if (s->frame_size > SSE_EVENT_MAX - size - 1) {
    overflow(s);
    return;
  }
  if (s->data_size + size + 1 > s->data_cap) {
    int32_t want = s->data_size + size + 1;
    int32_t cap = s->data_cap ? s->data_cap : 256;
    while (cap < want) cap *= 2;
    char *grown = realloc(s->data, (size_t)cap);
    if (!grown) {
      overflow(s);
      return;
    }
    s->data = grown;
    s->data_cap = cap;
  }
  memcpy(s->data + s->data_size, value, (size_t)size);
  s->data_size += size;
  s->data[s->data_size++] = '\n';
  s->frame_size += size + 1;
  s->has_data = 1;
}

static void reset_frame(Stream *s) {
  field_clear(&s->id);
  field_clear(&s->name);
  s->data_size = 0;
  s->has_data = 0;
  s->frame_size = 0;
  s->skipping = 0;
}

// A frame reaches the queue only once its blank line arrives and it carried at
// least one data field. A full queue drops the newest frame and raises the
// overflow flag, which makes the UI resynchronise instead of trusting the gap.
static void dispatch_frame(Stream *s) {
  if (s->skipping || !s->has_data) {
    reset_frame(s);
    return;
  }
  Event *event = calloc(1, sizeof(*event));
  char *data = malloc((size_t)s->data_size);
  if (!event || !data) {
    free(event);
    free(data);
    atomic_store(&s->overflowed, 1);
    reset_frame(s);
    return;
  }
  memcpy(data, s->data, (size_t)s->data_size);
  event->data.bytes = data;
  event->data.size = s->data_size - 1;
  event->id = s->id;
  event->name = s->name;
  s->id.bytes = NULL;
  s->id.size = 0;
  s->name.bytes = NULL;
  s->name.size = 0;
  int queued = 0;
  pthread_mutex_lock(&s->lock);
  if (s->count < SSE_SLOTS) {
    s->queue[(s->head + s->count) % SSE_SLOTS] = event;
    s->count++;
    queued = 1;
  }
  pthread_mutex_unlock(&s->lock);
  if (!queued) {
    event_free(event);
    atomic_store(&s->overflowed, 1);
  }
  reset_frame(s);
}

static void feed_line(Stream *s, const unsigned char *line, int32_t size) {
  if (size == 0) {
    dispatch_frame(s);
    return;
  }
  if (s->skipping || line[0] == ':') return;
  int32_t colon = -1;
  for (int32_t i = 0; i < size; i++) {
    if (line[i] == ':') {
      colon = i;
      break;
    }
  }
  // A line without a colon names a field whose value is empty.
  int32_t name_size = colon < 0 ? size : colon;
  const unsigned char *value = line + size;
  int32_t value_size = 0;
  if (colon >= 0) {
    value = line + colon + 1;
    value_size = size - colon - 1;
    if (value_size > 0 && value[0] == ' ') {
      value++;
      value_size--;
    }
  }
  if (name_size == 2 && memcmp(line, "id", 2) == 0) {
    for (int32_t i = 0; i < value_size; i++) {
      if (value[i] == 0) return;  // The spec ignores an id holding NUL.
    }
    set_field(s, &s->id, value, value_size);
  } else if (name_size == 5 && memcmp(line, "event", 5) == 0) {
    set_field(s, &s->name, value, value_size);
  } else if (name_size == 4 && memcmp(line, "data", 4) == 0) {
    append_data(s, value, value_size);
  }
  // retry and unknown fields carry no meaning here.
}

static size_t sse_consume(char *bytes, size_t size, size_t count, void *data) {
  Stream *s = data;
  size_t total = size * count;
  if (atomic_load(&s->cancelled)) return 0;
  for (size_t i = 0; i < total; i++) {
    unsigned char byte = (unsigned char)bytes[i];
    if (s->after_cr) {
      s->after_cr = 0;
      if (byte == '\n') continue;
    }
    if (byte == '\r' || byte == '\n') {
      s->after_cr = byte == '\r';
      feed_line(s, s->line, s->line_size);
      s->line_size = 0;
      continue;
    }
    if (s->skipping) {
      s->line_size = 1;  // Only emptiness still matters while skipping.
      continue;
    }
    if (s->line_size == SSE_EVENT_MAX) {
      overflow(s);
      s->line_size = 1;
      continue;
    }
    s->line[s->line_size++] = byte;
  }
  return total;
}

static size_t sse_head(char *bytes, size_t size, size_t count, void *data) {
  Stream *s = data;
  size_t total = size * count;
  if (atomic_load(&s->cancelled)) return 0;
  if (total < 5 || memcmp(bytes, "HTTP/", 5) != 0) return total;
  size_t i = 5;
  while (i < total && bytes[i] != ' ' && bytes[i] != '\t') i++;
  while (i < total && (bytes[i] == ' ' || bytes[i] == '\t')) i++;
  int code = 0, digits = 0;
  while (i < total && bytes[i] >= '0' && bytes[i] <= '9' && digits < 3) {
    code = code * 10 + (bytes[i++] - '0');
    digits++;
  }
  if (digits < 3 || (code >= 100 && code < 200)) return total;
  if (code == 200) {
    atomic_store(&s->state, SSE_OPEN);
    return total;
  }
  // Abort before a body arrives so the desktop can tell a revoked token from a
  // flaky network. run() turns this into Closed("HTTP <code>").
  snprintf(s->reason, sizeof(s->reason), "HTTP %d", code);
  atomic_store(&s->cancelled, 1);
  return 0;
}

static int sse_progress(void *data, curl_off_t a, curl_off_t b, curl_off_t c, curl_off_t d) {
  (void)a; (void)b; (void)c; (void)d;
  return atomic_load(&((Stream *)data)->cancelled);
}

static void sse_run(void *data) {
  Stream *s = data;
  CURL *curl = atomic_load(&s->cancelled) ? NULL : curl_easy_init();
  struct curl_slist *headers = NULL;
  if (curl) {
    curl_easy_setopt(curl, CURLOPT_URL, s->url);
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
    curl_easy_setopt(curl, CURLOPT_DISALLOW_USERNAME_IN_URL, 1L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    // No total deadline: the stream is meant to stay open. A half-open TCP
    // connection still surfaces within 45s of the last heartbeat byte.
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 0L);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, 10L);
    curl_easy_setopt(curl, CURLOPT_LOW_SPEED_LIMIT, 1L);
    curl_easy_setopt(curl, CURLOPT_LOW_SPEED_TIME, 45L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, sse_consume);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, s);
    curl_easy_setopt(curl, CURLOPT_HEADERFUNCTION, sse_head);
    curl_easy_setopt(curl, CURLOPT_HEADERDATA, s);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, sse_progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, s);
    // Without this the idle stream would ignore cancellation until a heartbeat.
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    char *rest = s->request;
    while (*rest) {
      char *end = strchr(rest, '\n');
      if (end) *end = 0;
      struct curl_slist *more = curl_slist_append(headers, rest);
      if (!more) goto cleanup;
      headers = more;
      if (!end) break;
      rest = end + 1;
    }
    if (curl_easy_setopt(curl, CURLOPT_HTTPHEADER, headers) != CURLE_OK) goto cleanup;
    CURLcode result = curl_easy_perform(curl);
    if (s->reason[0] == 0)
      snprintf(s->reason, sizeof(s->reason), "%s",
               result == CURLE_OK ? "EOF" : curl_easy_strerror(result));
cleanup:
    curl_easy_cleanup(curl);
    curl_slist_free_all(headers);
  }
  if (s->reason[0] == 0)
    snprintf(s->reason, sizeof(s->reason), "%s",
             atomic_load(&s->cancelled) ? "Cancelled" : "Could not start stream.");
  atomic_store(&s->state, SSE_CLOSED);
  stream_drop(s);
}

MOONBIT_FFI_EXPORT int64_t nb_sse_start(moonbit_bytes_t url, moonbit_bytes_t headers) {
  static int ready;
  if (!ready) {
    if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) return 0;
    ready = 1;
  }
  size_t n = Moonbit_array_length(url), h = Moonbit_array_length(headers);
  Stream *s = calloc(1, sizeof(*s) + n + h + 2);
  if (!s) return 0;
  memcpy(s->url, url, n);
  s->request = s->url + n + 1;
  memcpy(s->request, headers, h);
  if (pthread_mutex_init(&s->lock, NULL) != 0) {
    free(s);
    return 0;
  }
  atomic_init(&s->refs, 2);
  atomic_init(&s->cancelled, 0);
  atomic_init(&s->state, SSE_CONNECTING);
  atomic_init(&s->overflowed, 0);
  // Counted before the task can start, so the count never dips below zero.
  atomic_fetch_add(&sse_live, 1);
  dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), s, sse_run);
  return (int64_t)(intptr_t)s;
}

MOONBIT_FFI_EXPORT int32_t nb_sse_state(int64_t handle) {
  return atomic_load(&((Stream *)(intptr_t)handle)->state);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_sse_reason(int64_t handle) {
  Stream *s = (Stream *)(intptr_t)handle;
  int32_t size = (int32_t)strnlen(s->reason, sizeof(s->reason));
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(size);
  memcpy(bytes, s->reason, (size_t)size);
  return bytes;
}

MOONBIT_FFI_EXPORT int32_t nb_sse_take_overflowed(int64_t handle) {
  return atomic_exchange(&((Stream *)(intptr_t)handle)->overflowed, 0);
}

// Hands the oldest queued event to the caller, which owns it until it calls
// nb_sse_event_free. Returns 0 when the queue is empty.
MOONBIT_FFI_EXPORT int64_t nb_sse_pop(int64_t handle) {
  Stream *s = (Stream *)(intptr_t)handle;
  Event *event = NULL;
  pthread_mutex_lock(&s->lock);
  if (s->count > 0) {
    event = s->queue[s->head];
    s->head = (s->head + 1) % SSE_SLOTS;
    s->count--;
  }
  pthread_mutex_unlock(&s->lock);
  return (int64_t)(intptr_t)event;
}

MOONBIT_FFI_EXPORT int32_t nb_sse_event_has_id(int64_t event) {
  return ((Event *)(intptr_t)event)->id.bytes != NULL;
}

MOONBIT_FFI_EXPORT int32_t nb_sse_event_has_name(int64_t event) {
  return ((Event *)(intptr_t)event)->name.bytes != NULL;
}

static moonbit_bytes_t field_bytes(Field *field) {
  moonbit_bytes_t bytes = moonbit_make_bytes_raw(field->size);
  if (field->bytes) memcpy(bytes, field->bytes, (size_t)field->size);
  return bytes;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_sse_event_id(int64_t event) {
  return field_bytes(&((Event *)(intptr_t)event)->id);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_sse_event_name(int64_t event) {
  return field_bytes(&((Event *)(intptr_t)event)->name);
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_sse_event_data(int64_t event) {
  return field_bytes(&((Event *)(intptr_t)event)->data);
}

MOONBIT_FFI_EXPORT void nb_sse_event_free(int64_t event) {
  event_free((Event *)(intptr_t)event);
}

MOONBIT_FFI_EXPORT void nb_sse_release(int64_t handle) {
  Stream *s = (Stream *)(intptr_t)handle;
  atomic_store(&s->cancelled, 1);
  stream_drop(s);
}

// Live streams, for leak checks. Deliberately unwrapped in sse.mbt so the
// package interface stays free of test scaffolding; a test in the same link
// unit declares its own extern.
MOONBIT_FFI_EXPORT int32_t nb_sse_live_count(void) {
  return atomic_load(&sse_live);
}
