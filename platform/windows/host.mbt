///|
/// The Elm frontend's view of the Win32 host: the bindings themselves live in
/// `platform/windows/core`, shared with the Signal host, and are re-exported here unchanged.
pub using @core {
  type AppContext,
  type DomainPolicy,
  type HostError,
  type NativeWindow,
  type OffscreenTarget,
  type SurfaceStorageMode,
  type WinIconPort,
  type WinResourceCounts,
  type WinSurfacePort,
  type WinTextShaper,
  type WindowRole,
  type WindowSpec,
  clipboard_get_text,
  clipboard_set_text,
  clipboard_write_system_text,
  double_click_interval_ns,
  host_flush_stdout,
  host_now_ns,
  host_protocol_versions,
  host_thread_cpu_ns,
  translate_vk,
}

///|
/// Begin a non-blocking `IFileOpenDialog` / `IFileSaveDialog` owned by `win`
/// (NEVER `runModal`). Enforces at most 1 active sheet per host window and pre-reserves an
/// undroppable terminal `DialogCompleted` ledger slot (`docs/phase3-spec.md` §2.2.2).
pub fn begin_file_dialog(
  app : AppContext,
  win : NativeWindow,
  kind : @element.FileDialogKind,
  spec : @element.FileDialogSpec,
) -> UInt64 raise HostError {
  app.begin_file_dialog_wire(
    win,
    kind.to_wire_u32(),
    @element.encode_file_dialog_spec(spec),
  )
}

///|
/// Shared per-window on-demand accessibility lifecycle coordinator (`docs/phase3-spec.md` §4.1.2):
/// handles idle zero-submit activation, `<= 10 Hz` throttle with immediate focus push, trailing-edge
/// deadline wake, failure backoff (never tight-looping on failed publish), and 30s inactivity reset.
pub struct WindowAxSync {
  priv mut was_active : Bool
  priv mut last_push_ns : UInt64
  priv mut next_push_due_ns : UInt64
  priv mut retry_not_before_ns : UInt64
  priv mut pending_push : Bool
  priv mut last_pushed_fid : UInt32
  priv mut last_pushed_focus : UInt64
  priv nbax_v2 : Bool
  priv nbax_v3 : Bool
  priv nbax_v4 : Bool
}

///|
/// `nbax_v2=true` publishes `NBAX` v2; only valid after `@element.check_nbax_v2` succeeded.
/// `nbax_v3=true` publishes `NBAX` v3 and wins over `nbax_v2`; only valid after
/// `@element.check_nbax_v3` succeeded.
/// `nbax_v4=true` publishes `NBAX` v4 and wins over both; only valid after
/// `@element.check_nbax_v4` succeeded.
pub fn WindowAxSync::new(
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> WindowAxSync {
  {
    nbax_v2,
    nbax_v3,
    nbax_v4,
    was_active: false,
    last_push_ns: 0UL,
    next_push_due_ns: 0UL,
    retry_not_before_ns: 0UL,
    pending_push: false,
    last_pushed_fid: 0U,
    last_pushed_focus: 0UL,
  }
}

///|
/// Synchronize `win`'s UI Automation provider with `rt` at `now_ns`.
/// Returns `true` iff a pre-first-frame activation requires scheduling one capture render.
pub fn[State, Msg] WindowAxSync::sync(
  self : WindowAxSync,
  win : NativeWindow,
  rt : @element.Runtime[State, Msg],
  now_ns : UInt64,
) -> Bool {
  if win.ax_check_inactivity(now_ns) {
    self.was_active = false
    self.pending_push = false
    self.retry_not_before_ns = 0UL
    self.last_pushed_fid = 0U
    self.last_pushed_focus = 0UL
    rt.set_ax_capture(false)
    rt.reset_ax_publish_baseline()
    return false
  }
  let active = win.ax_is_active()
  if !active {
    if self.was_active {
      self.was_active = false
      self.pending_push = false
      self.retry_not_before_ns = 0UL
      rt.set_ax_capture(false)
      rt.reset_ax_publish_baseline()
    }
    return false
  }
  let just_activated = !self.was_active
  if just_activated {
    self.was_active = true
    self.last_pushed_fid = 0U
    self.last_pushed_focus = 0UL
    self.retry_not_before_ns = 0UL
    rt.set_ax_capture(true)
    rt.reset_ax_publish_baseline()
  }
  // Honor failure backoff even across focus/frame updates so failed publishes never spin.
  if self.retry_not_before_ns > 0UL && now_ns < self.retry_not_before_ns {
    self.pending_push = true
    self.next_push_due_ns = self.retry_not_before_ns
    return false
  }
  let (acc_fid, fpk, is_stale) = rt.ax_snapshot_token()
  let focus_changed = fpk != self.last_pushed_focus
  let frame_changed = acc_fid != self.last_pushed_fid
  if !just_activated && !focus_changed && !frame_changed && !self.pending_push {
    return false
  }
  let throttle_ns : UInt64 = 100_000_000UL
  if is_stale {
    self.pending_push = true
    self.next_push_due_ns = now_ns + throttle_ns
    return false
  }
  let due_now = just_activated ||
    focus_changed ||
    self.last_push_ns == 0UL ||
    now_ns >= self.last_push_ns + throttle_ns
  if !due_now {
    self.pending_push = true
    self.next_push_due_ns = self.last_push_ns + throttle_ns
    return false
  }
  match rt.capture_ax_snapshot() {
    Some(snap) => {
      let pkt = rt.encode_next_ax_packet(
        snap,
        nbax_v2=self.nbax_v2,
        nbax_v3=self.nbax_v3,
        nbax_v4=self.nbax_v4,
      )
      if win.publish_ax_packet(pkt) {
        rt.commit_ax_publish_success(pkt.next_published_values)
        self.last_push_ns = now_ns
        self.last_pushed_fid = snap.frame_id
        self.last_pushed_focus = fpk
        self.pending_push = false
        self.retry_not_before_ns = 0UL
      } else {
        rt.reset_ax_publish_baseline()
        self.pending_push = true
        self.retry_not_before_ns = now_ns + 500_000_000UL
        self.next_push_due_ns = self.retry_not_before_ns
      }
      false
    }
    None => {
      self.pending_push = true
      self.next_push_due_ns = now_ns + throttle_ns
      true
    }
  }
}

///|
/// Clamp `cur_wait_ms` (`-1` = infinite) to respect trailing-edge push, backoff, or 30s check.
pub fn WindowAxSync::next_wait_ms(
  self : WindowAxSync,
  now_ns : UInt64,
  cur_wait_ms : Int32,
) -> Int32 {
  if self.pending_push {
    let rem_ms = if now_ns >= self.next_push_due_ns {
      1
    } else {
      ((self.next_push_due_ns - now_ns + 999_999UL) / 1_000_000UL)
      .to_int()
      .clamp(min=1, max=500)
    }
    if cur_wait_ms < 0 || rem_ms < cur_wait_ms {
      rem_ms
    } else {
      cur_wait_ms
    }
  } else if self.was_active {
    if cur_wait_ms < 0 || 5000 < cur_wait_ms {
      5000
    } else {
      cur_wait_ms
    }
  } else {
    cur_wait_ms
  }
}

///|
/// `@element.DialogPort` over non-blocking `IFileOpenDialog` / `IFileSaveDialog` worker STAs;
/// completion arrives as `HostCommand::DialogCompleted` through `poll_dispatch`.
pub struct WinDialogPort {
  priv app : AppContext
  priv windows : Map[UInt32, NativeWindow]
}

///|
pub fn WinDialogPort::new(app : AppContext) -> WinDialogPort {
  { app, windows: Map([]), }
}

///|
/// Make `win` addressable by its window id for `begin_file_dialog`.
pub fn WinDialogPort::register(
  self : WinDialogPort,
  win : NativeWindow,
) -> Unit {
  self.windows[win.window_id()] = win
}

///|
pub fn WinDialogPort::unregister(
  self : WinDialogPort,
  window_id : UInt32,
) -> Unit {
  self.windows.remove(window_id)
}

///|
pub impl @element.DialogPort for WinDialogPort with fn begin_file_dialog(
  self,
  window_id,
  kind,
  spec,
) {
  match self.windows.get(window_id) {
    Some(win) =>
      try begin_file_dialog(self.app, win, kind, spec) catch {
        _ => Err("dialog_begin_failed")
      } noraise {
        req => Ok(req)
      }
    None => Err("unknown_window")
  }
}

///|
pub impl @element.DialogPort for WinDialogPort with fn cancel_file_dialog(
  self,
  req_id,
) {
  self.app.cancel_file_dialog(req_id)
}
