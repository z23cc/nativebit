#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
int64_t nb_http_new(void);
void nb_http_arm(int64_t handle, int64_t queue, int32_t ticket);
int64_t nb_http_start(int64_t handle, const uint8_t *text, int32_t size,
                      const uint8_t *body, int32_t length, int32_t limit,
                      int32_t head_limit, int32_t idle, int32_t total, int32_t redirects, int32_t upload);
int32_t nb_http_take(int64_t handle, int64_t *info);
void nb_http_copy(int64_t handle, uint8_t *out);
void nb_http_ack(int64_t handle);
void nb_http_cancel(int64_t handle);
void nb_http_close(int64_t handle);
#ifdef __cplusplus
}
#endif

#include <stdbool.h>
#include <string.h>
#ifdef _WIN32
#define NB_ICMP _stricmp
#else
#include <strings.h>
#define NB_ICMP strcasecmp
#endif
enum {
  HTTP_CHUNK = 1, HTTP_DONE = 2, HTTP_PROGRESS = 3,
  HTTP_IDLE = -1, HTTP_TOTAL = -2, HTTP_LIMIT = -3, HTTP_REDIRECT = -4,
  HTTP_NETWORK = -5, HTTP_TLS = -6, HTTP_PROTOCOL = -7, HTTP_INVALID = -8,
  HTTP_WINDOW = 1024 * 1024, HTTP_BLOCK = HTTP_WINDOW / 4,
  HTTP_MAX = 64 * HTTP_WINDOW
};

enum { HTTP_MANUAL = -1 }; // Stop before URL resolution or request replay.
enum { HTTP_GET = 1, HTTP_CROSS = 2, HTTP_FOLLOW = 4 };
static inline bool nb_is_redirect(int code) {
  return code == 301 || code == 302 || code == 303 || code == 307 || code == 308;
}

// The host resolves Location with its URL parser. A changed origin can
// receive only a bodyless GET and Accept, never caller-defined credentials.
static inline int nb_redirect(int status, int hops, bool secure, bool next_secure,
                              bool same, const char *method, int length, int remaining) {
  if (hops <= 0 || (secure && !next_secure) || !nb_is_redirect(status)) return HTTP_REDIRECT;
  bool get = status == 303 || ((status == 301 || status == 302) && !strcmp(method,"POST"));
  if (!same && !get && strcmp(method,"GET")) return HTTP_REDIRECT;
  if (!get && length > remaining) return HTTP_LIMIT;
  return (get ? HTTP_GET : 0) | (same ? 0 : HTTP_CROSS);
}

static inline bool nb_keep_header(int action, const char *name) {
  if (action & HTTP_CROSS) return !NB_ICMP(name,"Accept");
  return !(action & HTTP_GET) || (NB_ICMP(name,"Content-Type") && NB_ICMP(name,"Content-Encoding") &&
      NB_ICMP(name,"Content-Language") && NB_ICMP(name,"Content-Location"));
}
#undef NB_ICMP

#ifdef NB_HTTP_IMPLEMENTATION
#include <stdlib.h>
#include "nb_services.h"

// Included once by the HTTP adapter in the host archive. All worker events
// and the UI's acknowledgement share a lock. No OS call that can wait for a
// callback runs under it. The UI and the worker own independent references.
#ifdef _WIN32
#include <windows.h>
typedef SRWLOCK NbHttpLock;
#define HTTP_LOCK(p) AcquireSRWLockExclusive(&(p)->lock)
#define HTTP_UNLOCK(p) ReleaseSRWLockExclusive(&(p)->lock)
static int64_t http_now(void) { return (int64_t)GetTickCount64(); }
#elif defined(__linux__)
// Linux delivers all slot events on the UI's GLib main context.
typedef char NbHttpLock;
#define HTTP_LOCK(p) ((void)0)
#define HTTP_UNLOCK(p) ((void)0)
static int64_t http_now(void) { return g_get_monotonic_time() / 1000; }
#else
#include <os/lock.h>
#include <time.h>
typedef os_unfair_lock NbHttpLock;
#define HTTP_LOCK(p) os_unfair_lock_lock(&(p)->lock)
#define HTTP_UNLOCK(p) os_unfair_lock_unlock(&(p)->lock)
static int64_t http_now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1000000; }
#endif

typedef struct {
  NbHttpLock lock;
  int refs;
  int64_t queue;
  int32_t ticket;
  bool pending;
  void *session;
} NbHttpPort;

typedef struct NbHttpBlock {
  struct NbHttpBlock *next;
  void *owner;
  size_t offset, length;
} NbHttpBlock;

static void http_drop_block(void *owner);
static void http_copy_block(void *owner, size_t offset, size_t size, uint8_t *out);

typedef struct {
  NbHttpPort *port;
  void *work;
  int refs, status, end, head_limit, idle, held, offered, hops, upload_left;
  int64_t due, deadline, limit, uploaded, downloaded, expected, upload_total;
  bool paused, cancelled, progress, reported, notified;
  uint8_t *headers;
  NbHttpBlock *first, *last;
  size_t header_size, count;
} NbHttpSlot;

// These hooks only enqueue work. The worker owns its slot through completion.
static void http_control(NbHttpSlot *s, bool cancel);
static void http_session_close(void *session);

static void http_notify(NbHttpPort *p) {
  if (p->ticket) {
    nb_services_done(p->queue, p->ticket, 0);
    p->ticket = 0;
  }
}

static void http_ready(NbHttpSlot *s) {
  if (!s->cancelled && !s->held && !s->notified) {
    s->notified = true;
    if (s->port->ticket) http_notify(s->port);
    else s->port->pending = true;
  }
}

// ticket 0 returns a held seat when the final request retires.
void nb_http_arm(int64_t handle, int64_t queue, int32_t ticket) {
  NbHttpPort *p = (NbHttpPort *)(uintptr_t)handle;
  HTTP_LOCK(p);
  if (ticket) {
    nb_services_hold(queue);
    p->queue = queue;
    p->ticket = ticket;
    if (p->pending) http_notify(p);
  } else http_notify(p);
  p->pending = false;
  HTTP_UNLOCK(p);
}

void nb_http_close(int64_t handle) {
  NbHttpPort *p = (NbHttpPort *)(uintptr_t)handle;
  http_session_close(p->session);
  HTTP_LOCK(p);
  http_notify(p);
  bool last = !--p->refs;
  HTTP_UNLOCK(p);
  if (last) free(p);
}

static NbHttpSlot *http_slot(NbHttpPort *p, int32_t limit, int32_t head_limit, int32_t idle, int32_t total) {
  NbHttpSlot *s = (NbHttpSlot *)calloc(1, sizeof(*s));
  if (!s) return NULL;
  HTTP_LOCK(p);
  ++p->refs;
  HTTP_UNLOCK(p);
  s->refs = 2;
  s->port = p;
  s->limit = limit;
  s->expected = -1;
  s->head_limit = head_limit;
  s->idle = idle;
  s->due = http_now() + idle;
  s->deadline = total ? http_now() + total : INT64_MAX;
  return s;
}

static void http_shift(NbHttpSlot *s) {
  NbHttpBlock *b = s->first;
  s->first = b->next;
  if (!s->first) s->last = NULL;
  http_drop_block(b->owner);
  free(b);
}

static void http_release(NbHttpSlot *s) {
  NbHttpPort *p = s->port;
  HTTP_LOCK(p);
  bool last = !--s->refs;
  bool free_port = last && !--p->refs;
  HTTP_UNLOCK(p);
  if (last) {
    free(s->headers);
    while (s->first) http_shift(s);
    free(s);
  }
  if (free_port) free(p);
}

static void http_end(NbHttpSlot *s, int code) {
  if (s->end || s->cancelled) return;
  s->end = code;
  http_ready(s);
}

static int http_timeout(NbHttpSlot *s, int64_t now) {
  if (!s->paused && now >= s->due && s->due < s->deadline) return HTTP_IDLE;
  return now >= s->deadline ? HTTP_TOTAL : 0;
}

// Take ownership even on failure. Retain the OS buffer, never duplicate
// read-ahead. The UI copies a bounded slice only after it has credit.
static void http_append(NbHttpSlot *s, void *owner, size_t length) {
  size_t n = HTTP_MAX - s->count;
  if (s->limit >= 0 && s->limit - s->downloaded < (int64_t)n)
    n = (size_t)(s->limit - s->downloaded);
  if (length < n) n = length;
  NbHttpBlock *block = n ? (NbHttpBlock *)calloc(1, sizeof(*block)) : NULL;
  if (block) {
    block->owner = owner;
    block->length = n;
    if (s->last) s->last->next = block;
    else s->first = block;
    s->last = block;
    s->count += n;
    s->downloaded += n;
    s->due = http_now() + s->idle;
    s->progress = true;
    http_ready(s);
  } else {
    http_drop_block(owner);
    n = 0;
  }
  if (n < length) http_end(s, HTTP_LIMIT);
  if (!s->end && !s->paused && s->count >= HTTP_WINDOW) {
    s->paused = true;
    http_control(s, false);
  }
}

void nb_http_cancel(int64_t handle) {
  NbHttpSlot *s = (NbHttpSlot *)(uintptr_t)handle;
  HTTP_LOCK(s->port);
  s->cancelled = true;
  http_control(s, true);
  HTTP_UNLOCK(s->port);
  http_release(s);
}

int32_t nb_http_take(int64_t handle, int64_t *info) {
  NbHttpSlot *s = (NbHttpSlot *)(uintptr_t)handle;
  HTTP_LOCK(s->port);
  int code = 0;
  s->notified = false;
  if (!s->held) {
    if (s->status) {
      code = s->held = s->status;
      info[0] = s->header_size;
    } else if (s->count && (!s->progress || s->reported)) {
      s->reported = false;
      code = s->held = HTTP_CHUNK;
      s->offered = s->count > HTTP_BLOCK ? HTTP_BLOCK : (int)s->count;
      info[0] = s->offered;
    } else if (s->progress) {
      code = HTTP_PROGRESS;
      info[0] = s->uploaded;
      info[1] = s->downloaded;
      info[2] = s->expected;
      info[3] = s->upload_total;
      s->progress = false;
      s->reported = true;
    } else if (s->end) code = s->held = s->end;
  }
  HTTP_UNLOCK(s->port);
  return code;
}

void nb_http_copy(int64_t handle, uint8_t *out) {
  NbHttpSlot *s = (NbHttpSlot *)(uintptr_t)handle;
  HTTP_LOCK(s->port);
  if (s->held == HTTP_CHUNK) {
    size_t left = s->offered;
    for (NbHttpBlock *b = s->first; left; b = b->next) {
      size_t n = b->length < left ? b->length : left;
      http_copy_block(b->owner, b->offset, n, out);
      out += n;
      left -= n;
    }
  } else if (s->header_size) memcpy(out, s->headers, s->header_size);
  HTTP_UNLOCK(s->port);
}

void nb_http_ack(int64_t handle) {
  NbHttpSlot *s = (NbHttpSlot *)(uintptr_t)handle;
  HTTP_LOCK(s->port);
  if (s->held == HTTP_CHUNK) {
    size_t left = s->offered;
    s->count -= left;
    while (left) {
      NbHttpBlock *b = s->first;
      size_t n = b->length < left ? b->length : left;
      b->offset += n;
      b->length -= n;
      left -= n;
      if (!b->length) http_shift(s);
    }
    if (s->paused && !s->end && s->count < HTTP_WINDOW) {
      s->paused = false;
      s->due = http_now() + s->idle;
      http_control(s, false);
    }
  } else s->status = 0;
  s->held = 0;
  HTTP_UNLOCK(s->port);
}
#endif
