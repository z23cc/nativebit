///|
/// Shell capabilities the single-window `run` actually wires; file dialogs, menus and extra
/// windows stay on the low-level API.
let run_shell_caps : UInt32 = @element.shell_cap_hover_pointer |
  @element.shell_cap_sync_clipboard |
  @element.shell_cap_reliable_ax_detection

///|
/// The Windows host exposes no display clock, so attempts are paced by a 60 Hz deadline.
/// Accepted frames additionally block in `Present(1, 0)` until vertical blank.
let run_frame_ns : UInt64 = 16_666_667UL

///|
#borrow(title_utf8)
extern "C" fn nb_win_window_create_standard(
  app_handle : Int64,
  title_utf8 : Bytes,
  title_len : Int32,
  width_pt : Int32,
  height_pt : Int32,
) -> Int64 = "nb_win_window_create_standard"

///|
priv struct RunHostPort {
  win : NativeWindow
}

///|
impl @element.HostOutboundPort for RunHostPort with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @element.HostOutboundPort for RunHostPort with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for RunHostPort with fn discard_ime(
  self,
  session_id,
) {
  self.win.discard_ime(session_id)
}

///|
impl @element.HostOutboundPort for RunHostPort with fn set_cursor(self, cursor) {
  self.win.set_cursor(cursor)
}

///|
impl @element.HostOutboundPort for RunHostPort with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
priv struct RunClipboard {}

///|
impl @element.ClipboardPort for RunClipboard with fn get_text(_self) {
  clipboard_get_text()
}

///|
impl @element.ClipboardPort for RunClipboard with fn set_text(_self, text) {
  clipboard_set_text(text)
}

///|
/// Same-generation `(width_px, height_px, scale)`, or `None` while the size is changing or empty.
fn read_run_metrics(win : NativeWindow) -> (Int32, Int32, Float)? {
  let gen_before = win.metrics_gen()
  let (w_px, h_px, scale) = win.metrics()
  guard win.metrics_gen() == gen_before && w_px > 0 && h_px > 0 && scale > 0.0 else {
    return None
  }
  Some((w_px, h_px, scale))
}

///|
/// Wait before the next poll: infinite when idle, otherwise until the next frame deadline.
/// Never zero: the native pump returns immediately at zero, which would spin a window whose
/// frames keep failing.
fn run_wait_ms(
  wants_frame : Bool,
  now_ns : UInt64,
  next_due_ns : UInt64,
) -> Int32 {
  if !wants_frame {
    -1
  } else if now_ns >= next_due_ns {
    1
  } else {
    ((next_due_ns - now_ns + 999_999UL) / 1_000_000UL)
    .to_int()
    .clamp(min=1, max=33)
  }
}

///|
/// Open one standard window, run `app` from `init` until the window is closed (close button,
/// Alt+F4) or the app is asked to quit (`WM_QUIT`), then release every host resource and return.
/// The process is never terminated here; the caller owns the exit code. Raises
/// `@element.WindowRunError` for an invalid size, a stalled or aborted renderer,
/// `@element.HostProtocolError` for a mismatched host library, and host or packet errors unchanged.
/// `nbax_v2=true` publishes accessibility as `NBAX` v2 (checkable roles) and raises
/// `ProtocolMismatch("NBAX", 2, 1)` before any window opens if the host lacks it.
/// `nbax_v3=true` publishes `NBAX` v3 (tabs, select and list box roles), wins over `nbax_v2`, and
/// is checked the same way before any window opens.
/// `nbax_v4=true` publishes `NBAX` v4 (tooltip, status and modal dialog roles), wins over both,
/// and is checked the same way before any window opens.
///
/// The Win32 modal sizing loop blocks the pump while the user drags a border: the window is
/// redrawn at its final size after the drag ends, not during it.
/// An optional nonblocking source is polled after input until it finishes.
pub fn[S, M] run(
  app : @element.App[S, M],
  init : S,
  frame_task? : (S) -> M?,
  source? : @element.WindowSource[S, M],
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> Unit raise {
  run_session(
    app,
    init,
    None,
    frame_task?,
    source?,
    title~,
    width~,
    height~,
    nbax_v2~,
    nbax_v3~,
    nbax_v4~,
  )
}

///|
/// Open a window with application commands and acknowledged clipboard writes.
/// The optional source follows the same polling contract as run.
/// An optional file inbox is bound to this window until it closes and is the only way it
/// accepts file drops.
pub fn[S, M] run_with_commands(
  app : @element.App[S, M],
  init : S,
  commands : @element.CommandBindings[S, M],
  frame_task? : (S) -> M?,
  source? : @element.WindowSource[S, M],
  files? : FileInbox,
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> Unit raise {
  run_session(
    app,
    init,
    Some(commands),
    frame_task?,
    source?,
    files?,
    title~,
    width~,
    height~,
    nbax_v2~,
    nbax_v3~,
    nbax_v4~,
  )
}

///|
fn[S, M] run_session(
  app : @element.App[S, M],
  init : S,
  commands : @element.CommandBindings[S, M]?,
  frame_task? : (S) -> M?,
  source? : @element.WindowSource[S, M],
  files? : FileInbox,
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool,
  nbax_v3~ : Bool,
  nbax_v4~ : Bool,
) -> Unit raise {
  @element.validate_window_size(width, height)
  @element.check_host_protocol(host_protocol_versions())
  let ctx = AppContext::new()
  defer ctx.destroy()
  if nbax_v4 {
    @element.check_nbax_v4(ctx.shell_caps())
  } else if nbax_v3 {
    @element.check_nbax_v3(ctx.shell_caps())
  } else if nbax_v2 {
    @element.check_nbax_v2(ctx.shell_caps())
  }
  let name = @utf8.encode(title)
  let handle = nb_win_window_create_standard(
    ctx.handle,
    name,
    name.length(),
    width,
    height,
  )
  guard handle != 0L else { raise WindowInitFailed }
  let win : NativeWindow = { handle, id: nb_host_window_id(handle), }
  defer win.destroy()
  if files is Some(inbox) {
    inbox.bind(ctx, win)
  }
  defer (if files is Some(inbox) { inbox.detach() })
  let shaper = WinTextShaper::for_window(ctx, win)
  let icons = WinIconPort::for_window(ctx, win)
  let host = RunHostPort::{ win, }
  let clipboard = RunClipboard::{ }
  win.show()
  let (w_pt, h_pt, scale) = match read_run_metrics(win) {
    Some((w_px, h_px, s)) =>
      (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
    None => (Float::from_int(width), Float::from_int(height), 1.0)
  }
  let rt = @element.Runtime::new(app, init, w_pt, h_pt, scale, frame_task?)
  defer rt.dispose(shaper, icons)
  defer win.set_frame_demand(false)
  rt.set_host_caps(ctx.caps())
  // The runtime sees NBAX bits only when this window opted in; each version implies the lower ones.
  let nbax_cap = if nbax_v4 {
    @element.shell_cap_nbax_v2 |
    @element.shell_cap_nbax_v3 |
    @element.shell_cap_nbax_v4
  } else if nbax_v3 {
    @element.shell_cap_nbax_v2 | @element.shell_cap_nbax_v3
  } else if nbax_v2 {
    @element.shell_cap_nbax_v2
  } else {
    0U
  }
  rt.set_shell_caps(ctx.shell_caps() & (run_shell_caps | nbax_cap))
  if commands is Some(bindings) {
    let available = (ctx.shell_caps() & @element.shell_cap_sync_clipboard) != 0U
    rt.enable_commands(bindings, copy=(_, text) => {
      if !available {
        Some(Unavailable)
      } else if nb_host_clipboard_write_system_utf16(text, text.length()) != 0 {
        Some(Done)
      } else {
        Some(Denied)
      }
    })
  }
  rt.set_primary_mod(ctx.primary_mod())
  rt.set_double_click_interval_ns(double_click_interval_ns())
  let session = @element.WindowSession::new(rt, win.window_id())
  defer {
    let tok = session.quit_token()
    if tok != 0UL {
      // The session honours the quit, so the pending token is confirmed before the context goes.
      let _ = ctx.confirm_quit(tok)
    }
  }
  let submit = fn(base : FixedArray[Byte], sidecar : FixedArray[Byte]) {
    win.submit_packet_ext(base, sidecar)
  }
  let metrics = fn() { read_run_metrics(win) }
  let mut next_due_ns = 0UL
  let mut attempt_gen = 0U
  let render = fn() -> Unit raise {
    let now = host_now_ns()
    let generation = win.metrics_gen()
    // A failed size may not resubmit before the next frame period; a new size may try at once.
    if session.unaccepted_rounds() > 0 &&
      generation == attempt_gen &&
      now < next_due_ns {
      return
    }
    next_due_ns = now + run_frame_ns
    attempt_gen = generation
    let _ = session.render(now, shaper, icons, host, clipboard, submit, metrics)
  }
  let ax = WindowAxSync::new(nbax_v2~, nbax_v3~, nbax_v4~)
  render()
  while !session.exit_requested() {
    let now_ns = host_now_ns()
    if ax.sync(win, rt, now_ns) {
      session.request_frame()
    }
    let wants = session.wants_frame()
    win.set_frame_demand(wants)
    let wait_ms = ax.next_wait_ms(
      now_ns,
      run_wait_ms(wants, now_ns, next_due_ns),
    )
    let wait_ms = if source is Some(src) {
      src.cap_wait_ms(wait_ms)
    } else {
      wait_ms
    }
    let wait_ms = if files is Some(inbox) {
      inbox.cap_wait_ms(wait_ms)
    } else {
      wait_ms
    }
    let batch = ctx.poll_dispatch(wait_ms~)
    if files is Some(inbox) {
      inbox.route(batch)
    }
    // Always acknowledge, even for the closing batch: the pump stops taking OS input while a
    // focus barrier is outstanding.
    ctx.ack_barrier(
      session.process(batch, host_now_ns(), shaper, icons, host, clipboard),
    )
    if session.exit_requested() {
      break
    }
    // Apply input first so a cancellation wins over a ready background result.
    if source is Some(src) && src.pump(rt) {
      session.request_frame()
    }
    let due = host_now_ns() >= next_due_ns || win.metrics_gen() != attempt_gen
    if due && session.wants_frame() {
      render()
    }
  }
}
