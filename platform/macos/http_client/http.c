#include <moonbit.h>
#include <curl/curl.h>
#include <dispatch/dispatch.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

// Only the UI thread touches MoonBit memory. The queue and the slot each
// own one reference, so closing a window never waits for DNS or a socket.
typedef struct {
  atomic_int refs, cancelled, status;
  int elapsed;
  size_t used;
  unsigned char body[256 * 1024];
  char *method, *headers, *payload;
  size_t payload_size;
  char url[];
} Request;

static void drop(Request *r) {
  if (atomic_fetch_sub(&r->refs, 1) == 1) free(r);
}

static int progress(void *data, curl_off_t a, curl_off_t b, curl_off_t c, curl_off_t d) {
  (void)a; (void)b; (void)c; (void)d;
  return atomic_load(&((Request *)data)->cancelled);
}

static size_t append(char *bytes, size_t size, size_t count, void *data) {
  Request *r = data;
  if (atomic_load(&r->cancelled) || (size && count > (sizeof(r->body) - r->used) / size))
    return 0;
  memcpy(r->body + r->used, bytes, size * count);
  r->used += size * count;
  return size * count;
}

static void run(void *data) {
  Request *r = data;
  CURL *curl = atomic_load(&r->cancelled) ? NULL : curl_easy_init();
  int status = -1;
  if (curl) {
    curl_easy_setopt(curl, CURLOPT_URL, r->url);
    curl_easy_setopt(curl, CURLOPT_PROTOCOLS_STR, "http,https");
    curl_easy_setopt(curl, CURLOPT_DISALLOW_USERNAME_IN_URL, 1L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 15L);
    curl_easy_setopt(curl, CURLOPT_NOSIGNAL, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, append);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, r);
    curl_easy_setopt(curl, CURLOPT_XFERINFOFUNCTION, progress);
    curl_easy_setopt(curl, CURLOPT_XFERINFODATA, r);
    curl_easy_setopt(curl, CURLOPT_NOPROGRESS, 0L);
    struct curl_slist *headers = NULL;
    char *rest = r->headers;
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
    if (strcmp(r->method, "GET") != 0 &&
        curl_easy_setopt(curl, CURLOPT_CUSTOMREQUEST, r->method) != CURLE_OK)
      goto cleanup;
    if ((strcmp(r->method, "POST") == 0 || strcmp(r->method, "PUT") == 0 ||
         strcmp(r->method, "PATCH") == 0) &&
        (curl_easy_setopt(curl, CURLOPT_POSTFIELDSIZE, (long)r->payload_size) != CURLE_OK ||
         curl_easy_setopt(curl, CURLOPT_POSTFIELDS, r->payload) != CURLE_OK))
      goto cleanup;
    CURLcode result = curl_easy_perform(curl);
    if (result == CURLE_OK) {
      long code = 0;
      double seconds = 0;
      curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &code);
      curl_easy_getinfo(curl, CURLINFO_TOTAL_TIME, &seconds);
      r->elapsed = (int)(seconds * 1000 + 0.5);
      status = code ? (int)code : -1;
    } else if (result == CURLE_OPERATION_TIMEDOUT) {
      status = -2;
    } else if (result == CURLE_WRITE_ERROR) {
      status = -3;
    }
cleanup:
    curl_easy_cleanup(curl);
    curl_slist_free_all(headers);
  }
  atomic_store(&r->status, status);
  drop(r);
}

MOONBIT_FFI_EXPORT int64_t nb_http_start(moonbit_bytes_t method, moonbit_bytes_t url,
                                       moonbit_bytes_t headers, moonbit_bytes_t payload) {
  static int ready;
  if (!ready) {
    if (curl_global_init(CURL_GLOBAL_DEFAULT) != CURLE_OK) return 0;
    ready = 1;
  }
  size_t m = Moonbit_array_length(method), n = Moonbit_array_length(url);
  size_t h = Moonbit_array_length(headers), b = Moonbit_array_length(payload);
  Request *r = calloc(1, sizeof(*r) + m + n + h + b + 4);
  if (!r) return 0;
  memcpy(r->url, url, n);
  r->method = r->url + n + 1;
  memcpy(r->method, method, m);
  r->headers = r->method + m + 1;
  memcpy(r->headers, headers, h);
  r->payload = r->headers + h + 1;
  memcpy(r->payload, payload, b);
  r->payload_size = b;
  atomic_init(&r->refs, 2);
  atomic_init(&r->cancelled, 0);
  atomic_init(&r->status, 0);
  dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), r, run);
  return (int64_t)(intptr_t)r;
}

MOONBIT_FFI_EXPORT int32_t nb_http_status(int64_t handle) {
  return atomic_load(&((Request *)(intptr_t)handle)->status);
}

MOONBIT_FFI_EXPORT int32_t nb_http_elapsed(int64_t handle) {
  return ((Request *)(intptr_t)handle)->elapsed;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_http_body(int64_t handle) {
  Request *r = (Request *)(intptr_t)handle;
  moonbit_bytes_t bytes = moonbit_make_bytes_raw((int32_t)r->used);
  memcpy(bytes, r->body, r->used);
  return bytes;
}

MOONBIT_FFI_EXPORT void nb_http_release(int64_t handle) {
  Request *r = (Request *)(intptr_t)handle;
  atomic_store(&r->cancelled, 1);
  drop(r);
}
