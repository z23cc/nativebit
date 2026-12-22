// Hardened QuickJS-NG runtime for `packages/runtime/quickjs`: an enforcing
// counting allocator, bounded entries, the `__nbApp` lifecycle calls and the
// `host.nb_rt_*` bindings that call back into MoonBit.
//
// Sandbox invariants (Spike debt items D5-D10), each held here:
// - D5  a hard OOM sets a sticky `oom_tripped` that every exit checks first,
//       so a `null` throw swallowed by `catch`, `async` or an unawaited
//       `.then` is still reported, and nothing runs on the runtime again;
// - D6  the limit is enforced by the host allocator at `malloc_good_size`,
//       not by `JS_SetMemoryLimit`;
// - D7  a promise rejection tracker plus a bounded microtask drain;
// - D8  `nb_qjs_dispose` returns the runtime's residual live bytes;
// - D9  every `JS_To*` conversion in a binding is checked, so an interrupt
//       raised inside `valueOf` propagates as `JS_EXCEPTION`;
// - D10 formatting an exception never lifts the limit, runs under its own
//       deadline and never calls `toString` on a non-`Error` object.
#include "nb_qjs.h"

#include <malloc/malloc.h>
#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "quickjs.h"

#define NB_QJS_ERR_MAX 512
#define NB_QJS_MAX_ARGS 8
#define NB_QJS_MAX_HOST_FNS 32
#define NB_QJS_APP_METHODS 7
// A microtask that keeps re-enqueuing itself must not pin the host: one entry
// runs at most this many jobs, the rest wait for the next `drain`.
#define NB_QJS_JOBS_PER_ENTRY 10000
#define NB_QJS_MAX_TRACKED_REJECTIONS 256

static atomic_llong g_js_entries = 0;
static atomic_llong g_live_bytes = 0;
static char g_error[NB_QJS_ERR_MAX];

typedef struct {
  char args[NB_QJS_MAX_ARGS + 1];
  int nargs;
  char ret;  // 'i' or 's'
} HostSig;

typedef struct {
  JSRuntime *rt;
  JSContext *ctx;
  int64_t deadline_ns;  // 0 disables the interrupt handler
  // The frame budget: what an entry gets unless its caller passes another,
  // and the cap on any one argument conversion inside a host binding.
  int32_t timeout_ms;
  bool interrupted;
  size_t mem_limit;  // 0 means unlimited
  long long live_bytes;
  long long peak_bytes;
  long long live_allocs;
  int oom_tripped;  // sticky, see D5
  // Promises rejected with no handler during the current entry (D7). Only a
  // handler attached to one of them cancels it; past the cap a rejection
  // can no longer be cancelled and always fails the entry.
  JSValue unhandled[NB_QJS_MAX_TRACKED_REJECTIONS];
  int unhandled_count;
  int untracked_rejections;
  char rejection[64];
  // Jobs the last `nb_qjs_app_call` ran after its method returned.
  int32_t last_jobs_ran;
  bool in_js;
  bool in_host;
  nb_qjs_host_cb cb;
  JSValue host_obj;
  JSValue app_obj;
  JSValue app_methods[NB_QJS_APP_METHODS];
  bool app_ready;
  HostSig sigs[NB_QJS_MAX_HOST_FNS];
  // The converted arguments of the host call in progress.
  int32_t arg_i[NB_QJS_MAX_ARGS];
  double arg_d[NB_QJS_MAX_ARGS];
  const char *arg_s[NB_QJS_MAX_ARGS];
  size_t arg_slen[NB_QJS_MAX_ARGS];
  char *ret_s;
  size_t ret_slen;
  long long js_entries;
  long long host_calls;
  char error[NB_QJS_ERR_MAX];
} NbQjs;

static const char *const k_app_methods[NB_QJS_APP_METHODS] = {
  "load", "mount", "dispatch", "flush", "drain", "dispose", "close",
};

static int64_t now_ns(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000000000LL + ts.tv_nsec;
}

static NbQjs *from_handle(int64_t handle) { return (NbQjs *)(intptr_t)handle; }

static void set_error(NbQjs *h, const char *fmt, const char *a, const char *b) {
  char *buf = h ? h->error : g_error;
  snprintf(buf, NB_QJS_ERR_MAX, fmt, a ? a : "", b ? b : "");
}

// ---------------------------------------------------------------------------
// Allocator (D6)

static bool limit_refuses(NbQjs *h, size_t want) {
  if (!h || !h->mem_limit) return false;
  if (h->oom_tripped) return true;
  if ((unsigned long long)h->live_bytes + (unsigned long long)want >
      (unsigned long long)h->mem_limit) {
    h->oom_tripped = 1;
    return true;
  }
  return false;
}

static void bump_live(NbQjs *h, long long delta, long long alloc_delta) {
  atomic_fetch_add(&g_live_bytes, delta);
  if (!h) return;
  h->live_bytes += delta;
  h->live_allocs += alloc_delta;
  if (h->live_bytes > h->peak_bytes) h->peak_bytes = h->live_bytes;
}

static void *nb_calloc(void *opaque, size_t count, size_t size) {
  if (size != 0 && count > (size_t)-1 / size) return NULL;
  if (limit_refuses(opaque, malloc_good_size(count * size))) return NULL;
  void *p = calloc(count, size);
  if (!p) return NULL;
  bump_live(opaque, (long long)malloc_size(p), 1);
  return p;
}

static void *nb_malloc(void *opaque, size_t size) {
  if (limit_refuses(opaque, malloc_good_size(size))) return NULL;
  void *p = malloc(size);
  if (!p) return NULL;
  bump_live(opaque, (long long)malloc_size(p), 1);
  return p;
}

static void nb_free(void *opaque, void *ptr) {
  if (!ptr) return;
  bump_live(opaque, -(long long)malloc_size(ptr), -1);
  free(ptr);
}

static void *nb_realloc(void *opaque, void *ptr, size_t size) {
  size_t before = ptr ? malloc_size(ptr) : 0;
  // Only growth is charged, and only the difference.
  if (size > before && limit_refuses(opaque, malloc_good_size(size) - before)) {
    return NULL;
  }
  void *p = realloc(ptr, size);
  if (!p && size != 0) return NULL;  // `ptr` is still the caller's
  long long alloc_delta = 0;
  if (!ptr && p) alloc_delta = 1;
  if (ptr && !p) alloc_delta = -1;
  bump_live(opaque, (long long)(p ? malloc_size(p) : 0) - (long long)before, alloc_delta);
  return p;
}

static size_t nb_usable_size(const void *ptr) { return ptr ? malloc_size(ptr) : 0; }

static const JSMallocFunctions nb_mf = {
  nb_calloc, nb_malloc, nb_free, nb_realloc, nb_usable_size,
};

// ---------------------------------------------------------------------------
// Deadlines, errors and settlement

static int interrupt_handler(JSContext *ctx, void *opaque) {
  (void)ctx;
  NbQjs *h = opaque;
  if (h->deadline_ns == 0 || now_ns() < h->deadline_ns) return 0;
  h->interrupted = true;
  return 1;
}

static void arm_deadline_ms(NbQjs *h, int32_t ms) {
  h->deadline_ns = ms > 0 ? now_ns() + (int64_t)ms * 1000000LL : 0;
}

// Every path that runs script goes through `enter`/`leave`, so `js_entries`
// counts exactly the times the host handed control to JS.
static bool enter(NbQjs *h, int32_t budget_ms) {
  if (h->in_js) return false;
  h->in_js = true;
  h->interrupted = false;
  h->js_entries++;
  atomic_fetch_add(&g_js_entries, 1);
  arm_deadline_ms(h, budget_ms);
  return true;
}

static void leave(NbQjs *h) {
  h->deadline_ns = 0;
  h->in_js = false;
}

// D10: the thrown value is formatted inside the sandbox. The limit is never
// lifted, a fresh deadline bounds the conversion, and a plain object is not
// stringified at all because its `toString` is attacker-controlled.
static void capture_value(NbQjs *h, JSValueConst v, const char *prefix) {
  JSContext *ctx = h->ctx;
  if (JS_IsObject(v) && !JS_IsError(v)) {
    set_error(h, "%s%s", prefix, "<thrown non-Error object; toString not invoked>");
    return;
  }
  if (JS_IsNull(v) || JS_IsUndefined(v)) {
    set_error(h, "%s%s", prefix, "null (engine throw at the limit)");
    return;
  }
  int64_t outer = h->deadline_ns;
  arm_deadline_ms(h, h->timeout_ms > 0 ? h->timeout_ms : 16);
  const char *text = JS_ToCString(ctx, v);
  h->deadline_ns = outer;
  if (!text) {
    // The conversion threw or was refused; a pending exception would poison
    // the next call on this context.
    JS_FreeValue(ctx, JS_GetException(ctx));
    set_error(h, "%s%s", prefix, "<no message>");
    return;
  }
  set_error(h, "%s%s", prefix, text);
  JS_FreeCString(ctx, text);
}

static void capture_exception(NbQjs *h, const char *prefix) {
  JSValue exc = JS_GetException(h->ctx);
  capture_value(h, exc, prefix);
  JS_FreeValue(h->ctx, exc);
}

static void report_oom(NbQjs *h, const char *prefix) {
  snprintf(h->error, NB_QJS_ERR_MAX,
           "%sout of memory: the host allocator refused a request at the hard limit "
           "(peak=%lld live=%lld live_allocs=%lld limit=%zu)",
           prefix, h->peak_bytes, h->live_bytes, h->live_allocs, h->mem_limit);
}

static void note_rejection(NbQjs *h, JSValueConst reason) {
  const char *what = "<primitive>";
  if (JS_IsNull(reason) || JS_IsUndefined(reason)) {
    what = "null (engine throw at the limit)";
  } else if (JS_IsError(reason)) {
    what = "<Error>";
  } else if (JS_IsObject(reason)) {
    what = "<non-Error object>";
  }
  snprintf(h->rejection, sizeof(h->rejection), "%s", what);
}

static void rejection_tracker(JSContext *ctx, JSValueConst promise, JSValueConst reason,
                              bool is_handled, void *opaque) {
  NbQjs *h = opaque;
  if (!h) return;
  if (is_handled) {
    for (int i = 0; i < h->unhandled_count; i++) {
      if (JS_VALUE_GET_PTR(h->unhandled[i]) == JS_VALUE_GET_PTR(promise)) {
        JS_FreeValue(ctx, h->unhandled[i]);
        h->unhandled[i] = h->unhandled[--h->unhandled_count];
        break;
      }
    }
    return;
  }
  if (h->unhandled_count < NB_QJS_MAX_TRACKED_REJECTIONS) {
    h->unhandled[h->unhandled_count++] = JS_DupValue(ctx, promise);
  } else {
    h->untracked_rejections++;
  }
  note_rejection(h, reason);
}

static void forget_rejections(NbQjs *h) {
  for (int i = 0; i < h->unhandled_count; i++) JS_FreeValue(h->ctx, h->unhandled[i]);
  h->unhandled_count = 0;
  h->untracked_rejections = 0;
  h->rejection[0] = 0;
}

// The single exit of every entry (D5, D7). A tripped limit wins over any
// other outcome; an unhandled rejection turns a success into a failure.
static int32_t settle(NbQjs *h, int32_t rc, const char *prefix) {
  bool rejected = h->unhandled_count > 0 || h->untracked_rejections > 0;
  if (h->oom_tripped) {
    forget_rejections(h);
    report_oom(h, prefix);
    return NB_QJS_FAIL_OOM;
  }
  if (rc == NB_QJS_FAIL_THROW && h->interrupted) rc = NB_QJS_FAIL_TIMEOUT;
  if (rejected && rc == NB_QJS_OK) {
    snprintf(h->error, NB_QJS_ERR_MAX, "%sunhandled promise rejection: %s", prefix,
             h->rejection[0] ? h->rejection : "<no reason>");
    rc = NB_QJS_FAIL_REJECTION;
  }
  forget_rejections(h);
  return rc;
}

// Runs pending jobs until the queue is empty, `max_jobs` ran, or the entry's
// deadline passed. Returns <0 when a job threw.
static int drain_jobs(NbQjs *h, int32_t max_jobs, int32_t *ran) {
  JSContext *job_ctx = NULL;
  int32_t n = 0;
  while (n < max_jobs && JS_IsJobPending(h->rt)) {
    if (h->deadline_ns != 0 && now_ns() >= h->deadline_ns) {
      h->interrupted = true;
      break;
    }
    int rc = JS_ExecutePendingJob(h->rt, &job_ctx);
    n++;
    if (rc < 0) {
      if (job_ctx) {
        capture_exception(h, "pending job: ");
      } else {
        set_error(h, "%s%s", "pending job failed", NULL);
      }
      if (ran) *ran = n;
      return -1;
    }
    if (rc == 0) break;
  }
  if (ran) *ran = n;
  return 0;
}

// Drains microtasks, then insists a promise result is fulfilled.
static int32_t settle_promise(NbQjs *h, JSValueConst v, const char *prefix, int32_t *ran) {
  if (drain_jobs(h, NB_QJS_JOBS_PER_ENTRY, ran) < 0) return NB_QJS_FAIL_THROW;
  if (!JS_IsPromise(v)) return NB_QJS_OK;
  JSPromiseStateEnum st = JS_PromiseState(h->ctx, v);
  if (st == JS_PROMISE_REJECTED) {
    JSValue reason = JS_PromiseResult(h->ctx, v);
    capture_value(h, reason, prefix);
    JS_FreeValue(h->ctx, reason);
    return NB_QJS_FAIL_THROW;
  }
  if (st == JS_PROMISE_PENDING) {
    set_error(h, "%s%s", prefix, "still pending after the job drain");
    return NB_QJS_FAIL_PENDING;
  }
  return NB_QJS_OK;
}

static char *copy_z(moonbit_bytes_t b) {
  size_t n = (size_t)Moonbit_array_length(b);
  char *z = malloc(n + 1);
  if (!z) return NULL;
  memcpy(z, b, n);
  z[n] = 0;
  return z;
}

static bool usable(NbQjs *h) {
  if (!h) {
    set_error(NULL, "%s%s", "null handle", NULL);
    return false;
  }
  h->error[0] = 0;
  return true;
}

// ---------------------------------------------------------------------------
// Host bindings (D9)

static JSValue host_trampoline(JSContext *ctx, JSValueConst this_val, int argc,
                               JSValueConst *argv, int magic) {
  (void)this_val;
  NbQjs *h = JS_GetContextOpaque(ctx);
  if (!h || !h->cb || magic < 0 || magic >= NB_QJS_MAX_HOST_FNS || h->in_host) {
    return JS_ThrowInternalError(ctx, "host binding unavailable");
  }
  HostSig *sig = &h->sigs[magic];
  int n = sig->nargs;
  bool typed = true;
  // A `valueOf` runs inside the frame budget even when the entry has a
  // longer one (startup), so a conversion that never returns is cut as soon
  // in `mount` as in `dispatch`.
  int64_t entry_deadline = h->deadline_ns;
  if (h->timeout_ms > 0) {
    int64_t frame_deadline = now_ns() + (int64_t)h->timeout_ms * 1000000LL;
    if (entry_deadline == 0 || frame_deadline < entry_deadline) h->deadline_ns = frame_deadline;
  }
  // Held from the first conversion on: a `valueOf` that calls back into the
  // host is refused, so the argument slots are never overwritten under us.
  h->in_host = true;
  for (int i = 0; i < n; i++) h->arg_s[i] = NULL;
  for (int i = 0; i < n; i++) {
    JSValueConst v = i < argc ? argv[i] : JS_UNDEFINED;
    switch (sig->args[i]) {
      case 'i': {
        // `valueOf` may run here; a throw or an interrupt inside it must
        // propagate, not be swallowed into a default value. Only an exact
        // Int32 is a handle or a count: no wrap-around, no NaN -> 0.
        double d = 0.0;
        if (JS_ToFloat64(ctx, &d, v) < 0) goto fail;
        if (!isfinite(d) || d < -2147483648.0 || d > 2147483647.0 ||
            d != (double)(int32_t)d) {
          typed = false;
          break;
        }
        h->arg_i[i] = (int32_t)d;
        break;
      }
      case 'd':
        if (JS_ToFloat64(ctx, &h->arg_d[i], v) < 0) goto fail;
        break;
      default:
        // Strings must already be strings: no user `toString` is invoked.
        if (!JS_IsString(v)) {
          typed = false;
          break;
        }
        h->arg_s[i] = JS_ToCStringLen(ctx, &h->arg_slen[i], v);
        if (!h->arg_s[i]) goto fail;
        break;
    }
  }
  h->deadline_ns = entry_deadline;
  int32_t rc = -3;  // ERR_INVALID_ARG for a mistyped call
  if (typed) {
    h->host_calls++;
    rc = h->cb((int64_t)(intptr_t)h, magic);
  }
  h->in_host = false;
  for (int i = 0; i < n; i++) {
    if (h->arg_s[i]) JS_FreeCString(ctx, h->arg_s[i]);
    h->arg_s[i] = NULL;
  }
  if (sig->ret == 's') {
    JSValue out = typed ? JS_NewStringLen(ctx, h->ret_s ? h->ret_s : "", h->ret_slen)
                        : JS_NewString(ctx, "{\"error\":-3}");
    free(h->ret_s);
    h->ret_s = NULL;
    h->ret_slen = 0;
    return out;
  }
  return JS_NewInt32(ctx, rc);
fail:
  h->deadline_ns = entry_deadline;
  h->in_host = false;
  for (int i = 0; i < n; i++) {
    if (h->arg_s[i]) JS_FreeCString(ctx, h->arg_s[i]);
    h->arg_s[i] = NULL;
  }
  return JS_EXCEPTION;
}

MOONBIT_FFI_EXPORT int32_t nb_qjs_arg_i32(int64_t handle, int32_t i) {
  NbQjs *h = from_handle(handle);
  return (h && h->in_host && i >= 0 && i < NB_QJS_MAX_ARGS) ? h->arg_i[i] : 0;
}

MOONBIT_FFI_EXPORT double nb_qjs_arg_f64(int64_t handle, int32_t i) {
  NbQjs *h = from_handle(handle);
  return (h && h->in_host && i >= 0 && i < NB_QJS_MAX_ARGS) ? h->arg_d[i] : 0.0;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_arg_str(int64_t handle, int32_t i) {
  NbQjs *h = from_handle(handle);
  const char *s = NULL;
  size_t n = 0;
  if (h && h->in_host && i >= 0 && i < NB_QJS_MAX_ARGS && h->arg_s[i]) {
    s = h->arg_s[i];
    n = h->arg_slen[i];
  }
  moonbit_bytes_t out = moonbit_make_bytes_raw((int32_t)n);
  if (n > 0) memcpy(out, s, n);
  return out;
}

MOONBIT_FFI_EXPORT void nb_qjs_set_ret_str(int64_t handle, moonbit_bytes_t s) {
  NbQjs *h = from_handle(handle);
  if (!h || !h->in_host) return;
  size_t n = (size_t)Moonbit_array_length(s);
  free(h->ret_s);
  h->ret_s = malloc(n ? n : 1);
  h->ret_slen = h->ret_s ? n : 0;
  if (h->ret_s && n) memcpy(h->ret_s, s, n);
}

MOONBIT_FFI_EXPORT void nb_qjs_set_host_callback(int64_t handle, nb_qjs_host_cb cb) {
  NbQjs *h = from_handle(handle);
  if (h) h->cb = cb;
}

// Adds `name` to the `host` object handed to `__nbApp.load`. `sig` is the
// argument kinds (`i` Int32, `d` Double, `s` String), a `:` and the return
// kind (`i` or `s`). No script runs here.
MOONBIT_FFI_EXPORT int32_t nb_qjs_bind_host(int64_t handle, moonbit_bytes_t name, int32_t fn_id,
                                            moonbit_bytes_t sig) {
  NbQjs *h = from_handle(handle);
  if (!usable(h) || h->in_js || fn_id < 0 || fn_id >= NB_QJS_MAX_HOST_FNS) return -1;
  int32_t slen = (int32_t)Moonbit_array_length(sig);
  int nargs = 0;
  while (nargs < slen && sig[nargs] != ':') nargs++;
  if (nargs > NB_QJS_MAX_ARGS || nargs + 2 != slen || (sig[slen - 1] != 'i' && sig[slen - 1] != 's')) {
    set_error(h, "%s%s", "bad host signature", NULL);
    return -1;
  }
  for (int i = 0; i < nargs; i++) {
    if (sig[i] != 'i' && sig[i] != 'd' && sig[i] != 's') {
      set_error(h, "%s%s", "bad host signature", NULL);
      return -1;
    }
    h->sigs[fn_id].args[i] = (char)sig[i];
  }
  h->sigs[fn_id].args[nargs] = 0;
  h->sigs[fn_id].nargs = nargs;
  h->sigs[fn_id].ret = (char)sig[slen - 1];
  char *name_z = copy_z(name);
  if (!name_z) return -1;
  if (JS_IsUndefined(h->host_obj)) {
    h->host_obj = JS_NewObject(h->ctx);
    if (JS_IsException(h->host_obj)) {
      h->host_obj = JS_UNDEFINED;
      free(name_z);
      return -1;
    }
  }
  JSValue fn = JS_NewCFunctionMagic(h->ctx, host_trampoline, name_z, nargs,
                                    JS_CFUNC_generic_magic, fn_id);
  int rc = JS_IsException(fn) ? -1 : JS_SetPropertyStr(h->ctx, h->host_obj, name_z, fn);
  free(name_z);
  if (rc < 0) {
    JS_FreeValue(h->ctx, JS_GetException(h->ctx));
    set_error(h, "%s%s", "bind_host failed", NULL);
    return -1;
  }
  return 0;
}

// ---------------------------------------------------------------------------
// Lifecycle

MOONBIT_FFI_EXPORT int64_t nb_qjs_new(int32_t mem_limit_bytes, int32_t timeout_ms) {
  g_error[0] = 0;
  NbQjs *h = calloc(1, sizeof(NbQjs));
  if (!h) {
    set_error(NULL, "%s%s", "handle allocation failed", NULL);
    return 0;
  }
  // The limit is live before the first engine allocation, and the allocator
  // opaque is this handle, so every byte is charged to its own runtime.
  if (mem_limit_bytes > 0) h->mem_limit = (size_t)mem_limit_bytes;
  h->timeout_ms = timeout_ms;
  h->host_obj = JS_UNDEFINED;
  h->app_obj = JS_UNDEFINED;
  for (int i = 0; i < NB_QJS_APP_METHODS; i++) h->app_methods[i] = JS_UNDEFINED;
  h->rt = JS_NewRuntime2(&nb_mf, h);
  if (!h->rt) {
    free(h);
    set_error(NULL, "%s%s", "JS_NewRuntime2 failed", NULL);
    return 0;
  }
  // No `JS_SetMemoryLimit`: the host allocator is the only judge of the
  // limit, so every out-of-memory trips the sticky `oom_tripped` (D5, D6).
  JS_SetInterruptHandler(h->rt, interrupt_handler, h);
  JS_SetHostPromiseRejectionTracker(h->rt, rejection_tracker, h);
  h->ctx = JS_NewContext(h->rt);
  if (!h->ctx) {
    JS_FreeRuntime(h->rt);
    free(h);
    set_error(NULL, "%s%s", "JS_NewContext failed", NULL);
    return 0;
  }
  JS_SetContextOpaque(h->ctx, h);
  return (int64_t)(intptr_t)h;
}

static int32_t eval_module(NbQjs *h, const char *src, size_t len, const char *name,
                           int32_t budget_ms) {
  if (h->oom_tripped) {
    report_oom(h, "eval: ");
    return NB_QJS_FAIL_POISONED;
  }
  if (!enter(h, budget_ms)) return NB_QJS_FAIL_STATE;
  JSValue v = JS_Eval(h->ctx, src, len, name, JS_EVAL_TYPE_MODULE);
  int32_t rc;
  if (JS_IsException(v)) {
    capture_exception(h, "eval: ");
    rc = NB_QJS_FAIL_THROW;
  } else {
    // Module evaluation returns a promise: a throwing body is a rejection.
    rc = settle_promise(h, v, "module rejected: ", NULL);
  }
  JS_FreeValue(h->ctx, v);
  rc = settle(h, rc, "eval: ");
  leave(h);
  return rc;
}

// `budget_ms` bounds this entry, like every budget here: 0 disables it.
MOONBIT_FFI_EXPORT int32_t nb_qjs_eval_module(int64_t handle, moonbit_bytes_t src,
                                              moonbit_bytes_t name, int32_t budget_ms) {
  NbQjs *h = from_handle(handle);
  if (!usable(h)) return NB_QJS_FAIL_STATE;
  char *src_z = copy_z(src);
  char *name_z = copy_z(name);
  int32_t rc = NB_QJS_FAIL_STATE;
  if (src_z && name_z) {
    rc = eval_module(h, src_z, (size_t)Moonbit_array_length(src), name_z, budget_ms);
  }
  free(src_z);
  free(name_z);
  return rc;
}

// Reads a bundle from disk and evaluates it; the module name is the path.
MOONBIT_FFI_EXPORT int32_t nb_qjs_eval_module_file(int64_t handle, moonbit_bytes_t path,
                                                   int32_t budget_ms) {
  NbQjs *h = from_handle(handle);
  if (!usable(h)) return NB_QJS_FAIL_STATE;
  char *path_z = copy_z(path);
  if (!path_z) return NB_QJS_FAIL_STATE;
  FILE *f = fopen(path_z, "rb");
  if (!f) {
    set_error(h, "%s%s", "cannot open ", path_z);
    free(path_z);
    return NB_QJS_FAIL_STATE;
  }
  char *buf = NULL;
  long size = -1;
  if (fseek(f, 0, SEEK_END) == 0) size = ftell(f);
  if (size >= 0 && size <= 64L * 1024 * 1024 && fseek(f, 0, SEEK_SET) == 0) {
    buf = malloc((size_t)size + 1);
    if (buf && fread(buf, 1, (size_t)size, f) != (size_t)size) {
      free(buf);
      buf = NULL;
    }
  }
  fclose(f);
  int32_t rc = NB_QJS_FAIL_STATE;
  if (buf) {
    buf[size] = 0;
    rc = eval_module(h, buf, (size_t)size, path_z, budget_ms);
    free(buf);
  } else {
    set_error(h, "%s%s", "cannot read ", path_z);
  }
  free(path_z);
  return rc;
}

// Looks up `globalThis[global_name]` and keeps its seven lifecycle methods,
// so later calls never run a getter again.
MOONBIT_FFI_EXPORT int32_t nb_qjs_bind_app(int64_t handle, moonbit_bytes_t global_name) {
  NbQjs *h = from_handle(handle);
  if (!usable(h)) return NB_QJS_FAIL_STATE;
  if (h->app_ready) return NB_QJS_FAIL_STATE;
  if (h->oom_tripped) {
    report_oom(h, "bind_app: ");
    return NB_QJS_FAIL_POISONED;
  }
  char *name_z = copy_z(global_name);
  if (!name_z) return NB_QJS_FAIL_STATE;
  if (!enter(h, h->timeout_ms)) {
    free(name_z);
    return NB_QJS_FAIL_STATE;
  }
  int32_t rc = NB_QJS_OK;
  JSValue global = JS_GetGlobalObject(h->ctx);
  JSValue app = JS_GetPropertyStr(h->ctx, global, name_z);
  JS_FreeValue(h->ctx, global);
  JSValue methods[NB_QJS_APP_METHODS];
  for (int i = 0; i < NB_QJS_APP_METHODS; i++) methods[i] = JS_UNDEFINED;
  if (JS_IsException(app)) {
    capture_exception(h, "bind_app: ");
    rc = NB_QJS_FAIL_THROW;
  } else if (!JS_IsObject(app)) {
    set_error(h, "%s%s is not an object", "bind_app: ", name_z);
    rc = NB_QJS_FAIL_STATE;
  } else {
    for (int i = 0; i < NB_QJS_APP_METHODS && rc == NB_QJS_OK; i++) {
      methods[i] = JS_GetPropertyStr(h->ctx, app, k_app_methods[i]);
      if (JS_IsException(methods[i])) {
        methods[i] = JS_UNDEFINED;
        capture_exception(h, "bind_app: ");
        rc = NB_QJS_FAIL_THROW;
      } else if (!JS_IsFunction(h->ctx, methods[i])) {
        set_error(h, "bind_app: %s is not a function%s", k_app_methods[i], NULL);
        rc = NB_QJS_FAIL_STATE;
      }
    }
  }
  free(name_z);
  rc = settle(h, rc, "bind_app: ");
  if (rc == NB_QJS_OK) {
    h->app_obj = app;
    for (int i = 0; i < NB_QJS_APP_METHODS; i++) h->app_methods[i] = methods[i];
    h->app_ready = true;
  } else {
    JS_FreeValue(h->ctx, app);
    for (int i = 0; i < NB_QJS_APP_METHODS; i++) JS_FreeValue(h->ctx, methods[i]);
  }
  leave(h);
  return rc;
}

// Reads a global that must already be a string; no `toString` is invoked.
MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_global_string(int64_t handle, moonbit_bytes_t name,
                                                        int32_t *out_status) {
  NbQjs *h = from_handle(handle);
  out_status[0] = NB_QJS_FAIL_STATE;
  if (!usable(h)) return moonbit_make_bytes_raw(0);
  if (h->oom_tripped) {
    report_oom(h, "global: ");
    out_status[0] = NB_QJS_FAIL_POISONED;
    return moonbit_make_bytes_raw(0);
  }
  char *name_z = copy_z(name);
  if (!name_z) return moonbit_make_bytes_raw(0);
  if (!enter(h, h->timeout_ms)) {
    free(name_z);
    return moonbit_make_bytes_raw(0);
  }
  int32_t rc = NB_QJS_OK;
  char *copy = NULL;
  size_t copy_len = 0;
  JSValue global = JS_GetGlobalObject(h->ctx);
  JSValue v = JS_GetPropertyStr(h->ctx, global, name_z);
  JS_FreeValue(h->ctx, global);
  if (JS_IsException(v)) {
    capture_exception(h, "global: ");
    rc = NB_QJS_FAIL_THROW;
  } else if (!JS_IsString(v)) {
    set_error(h, "global: %s is not a string%s", name_z, NULL);
    rc = NB_QJS_FAIL_STATE;
  } else {
    size_t n = 0;
    const char *s = JS_ToCStringLen(h->ctx, &n, v);
    if (!s) {
      JS_FreeValue(h->ctx, JS_GetException(h->ctx));
      rc = NB_QJS_FAIL_THROW;
    } else {
      copy = malloc(n ? n : 1);
      if (copy) {
        memcpy(copy, s, n);
        copy_len = n;
      } else {
        rc = NB_QJS_FAIL_STATE;
      }
      JS_FreeCString(h->ctx, s);
    }
  }
  JS_FreeValue(h->ctx, v);
  free(name_z);
  rc = settle(h, rc, "global: ");
  leave(h);
  out_status[0] = rc;
  int32_t out_len = rc == NB_QJS_OK && copy ? (int32_t)copy_len : 0;
  moonbit_bytes_t out = moonbit_make_bytes_raw(out_len);
  if (out_len > 0) memcpy(out, copy, (size_t)out_len);
  free(copy);
  return out;
}

// Calls one `__nbApp` lifecycle method within `budget_ms`. The engine outcome
// is returned; the method's own integer result goes to `out_rc[0]` (`-3` when
// it returned anything but an Int32).
MOONBIT_FFI_EXPORT int32_t nb_qjs_app_call(int64_t handle, int32_t method, int32_t i0, int32_t i1,
                                           moonbit_bytes_t s0, moonbit_bytes_t s1,
                                           int32_t budget_ms, int32_t *out_rc) {
  NbQjs *h = from_handle(handle);
  out_rc[0] = -3;
  if (!usable(h)) return NB_QJS_FAIL_STATE;
  if (!h->app_ready || method < 0 || method >= NB_QJS_APP_METHODS) {
    set_error(h, "%s%s", "app not bound", NULL);
    return NB_QJS_FAIL_STATE;
  }
  if (h->oom_tripped) {
    report_oom(h, k_app_methods[method]);
    return NB_QJS_FAIL_POISONED;
  }
  // Re-entry is refused before anything is allocated on the running context.
  if (h->in_js) {
    set_error(h, "%s%s", k_app_methods[method], ": re-entered from script");
    return NB_QJS_FAIL_STATE;
  }
  h->last_jobs_ran = 0;
  JSContext *ctx = h->ctx;
  JSValue args[3] = {JS_UNDEFINED, JS_UNDEFINED, JS_UNDEFINED};
  int argc = 0;
  switch (method) {
    case NB_QJS_APP_LOAD:
      args[0] = JS_DupValue(ctx, h->host_obj);
      args[1] = JS_NewStringLen(ctx, (const char *)s0, (size_t)Moonbit_array_length(s0));
      argc = 2;
      break;
    case NB_QJS_APP_MOUNT:
      args[0] = JS_NewInt32(ctx, i0);
      args[1] = JS_NewInt32(ctx, i1);
      argc = 2;
      break;
    case NB_QJS_APP_DISPATCH:
      args[0] = JS_NewStringLen(ctx, (const char *)s0, (size_t)Moonbit_array_length(s0));
      args[1] = JS_NewStringLen(ctx, (const char *)s1, (size_t)Moonbit_array_length(s1));
      args[2] = JS_NewInt32(ctx, i0);
      argc = 3;
      break;
    case NB_QJS_APP_DRAIN:
    case NB_QJS_APP_DISPOSE:
      args[0] = JS_NewInt32(ctx, i0);
      argc = 1;
      break;
    default:
      break;
  }
  char prefix[24];
  snprintf(prefix, sizeof(prefix), "%s: ", k_app_methods[method]);
  int32_t rc = NB_QJS_OK;
  for (int i = 0; i < argc; i++) {
    if (JS_IsException(args[i])) {
      args[i] = JS_UNDEFINED;
      rc = NB_QJS_FAIL_OOM;
    }
  }
  if (rc == NB_QJS_FAIL_OOM) {
    // Only the allocator can refuse a string here; the refusal is sticky
    // like any other, and its pending exception must not leak into the
    // next call.
    JS_FreeValue(ctx, JS_GetException(ctx));
    h->oom_tripped = 1;
  }
  if (rc == NB_QJS_OK && !enter(h, budget_ms)) rc = NB_QJS_FAIL_STATE;
  if (rc == NB_QJS_OK) {
    JSValue r = JS_Call(ctx, h->app_methods[method], h->app_obj, argc, (JSValueConst *)args);
    if (JS_IsException(r)) {
      capture_exception(h, prefix);
      rc = NB_QJS_FAIL_THROW;
    } else {
      rc = settle_promise(h, r, "rejected: ", &h->last_jobs_ran);
      JSValue result = JS_IsPromise(r) && rc == NB_QJS_OK ? JS_PromiseResult(ctx, r)
                                                          : JS_DupValue(ctx, r);
      // Only a number is a result; reading one runs no script.
      double d = 0.0;
      if (rc == NB_QJS_OK && JS_IsNumber(result) && JS_ToFloat64(ctx, &d, result) == 0 &&
          d >= -2147483648.0 && d <= 2147483647.0 && d == (double)(int32_t)d) {
        out_rc[0] = (int32_t)d;
      }
      JS_FreeValue(ctx, result);
    }
    JS_FreeValue(ctx, r);
    rc = settle(h, rc, "app: ");
    leave(h);
  } else if (rc == NB_QJS_FAIL_OOM) {
    rc = settle(h, rc, "app: ");
  }
  for (int i = 0; i < argc; i++) JS_FreeValue(ctx, args[i]);
  return rc;
}

MOONBIT_FFI_EXPORT int32_t nb_qjs_last_jobs_ran(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->last_jobs_ran : 0;
}

MOONBIT_FFI_EXPORT int32_t nb_qjs_jobs_pending(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h && h->rt && JS_IsJobPending(h->rt) ? 1 : 0;
}

// Runs queued microtasks for at most `budget_ms` and `max_jobs`. Enters JS
// only when a job is actually queued, so an idle drain costs no entry.
MOONBIT_FFI_EXPORT int32_t nb_qjs_drain(int64_t handle, int32_t budget_ms, int32_t max_jobs,
                                        int32_t *out_ran) {
  NbQjs *h = from_handle(handle);
  out_ran[0] = 0;
  if (!usable(h)) return NB_QJS_FAIL_STATE;
  if (h->oom_tripped) {
    report_oom(h, "drain: ");
    return NB_QJS_FAIL_POISONED;
  }
  if (!JS_IsJobPending(h->rt)) return NB_QJS_OK;
  int32_t budget = budget_ms > 0 ? budget_ms : h->timeout_ms;
  if (!enter(h, budget)) return NB_QJS_FAIL_STATE;
  int32_t limit = max_jobs > 0 && max_jobs < NB_QJS_JOBS_PER_ENTRY ? max_jobs
                                                                     : NB_QJS_JOBS_PER_ENTRY;
  int32_t rc = drain_jobs(h, limit, out_ran) < 0 ? NB_QJS_FAIL_THROW : NB_QJS_OK;
  rc = settle(h, rc, "drain: ");
  leave(h);
  return rc;
}

MOONBIT_FFI_EXPORT void nb_qjs_run_gc(int64_t handle) {
  NbQjs *h = from_handle(handle);
  if (h && h->rt && !h->in_js) JS_RunGC(h->rt);
}

// Frees the runtime and returns the bytes it still held afterwards, which is
// `0` unless something leaked (D8). Refused (`-1`) while script is running.
MOONBIT_FFI_EXPORT int64_t nb_qjs_dispose(int64_t handle) {
  NbQjs *h = from_handle(handle);
  if (!h) return 0;
  if (h->in_js || h->in_host) return -1;
  // Teardown must be able to allocate even on a poisoned runtime; the handle
  // is gone once this returns, so lifting the budget un-poisons nothing.
  h->mem_limit = 0;
  h->oom_tripped = 0;
  JSContext *ctx = h->ctx;
  forget_rejections(h);
  JS_FreeValue(ctx, h->host_obj);
  JS_FreeValue(ctx, h->app_obj);
  for (int i = 0; i < NB_QJS_APP_METHODS; i++) JS_FreeValue(ctx, h->app_methods[i]);
  free(h->ret_s);
  JS_FreeContext(ctx);
  JS_FreeRuntime(h->rt);
  long long residual = h->live_bytes;
  free(h);
  return residual;
}

// ---------------------------------------------------------------------------
// Observability

MOONBIT_FFI_EXPORT int64_t nb_qjs_js_entries(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->js_entries : 0;
}

MOONBIT_FFI_EXPORT int64_t nb_qjs_js_entries_total(void) { return atomic_load(&g_js_entries); }

MOONBIT_FFI_EXPORT int64_t nb_qjs_host_calls(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->host_calls : 0;
}

MOONBIT_FFI_EXPORT int64_t nb_qjs_live_bytes_total(void) { return atomic_load(&g_live_bytes); }

MOONBIT_FFI_EXPORT int64_t nb_qjs_live_bytes(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->live_bytes : 0;
}

MOONBIT_FFI_EXPORT int64_t nb_qjs_peak_bytes(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->peak_bytes : 0;
}

MOONBIT_FFI_EXPORT int64_t nb_qjs_live_allocs(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->live_allocs : 0;
}

MOONBIT_FFI_EXPORT int32_t nb_qjs_oom_tripped(int64_t handle) {
  NbQjs *h = from_handle(handle);
  return h ? h->oom_tripped : 0;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_take_error(int64_t handle) {
  NbQjs *h = from_handle(handle);
  const char *e = h ? h->error : g_error;
  int32_t n = (int32_t)strlen(e);
  moonbit_bytes_t out = moonbit_make_bytes_raw(n);
  if (n > 0) memcpy(out, e, (size_t)n);
  return out;
}

MOONBIT_FFI_EXPORT int64_t nb_qjs_now_ns(void) { return now_ns(); }

MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_engine_version(void) {
  const char *v = JS_GetVersion();
  int32_t n = (int32_t)strlen(v);
  moonbit_bytes_t out = moonbit_make_bytes_raw(n);
  if (n > 0) memcpy(out, v, (size_t)n);
  return out;
}
