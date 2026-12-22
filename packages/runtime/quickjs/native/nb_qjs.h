// C ABI of the hardened QuickJS-NG runtime behind `packages/runtime/quickjs`.
// Native targets only. Compiled with the pinned engine into `libnb_qjs.a` by
// `packages/runtime/quickjs/build.sh`; no package declares it as a `native-stub`.
#ifndef NB_QJS_H
#define NB_QJS_H

#include <moonbit.h>
#include <stdint.h>

// Engine outcomes. `0` is success; the bundle's own return code travels
// separately through `out_rc`.
#define NB_QJS_OK 0
#define NB_QJS_FAIL_THROW -1      // an exception, or a rejected promise
#define NB_QJS_FAIL_PENDING -2    // a promise still pending after the drain
#define NB_QJS_FAIL_OOM -3        // the host allocator refused at the limit
#define NB_QJS_FAIL_REJECTION -4  // a rejection nobody handled
#define NB_QJS_FAIL_TIMEOUT -5    // the interrupt handler cut the entry
#define NB_QJS_FAIL_POISONED -6   // an earlier OOM: nothing runs any more
#define NB_QJS_FAIL_STATE -7      // no runtime, no app, or re-entry

// The seven `__nbApp` lifecycle methods, in `app_call` method order.
#define NB_QJS_APP_LOAD 0
#define NB_QJS_APP_MOUNT 1
#define NB_QJS_APP_DISPATCH 2
#define NB_QJS_APP_FLUSH 3
#define NB_QJS_APP_DRAIN 4
#define NB_QJS_APP_DISPOSE 5
#define NB_QJS_APP_CLOSE 6

typedef int32_t (*nb_qjs_host_cb)(int64_t handle, int32_t fn_id);

MOONBIT_FFI_EXPORT int64_t nb_qjs_new(int32_t mem_limit_bytes, int32_t timeout_ms);
MOONBIT_FFI_EXPORT void nb_qjs_set_host_callback(int64_t h, nb_qjs_host_cb cb);
MOONBIT_FFI_EXPORT int32_t nb_qjs_bind_host(int64_t h, moonbit_bytes_t name, int32_t fn_id,
                                            moonbit_bytes_t sig);
MOONBIT_FFI_EXPORT int32_t nb_qjs_eval_module(int64_t h, moonbit_bytes_t src,
                                              moonbit_bytes_t name, int32_t budget_ms);
MOONBIT_FFI_EXPORT int32_t nb_qjs_eval_module_file(int64_t h, moonbit_bytes_t path,
                                                   int32_t budget_ms);
MOONBIT_FFI_EXPORT int32_t nb_qjs_bind_app(int64_t h, moonbit_bytes_t global_name);
MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_global_string(int64_t h, moonbit_bytes_t name,
                                                        int32_t *out_status);
MOONBIT_FFI_EXPORT int32_t nb_qjs_app_call(int64_t h, int32_t method, int32_t i0, int32_t i1,
                                           moonbit_bytes_t s0, moonbit_bytes_t s1,
                                           int32_t budget_ms, int32_t *out_rc);
MOONBIT_FFI_EXPORT int32_t nb_qjs_call_global(int64_t h, moonbit_bytes_t fname, int32_t a0,
                                              int32_t a1);
MOONBIT_FFI_EXPORT int32_t nb_qjs_last_jobs_ran(int64_t h);
MOONBIT_FFI_EXPORT int32_t nb_qjs_jobs_pending(int64_t h);
MOONBIT_FFI_EXPORT int32_t nb_qjs_drain(int64_t h, int32_t budget_ms, int32_t max_jobs,
                                        int32_t *out_ran);
MOONBIT_FFI_EXPORT void nb_qjs_run_gc(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_dispose(int64_t h);

// Inside a host callback only: the converted arguments of the current call.
MOONBIT_FFI_EXPORT int32_t nb_qjs_arg_i32(int64_t h, int32_t i);
MOONBIT_FFI_EXPORT double nb_qjs_arg_f64(int64_t h, int32_t i);
MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_arg_str(int64_t h, int32_t i);
MOONBIT_FFI_EXPORT void nb_qjs_set_ret_str(int64_t h, moonbit_bytes_t s);

// Observability. The counters live on this side of the FFI so a MoonBit-side
// bookkeeping mistake cannot forge a passing gate.
MOONBIT_FFI_EXPORT int64_t nb_qjs_js_entries(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_js_entries_total(void);
MOONBIT_FFI_EXPORT int64_t nb_qjs_host_calls(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_live_bytes_total(void);
MOONBIT_FFI_EXPORT int64_t nb_qjs_live_bytes(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_peak_bytes(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_live_allocs(int64_t h);
MOONBIT_FFI_EXPORT int32_t nb_qjs_oom_tripped(int64_t h);
MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_take_error(int64_t h);
MOONBIT_FFI_EXPORT int64_t nb_qjs_now_ns(void);
MOONBIT_FFI_EXPORT moonbit_bytes_t nb_qjs_engine_version(void);

#endif
