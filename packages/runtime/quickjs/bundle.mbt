///|
/// `QuickJsBundle`: the desktop `@runtime_abi.BundlePort`. It evaluates an
/// `nb-tsx` bundle in a hardened `JsRuntime`, hands `__nbApp.load` a `host`
/// object whose `nb_rt_*` functions call straight into a `RuntimeHost`, and
/// forwards the 7 lifecycle primitives.
///
/// Two primitives the host calls on every frame never enter script unless
/// script has something to do:
/// - `flush` enters only when script ran since its last flush, or when the
///   status of a form script opened changed (status effects read it);
/// - `drain` enters only when a microtask is queued, and then runs a bounded
///   number of jobs. The bundle's own `drain` is never called: the host owns
///   the job queue.
/// So scrolling a 100,000-row list costs no entry at all.

///|
/// The `host.nb_rt_*` functions and their signatures: argument kinds
/// (`i` Int32, `d` Double, `s` String), `:`, return kind. The index is the
/// function id the C trampoline reports.
let host_functions : Array[(String, String)] = [
  ("nb_rt_scope_child", "i:i"),
  ("nb_rt_scope_dispose", "i:i"),
  ("nb_rt_create_box", "iiiii:i"),
  ("nb_rt_create_text", "iiiisi:i"),
  ("nb_rt_set_text", "is:i"),
  ("nb_rt_set_style", "ii:i"),
  ("nb_rt_set_visible", "ii:i"),
  ("nb_rt_register_action", "iis:i"),
  ("nb_rt_mount_vlist", "iiiisd:i"),
  ("nb_rt_vlist_set_rows_json", "is:i"),
  ("nb_rt_vlist_set_synthetic_count", "ii:i"),
  ("nb_rt_vlist_set_selected", "is:i"),
  ("nb_rt_open_form", "sss:i"),
  ("nb_rt_close_form", "i:i"),
  ("nb_rt_bind_field", "iiisi:i"),
  ("nb_rt_bind_secret_field", "iiis:i"),
  ("nb_rt_submit_form", "i:i"),
  ("nb_rt_resolve_conflict", "ii:i"),
  ("nb_rt_resolve_frozen", "ii:i"),
  ("nb_rt_form_status_json", "i:s"),
  ("nb_rt_bind_focus_scope", "iii:i"),
  ("nb_rt_bind_keymap", "iii:i"),
]

///|
const APP_LOAD : Int32 = 0

///|
const APP_MOUNT : Int32 = 1

///|
const APP_DISPATCH : Int32 = 2

///|
const APP_FLUSH : Int32 = 3

///|
const APP_DISPOSE : Int32 = 5

///|
const APP_CLOSE : Int32 = 6

///|
pub struct QuickJsBundle {
  priv rt : JsRuntime
  priv host : @runtime_abi.RuntimeHost
  /// Script ran since its last `flush`, so it may hold queued writes.
  priv mut dirty : Bool
  /// Forms script opened and has not closed, by handle.
  priv open_forms : Array[Int32]
  /// Their status JSON as of script's last flush.
  priv mut form_digest : String
  priv mut fault : (JsFault, String)?
  priv mut closed : Bool
  priv mut final_entries : Int64
  priv mut final_host_calls : Int64
  /// Bounds `load` and `mount`, like the evaluation before them; the other
  /// lifecycle calls get the runtime's frame budget.
  priv startup_timeout_ms : Int32
}

///|
fn QuickJsBundle::make(
  host : @runtime_abi.RuntimeHost,
  mem_limit_bytes : Int32,
  timeout_ms : Int32,
  startup_timeout_ms : Int32,
  eval : (JsRuntime) -> Unit raise JsError,
) -> QuickJsBundle raise JsError {
  let rt = JsRuntime::new(mem_limit_bytes~, timeout_ms~)
  let bundle : QuickJsBundle = {
    rt,
    host,
    startup_timeout_ms,
    dirty: false,
    open_forms: [],
    form_digest: "",
    fault: None,
    closed: false,
    final_entries: 0L,
    final_host_calls: 0L,
  }
  host_callbacks[rt.handle] = fn_id => bundle.serve(fn_id)
  qjs_set_host_callback(rt.handle, fn(h, fn_id) { host_trampoline(h, fn_id) })
  for i, f in host_functions {
    if qjs_bind_host(rt.handle, @utf8.encode(f.0), i, @utf8.encode(f.1)) != 0 {
      let message = rt.last_error()
      rt.dispose() |> ignore
      raise JsError(BadState, message)
    }
  }
  errdefer rt.dispose() |> ignore
  eval(rt)
  rt.check(qjs_bind_app(rt.handle, @utf8.encode("__nbApp")))
  bundle
}

///|
/// Evaluates bundle source `src` (an `nb-tsx` `app.bundle.js`) for `host`.
/// Evaluation, `load` and `mount` get `startup_timeout_ms`; dispatch, flush
/// and drain get `timeout_ms`, the frame budget. `0` disables either.
pub fn QuickJsBundle::new(
  host : @runtime_abi.RuntimeHost,
  src : String,
  name~ : String = "app.bundle.js",
  mem_limit_bytes~ : Int32 = default_memory_limit_bytes,
  timeout_ms~ : Int32 = default_timeout_ms,
  startup_timeout_ms~ : Int32 = default_startup_timeout_ms,
) -> QuickJsBundle raise JsError {
  QuickJsBundle::make(host, mem_limit_bytes, timeout_ms, startup_timeout_ms, rt => {
    rt.eval_module_within(src, name, startup_timeout_ms)
  })
}

///|
/// Reads and evaluates the bundle at `path`, with the budgets of `new`.
pub fn QuickJsBundle::from_file(
  host : @runtime_abi.RuntimeHost,
  path : String,
  mem_limit_bytes~ : Int32 = default_memory_limit_bytes,
  timeout_ms~ : Int32 = default_timeout_ms,
  startup_timeout_ms~ : Int32 = default_startup_timeout_ms,
) -> QuickJsBundle raise JsError {
  QuickJsBundle::make(host, mem_limit_bytes, timeout_ms, startup_timeout_ms, rt => {
    rt.eval_module_file_within(path, startup_timeout_ms)
  })
}

///|
/// The `RowTemplateIR` the bundle embeds (`globalThis.__nbRowTemplatesJson`),
/// for `RuntimeHost::load`.
pub fn QuickJsBundle::row_templates_json(
  self : QuickJsBundle,
) -> String raise JsError {
  self.rt.global_string("__nbRowTemplatesJson")
}

///|
pub fn QuickJsBundle::runtime(self : QuickJsBundle) -> JsRuntime {
  self.rt
}

///|
/// Times the host handed control to script, counted in C. Survives `close`.
pub fn QuickJsBundle::js_entries(self : QuickJsBundle) -> Int64 {
  if self.rt.is_disposed() {
    self.final_entries
  } else {
    self.rt.js_entries()
  }
}

///|
/// Calls script made into `host.nb_rt_*`, counted in C. Survives `close`.
pub fn QuickJsBundle::host_calls(self : QuickJsBundle) -> Int64 {
  if self.rt.is_disposed() {
    self.final_host_calls
  } else {
    self.rt.host_calls()
  }
}

///|
/// The engine failure behind the last primitive that returned
/// `ERR_INVALID_ARG` for it, if any.
pub fn QuickJsBundle::last_fault(self : QuickJsBundle) -> (JsFault, String)? {
  self.fault
}

///|
/// Whether `close` has freed the runtime.
pub fn QuickJsBundle::is_closed(self : QuickJsBundle) -> Bool {
  self.closed
}

///|
/// One `host.nb_rt_*` call from script. The arguments were converted and
/// type-checked in C before this runs.
fn QuickJsBundle::serve(self : QuickJsBundle, fn_id : Int32) -> Int32 {
  let h = self.rt.handle
  let host = self.host
  let i = (k : Int32) => qjs_arg_i32(h, k)
  let s = (k : Int32) => @utf8.decode_lossy(qjs_arg_str(h, k))
  match fn_id {
    0 => host.nb_rt_scope_child(i(0))
    1 => host.nb_rt_scope_dispose(i(0))
    2 => host.nb_rt_create_box(i(0), i(1), i(2), i(3), i(4))
    3 => host.nb_rt_create_text(i(0), i(1), i(2), i(3), s(4), i(5))
    4 => host.nb_rt_set_text(i(0), s(1))
    5 => host.nb_rt_set_style(i(0), i(1))
    6 => host.nb_rt_set_visible(i(0), i(1))
    7 => host.nb_rt_register_action(i(0), i(1), s(2))
    8 => host.nb_rt_mount_vlist(i(0), i(1), i(2), i(3), s(4), qjs_arg_f64(h, 5))
    9 => host.nb_rt_vlist_set_rows_json(i(0), s(1))
    10 => host.nb_rt_vlist_set_synthetic_count(i(0), i(1))
    11 => host.nb_rt_vlist_set_selected(i(0), s(1))
    12 => {
      let form_h = host.nb_rt_open_form(s(0), s(1), s(2))
      if form_h > 0 {
        self.open_forms.push(form_h)
      }
      form_h
    }
    13 => {
      let form_h = i(0)
      let rc = host.nb_rt_close_form(form_h)
      if rc == @runtime_abi.OK && self.open_forms.search(form_h) is Some(k) {
        self.open_forms.remove(k) |> ignore
      }
      rc
    }
    14 => host.nb_rt_bind_field(i(0), i(1), i(2), s(3), i(4))
    15 => host.nb_rt_bind_secret_field(i(0), i(1), i(2), s(3))
    16 => host.nb_rt_submit_form(i(0))
    17 => host.nb_rt_resolve_conflict(i(0), i(1))
    18 => host.nb_rt_resolve_frozen(i(0), i(1))
    19 => {
      qjs_set_ret_str(h, @utf8.encode(host.nb_rt_form_status_json(i(0))))
      @runtime_abi.OK
    }
    20 => host.nb_rt_bind_focus_scope(i(0), i(1), i(2))
    21 => host.nb_rt_bind_keymap(i(0), i(1), i(2))
    _ => @runtime_abi.ERR_INVALID_ARG
  }
}

///|
/// The status of every form script holds open. A form the host already
/// closed reads as a stale handle and is dropped.
fn QuickJsBundle::current_form_digest(self : QuickJsBundle) -> String {
  if self.open_forms.is_empty() {
    return ""
  }
  if self.open_forms.length() == 1 {
    let status = self.host.nb_rt_form_status_json(self.open_forms[0])
    if status == "{\"error\":-1}" {
      self.open_forms.clear()
    }
    return status
  }
  let sb = StringBuilder()
  let gone : Array[Int32] = []
  for form_h in self.open_forms {
    let st = self.host.nb_rt_form_status_json(form_h)
    if st == "{\"error\":-1}" {
      gone.push(form_h)
    }
    sb.write_string(st)
    sb.write_char('\n')
  }
  for form_h in gone {
    if self.open_forms.search(form_h) is Some(k) {
      self.open_forms.remove(k) |> ignore
    }
  }
  sb.to_string()
}

///|
fn QuickJsBundle::call(
  self : QuickJsBundle,
  primitive : Int32,
  i0~ : Int32 = 0,
  i1~ : Int32 = 0,
  s0~ : String = "",
  s1~ : String = "",
) -> Int32 {
  if self.closed {
    return @runtime_abi.ERR_STALE_HANDLE
  }
  let out : FixedArray[Int32] = [0]
  let budget_ms = if primitive is (APP_LOAD | APP_MOUNT) {
    self.startup_timeout_ms
  } else {
    self.rt.timeout_ms
  }
  let code = qjs_app_call(
    self.rt.handle,
    primitive,
    i0,
    i1,
    @utf8.encode(s0),
    @utf8.encode(s1),
    budget_ms,
    out,
  )
  match JsFault::from_code(code) {
    None => out[0]
    Some(BadState) => {
      self.fault = Some((BadState, self.rt.last_error()))
      @runtime_abi.ERR_REENTRANCY
    }
    Some(f) => {
      self.fault = Some((f, self.rt.last_error()))
      @runtime_abi.ERR_INVALID_ARG
    }
  }
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn load(self, meta) {
  self.call(APP_LOAD, s0=meta)
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn mount(
  self,
  root_scope,
  root_node,
) {
  self.dirty = true
  self.call(APP_MOUNT, i0=root_scope, i1=root_node)
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn dispatch(
  self,
  action_name,
  payload,
  gen,
) {
  self.dirty = true
  self.call(APP_DISPATCH, s0=action_name, s1=payload, i0=gen)
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn flush(self) {
  if self.closed {
    return @runtime_abi.ERR_STALE_HANDLE
  }
  let digest = self.current_form_digest()
  if !self.dirty && digest == self.form_digest {
    return @runtime_abi.OK
  }
  let rc = self.call(APP_FLUSH)
  if rc == @runtime_abi.OK {
    // Microtasks that ran after `flush` returned may have written state the
    // flush did not see: the next frame flushes again.
    self.dirty = qjs_last_jobs_ran(self.rt.handle) > 0 || self.rt.jobs_pending()
    self.form_digest = self.current_form_digest()
  }
  rc
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn drain(
  self,
  budget_ms,
) {
  if self.closed {
    return @runtime_abi.ERR_STALE_HANDLE
  }
  if !self.rt.jobs_pending() {
    return @runtime_abi.OK
  }
  self.dirty = true
  let _ = self.rt.drain_jobs(budget_ms) catch {
    JsError(f, message) => {
      self.fault = Some((f, message))
      return @runtime_abi.ERR_INVALID_ARG
    }
  }
  @runtime_abi.OK
}

///|
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn dispose(self, scope) {
  self.dirty = true
  self.call(APP_DISPOSE, i0=scope)
}

///|
/// Lets the bundle release its references, then frees the runtime and
/// checks that every byte it allocated came back (D8). A runtime poisoned by
/// an out-of-memory is freed without running script. Returns
/// `ERR_INVALID_ARG` when the bundle's `close` failed or bytes leaked.
pub impl @runtime_abi.BundlePort for QuickJsBundle with fn close(self) {
  if self.closed {
    return @runtime_abi.OK
  }
  let rc = if self.rt.oom_tripped() {
    @runtime_abi.ERR_INVALID_ARG
  } else {
    self.call(APP_CLOSE)
  }
  self.final_entries = self.rt.js_entries()
  self.final_host_calls = self.rt.host_calls()
  let leak_free = self.rt.dispose()
  if !self.rt.is_disposed() {
    // Called from inside script: the runtime is still on the stack.
    return @runtime_abi.ERR_REENTRANCY
  }
  guard leak_free else {
    self.closed = true
    self.fault = Some((BadState, "runtime leaked bytes at close"))
    return @runtime_abi.ERR_INVALID_ARG
  }
  self.closed = true
  self.open_forms.clear()
  rc
}
