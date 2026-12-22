///|
/// MoonBit bindings for `native/nb_qjs.c`. `JsRuntime` is one engine runtime
/// plus its context; `QuickJsBundle` (`bundle.mbt`) builds the lifecycle on
/// top of it.
extern "c" fn qjs_new(mem_limit_bytes : Int32, timeout_ms : Int32) -> Int64 = "nb_qjs_new"

///|
extern "c" fn qjs_set_host_callback(
  handle : Int64,
  cb : FuncRef[(Int64, Int32) -> Int32],
) = "nb_qjs_set_host_callback"

///|
#borrow(name, sig)
extern "c" fn qjs_bind_host(
  handle : Int64,
  name : Bytes,
  fn_id : Int32,
  sig : Bytes,
) -> Int32 = "nb_qjs_bind_host"

///|
#borrow(src, name)
extern "c" fn qjs_eval_module(
  handle : Int64,
  src : Bytes,
  name : Bytes,
  budget_ms : Int32,
) -> Int32 = "nb_qjs_eval_module"

///|
#borrow(path)
extern "c" fn qjs_eval_module_file(
  handle : Int64,
  path : Bytes,
  budget_ms : Int32,
) -> Int32 = "nb_qjs_eval_module_file"

///|
#borrow(global_name)
extern "c" fn qjs_bind_app(handle : Int64, global_name : Bytes) -> Int32 = "nb_qjs_bind_app"

///|
#borrow(name, out_status)
extern "c" fn qjs_global_string(
  handle : Int64,
  name : Bytes,
  out_status : FixedArray[Int32],
) -> Bytes = "nb_qjs_global_string"

///|
#borrow(s0, s1, out_rc)
extern "c" fn qjs_app_call(
  handle : Int64,
  primitive : Int32,
  i0 : Int32,
  i1 : Int32,
  s0 : Bytes,
  s1 : Bytes,
  budget_ms : Int32,
  out_rc : FixedArray[Int32],
) -> Int32 = "nb_qjs_app_call"

///|
extern "c" fn qjs_last_jobs_ran(handle : Int64) -> Int32 = "nb_qjs_last_jobs_ran"

///|
extern "c" fn qjs_jobs_pending(handle : Int64) -> Int32 = "nb_qjs_jobs_pending"

///|
#borrow(out_ran)
extern "c" fn qjs_drain(
  handle : Int64,
  budget_ms : Int32,
  max_jobs : Int32,
  out_ran : FixedArray[Int32],
) -> Int32 = "nb_qjs_drain"

///|
extern "c" fn qjs_run_gc(handle : Int64) = "nb_qjs_run_gc"

///|
extern "c" fn qjs_dispose(handle : Int64) -> Int64 = "nb_qjs_dispose"

///|
extern "c" fn qjs_arg_i32(handle : Int64, i : Int32) -> Int32 = "nb_qjs_arg_i32"

///|
extern "c" fn qjs_arg_f64(handle : Int64, i : Int32) -> Double = "nb_qjs_arg_f64"

///|
extern "c" fn qjs_arg_str(handle : Int64, i : Int32) -> Bytes = "nb_qjs_arg_str"

///|
#borrow(s)
extern "c" fn qjs_set_ret_str(handle : Int64, s : Bytes) = "nb_qjs_set_ret_str"

///|
extern "c" fn qjs_js_entries(handle : Int64) -> Int64 = "nb_qjs_js_entries"

///|
extern "c" fn qjs_js_entries_total() -> Int64 = "nb_qjs_js_entries_total"

///|
extern "c" fn qjs_host_calls(handle : Int64) -> Int64 = "nb_qjs_host_calls"

///|
extern "c" fn qjs_live_bytes_total() -> Int64 = "nb_qjs_live_bytes_total"

///|
extern "c" fn qjs_live_bytes(handle : Int64) -> Int64 = "nb_qjs_live_bytes"

///|
extern "c" fn qjs_peak_bytes(handle : Int64) -> Int64 = "nb_qjs_peak_bytes"

///|
extern "c" fn qjs_live_allocs(handle : Int64) -> Int64 = "nb_qjs_live_allocs"

///|
extern "c" fn qjs_oom_tripped(handle : Int64) -> Int32 = "nb_qjs_oom_tripped"

///|
extern "c" fn qjs_take_error(handle : Int64) -> Bytes = "nb_qjs_take_error"

///|
extern "c" fn qjs_now_ns() -> Int64 = "nb_qjs_now_ns"

///|
extern "c" fn qjs_engine_version() -> Bytes = "nb_qjs_engine_version"

///|
/// The fixed sandbox: 32 MiB of JS heap, enforced by the host allocator, and
/// 16 ms per entry, one frame at 60 Hz.
pub let default_memory_limit_bytes : Int32 = 32 * 1024 * 1024

///|
/// The frame budget: every entry of a `JsRuntime`, and a bundle's per-frame
/// entries (dispatch, flush, drain). One argument conversion inside a host
/// binding never gets more, whatever the entry's budget.
pub let default_timeout_ms : Int32 = 16

///|
/// A bundle's startup budget: evaluating it, `load` and `mount`. They run
/// once, and mounting a screen costs host work that grows with its size
/// (bench_gate's 1,000-text W8 mounts in 11 to 15 ms on a developer Mac), so
/// the frame budget would fail a large screen on a slower machine.
pub let default_startup_timeout_ms : Int32 = 250

///|
/// How one entry into the engine ended.
#derive(Eq, Debug)
pub(all) enum JsFault {
  /// An exception, or a promise that rejected.
  Threw
  /// A promise still pending once the bounded drain gave up.
  Pending
  /// The host allocator refused at the hard limit. Sticky: the runtime runs
  /// nothing afterwards.
  OutOfMemory
  /// A rejection nobody handled, though the entry itself succeeded.
  UnhandledRejection
  /// The entry's deadline cut it.
  TimedOut
  /// An earlier `OutOfMemory`; nothing ran.
  Poisoned
  /// No runtime, nothing bound, or a call from inside script.
  BadState
}

///|
fn JsFault::from_code(code : Int32) -> JsFault? {
  match code {
    0 => None
    -1 => Some(Threw)
    -2 => Some(Pending)
    -3 => Some(OutOfMemory)
    -4 => Some(UnhandledRejection)
    -5 => Some(TimedOut)
    -6 => Some(Poisoned)
    _ => Some(BadState)
  }
}

///|
/// A failed entry: what happened and the engine's message, formatted inside
/// the sandbox.
#derive(Debug)
pub suberror JsError {
  JsError(JsFault, String)
}

///|
/// One engine runtime and its context. `dispose` is idempotent; a disposed
/// runtime rejects every further call instead of touching freed memory.
pub struct JsRuntime {
  priv mut handle : Int64
  priv mut residual : Int64
  /// The frame budget it was created with.
  priv timeout_ms : Int32
}

///|
/// Host callbacks by runtime handle. `FuncRef` captures nothing, so the
/// trampoline finds the closure here.
let host_callbacks : Map[Int64, (Int32) -> Int32] = Map([])

///|
fn host_trampoline(handle : Int64, fn_id : Int32) -> Int32 {
  match host_callbacks.get(handle) {
    Some(f) => f(fn_id)
    None => -1
  }
}

///|
pub fn JsRuntime::new(
  mem_limit_bytes~ : Int32 = default_memory_limit_bytes,
  timeout_ms~ : Int32 = default_timeout_ms,
) -> JsRuntime raise JsError {
  let handle = qjs_new(mem_limit_bytes, timeout_ms)
  if handle == 0L {
    raise JsError(BadState, @utf8.decode_lossy(qjs_take_error(0L)))
  }
  { handle, residual: 0L, timeout_ms, }
}

///|
fn JsRuntime::check(self : JsRuntime, code : Int32) -> Unit raise JsError {
  match JsFault::from_code(code) {
    None => ()
    Some(f) => raise JsError(f, self.last_error())
  }
}

///|
fn JsRuntime::alive(self : JsRuntime) -> Unit raise JsError {
  if self.handle == 0L {
    raise JsError(BadState, "runtime disposed")
  }
}

///|
/// Evaluates `src` as an ES module named `name`, settling its promise, within
/// the frame budget.
pub fn JsRuntime::eval_module(
  self : JsRuntime,
  src : String,
  name : String,
) -> Unit raise JsError {
  self.eval_module_within(src, name, self.timeout_ms)
}

///|
fn JsRuntime::eval_module_within(
  self : JsRuntime,
  src : String,
  name : String,
  budget_ms : Int32,
) -> Unit raise JsError {
  self.alive()
  self.check(
    qjs_eval_module(
      self.handle,
      @utf8.encode(src),
      @utf8.encode(name),
      budget_ms,
    ),
  )
}

///|
/// Reads `path` and evaluates it as an ES module within the frame budget.
pub fn JsRuntime::eval_module_file(
  self : JsRuntime,
  path : String,
) -> Unit raise JsError {
  self.eval_module_file_within(path, self.timeout_ms)
}

///|
fn JsRuntime::eval_module_file_within(
  self : JsRuntime,
  path : String,
  budget_ms : Int32,
) -> Unit raise JsError {
  self.alive()
  self.check(qjs_eval_module_file(self.handle, @utf8.encode(path), budget_ms))
}

///|
/// A global that must already hold a string; no `toString` is invoked.
pub fn JsRuntime::global_string(
  self : JsRuntime,
  name : String,
) -> String raise JsError {
  self.alive()
  let status : FixedArray[Int32] = [0]
  let bytes = qjs_global_string(self.handle, @utf8.encode(name), status)
  self.check(status[0])
  @utf8.decode_lossy(bytes)
}

///|
/// Runs queued microtasks for at most `budget_ms` and `max_jobs`, entering
/// script only when a job is queued. Returns how many jobs ran.
pub fn JsRuntime::drain_jobs(
  self : JsRuntime,
  budget_ms : Int32,
  max_jobs~ : Int32 = 10000,
) -> Int32 raise JsError {
  self.alive()
  let ran : FixedArray[Int32] = [0]
  self.check(qjs_drain(self.handle, budget_ms, max_jobs, ran))
  ran[0]
}

///|
pub fn JsRuntime::jobs_pending(self : JsRuntime) -> Bool {
  self.handle != 0L && qjs_jobs_pending(self.handle) != 0
}

///|
/// Collects cycles. Runs no script.
pub fn JsRuntime::run_gc(self : JsRuntime) -> Unit {
  if self.handle != 0L {
    qjs_run_gc(self.handle)
  }
}

///|
/// Frees the engine. Returns whether every byte it allocated came back: the
/// leak proof of D8.
pub fn JsRuntime::dispose(self : JsRuntime) -> Bool {
  if self.handle != 0L {
    let r = qjs_dispose(self.handle)
    if r < 0L {
      // Script is on the stack: freeing now would pull the runtime out from
      // under it.
      return false
    }
    host_callbacks.remove(self.handle)
    self.residual = r
    self.handle = 0L
  }
  self.residual == 0L
}

///|
pub fn JsRuntime::is_disposed(self : JsRuntime) -> Bool {
  self.handle == 0L
}

///|
/// Times the host handed control to script on this runtime: module
/// evaluation, lifecycle calls, global reads and job drains. Counted in C.
pub fn JsRuntime::js_entries(self : JsRuntime) -> Int64 {
  qjs_js_entries(self.handle)
}

///|
/// Calls script made into `host.nb_rt_*`. Counted in C.
pub fn JsRuntime::host_calls(self : JsRuntime) -> Int64 {
  qjs_host_calls(self.handle)
}

///|
/// Bytes the host allocator has handed this runtime and not had back.
pub fn JsRuntime::live_bytes(self : JsRuntime) -> Int64 {
  qjs_live_bytes(self.handle)
}

///|
pub fn JsRuntime::peak_bytes(self : JsRuntime) -> Int64 {
  qjs_peak_bytes(self.handle)
}

///|
pub fn JsRuntime::live_allocs(self : JsRuntime) -> Int64 {
  qjs_live_allocs(self.handle)
}

///|
/// Sticky: set the moment the host allocator refused at the hard limit.
pub fn JsRuntime::oom_tripped(self : JsRuntime) -> Bool {
  self.handle != 0L && qjs_oom_tripped(self.handle) != 0
}

///|
/// The message of the last failed entry on this runtime.
pub fn JsRuntime::last_error(self : JsRuntime) -> String {
  @utf8.decode_lossy(qjs_take_error(self.handle))
}

///|
/// Script entries across every runtime, disposed ones included.
pub fn js_entries_total() -> Int64 {
  qjs_js_entries_total()
}

///|
/// Live bytes across every runtime. Back to its starting level once every
/// runtime is disposed.
pub fn live_bytes_total() -> Int64 {
  qjs_live_bytes_total()
}

///|
pub fn engine_version() -> String {
  @utf8.decode_lossy(qjs_engine_version())
}

///|
pub fn now_ns() -> Int64 {
  qjs_now_ns()
}
