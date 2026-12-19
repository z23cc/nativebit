///|
/// Shell capabilities the single-window `run` actually wires; menus, dialogs, panels and extra
/// windows stay on the low-level API.
let run_shell_caps : UInt32 = @element.shell_cap_hover_pointer |
  @element.shell_cap_sf_symbols |
  @element.shell_cap_sync_clipboard |
  @element.shell_cap_reliable_ax_detection

///|
/// Nested dispatch batches drained by one live-resize callback before it renders.
let live_resize_max_batches : Int32 = 8

///|
/// Raise `@element.HostProtocolError` before any window opens when the host lacks the requested NBAX.
fn check_run_nbax(
  ctx : AppContext,
  nbax_v2 : Bool,
  nbax_v3 : Bool,
  nbax_v4 : Bool,
  nbax_v5 : Bool,
) -> Unit raise {
  if nbax_v5 {
    @element.check_nbax_v5(ctx.shell_caps())
  } else if nbax_v4 {
    @element.check_nbax_v4(ctx.shell_caps())
  } else if nbax_v3 {
    @element.check_nbax_v3(ctx.shell_caps())
  } else if nbax_v2 {
    @element.check_nbax_v2(ctx.shell_caps())
  }
}

///|
/// Shell capability bits for the highest requested NBAX version.
fn run_nbax_cap(
  nbax_v2 : Bool,
  nbax_v3 : Bool,
  nbax_v4 : Bool,
  nbax_v5 : Bool,
) -> UInt32 {
  if nbax_v5 {
    @element.shell_cap_nbax_v2 |
    @element.shell_cap_nbax_v3 |
    @element.shell_cap_nbax_v4 |
    @element.shell_cap_nbax_v5
  } else if nbax_v4 {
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
}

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
priv struct RunClock {
  mut last_tick : UInt64
  mut next_due_ns : UInt64
  mut frame_ns : UInt64
  mut metrics_gen : UInt32
}

///|
/// Wait before the next poll: infinite when idle, otherwise until the fallback frame deadline.
/// Never zero, so a window whose frames keep failing still sleeps between display ticks.
fn run_wait_ms(
  wants_frame : Bool,
  now_ns : UInt64,
  next_due_ns : UInt64,
  frame_ns : UInt64,
) -> Int32 {
  if !wants_frame {
    -1
  } else if now_ns >= next_due_ns {
    ((frame_ns + 999_999UL) / 1_000_000UL).to_int().clamp(min=4, max=33)
  } else {
    ((next_due_ns - now_ns + 999_999UL) / 1_000_000UL)
    .to_int()
    .clamp(min=1, max=33)
  }
}

///|
/// Open one standard window, run `app` from `init` until the window is closed or the app is asked to
/// quit (Cmd+Q), then release every host resource and return. The process is never terminated here;
/// the caller owns the exit code. Raises `@element.WindowRunError` for an invalid size, a stalled or
/// aborted renderer, `@element.HostProtocolError` for a mismatched host library, and host or packet
/// errors unchanged. `nbax_v2` to `nbax_v5` opt into NBAX v2, v3, v4 or v5 accessibility
/// packets (the highest set wins) and raise `@element.HostProtocolError` before opening the window
/// when the host lacks them.
/// An optional nonblocking source is polled after input until it finishes.
pub fn[S, M] run(
  app : @element.App[S, M],
  init : S,
  frame_task? : (S) -> M?,
  source? : @element.WindowSource[S, M],
  toolbar? : Toolbar[S, M],
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  nbax_v5~ : Bool = false,
) -> Unit raise {
  run_session(
    app,
    init,
    None,
    frame_task?,
    source?,
    toolbar?,
    title~,
    width~,
    height~,
    nbax_v2~,
    nbax_v3~,
    nbax_v4~,
    nbax_v5~,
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
  toolbar? : Toolbar[S, M],
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
  nbax_v5~ : Bool = false,
) -> Unit raise {
  run_session(
    app,
    init,
    Some(commands),
    frame_task?,
    source?,
    files?,
    toolbar?,
    title~,
    width~,
    height~,
    nbax_v2~,
    nbax_v3~,
    nbax_v4~,
    nbax_v5~,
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
  toolbar? : Toolbar[S, M],
  title~ : String,
  width~ : Int32,
  height~ : Int32,
  nbax_v2~ : Bool,
  nbax_v3~ : Bool,
  nbax_v4~ : Bool,
  nbax_v5~ : Bool,
) -> Unit raise {
  @element.validate_window_size(width, height)
  @element.check_host_protocol(host_protocol_versions())
  if parse_snapshot_args(@env.args()) is Some(req) {
    run_snapshot(
      app, init, req, width, height, nbax_v2, nbax_v3, nbax_v4, nbax_v5,
    )
    return
  }
  let bench = RunBench::from_env(host_now_ns())
  defer bench.emit_exit()
  let ctx = AppContext::new()
  defer ctx.destroy()
  check_run_nbax(ctx, nbax_v2, nbax_v3, nbax_v4, nbax_v5)
  let win = NativeWindow::new(ctx, string_to_utf8_bytes(title), width, height)
  defer win.destroy()
  if files is Some(inbox) {
    inbox.bind(ctx, win)
  }
  defer (if files is Some(inbox) { inbox.detach() })
  let peer = RunWindow::attach(
    ctx,
    win,
    app,
    init,
    width,
    height,
    frame_task,
    run_nbax_cap(nbax_v2, nbax_v3, nbax_v4, nbax_v5),
    toolbar,
  )
  let { shaper, icons, host, clipboard, session, clock, .. } = peer
  let rt = session.runtime()
  defer rt.dispose(shaper, icons)
  defer win.set_frame_demand(false)
  if commands is Some(bindings) {
    let available = (ctx.shell_caps() & @element.shell_cap_sync_clipboard) != 0U
    rt.enable_commands(bindings, copy=(_, text) => {
      if !available {
        Some(Unavailable)
      } else if clipboard_set_text(text) {
        Some(Done)
      } else {
        Some(Denied)
      }
    })
  }
  defer {
    let tok = session.quit_token()
    if tok != 0UL {
      // Clears the native pending token; `confirm_quit` would terminate the process.
      let _ = ctx.cancel_quit(tok)
    }
  }
  let submit = fn(base : FixedArray[Byte], sidecar : FixedArray[Byte]) {
    let result = win.submit_packet_ext(base, sidecar)
    bench.on_submit(result)
    result
  }
  let render = fn(tracking : Bool) -> Unit raise {
    peer.render(tracking, submit)
  }
  let resize_error : Ref[Error?] = Ref(None)
  // Runs inside AppKit's live-resize tracking: never blocks, never reinstalls itself, never tears
  // the window down. A close only sets the session flag; the first error is re-raised by the loop.
  let on_live_resize = fn() -> Unit {
    if resize_error.val is Some(_) || session.exit_requested() {
      return
    }
    try {
      for _i = 0; _i < live_resize_max_batches; _i = _i + 1 {
        let batch = ctx.poll_dispatch(wait_ms=0)
        if batch.items.is_empty() && batch.max_barrier_serial == 0UL {
          break
        }
        if files is Some(inbox) {
          inbox.route(batch)
        }
        ctx.ack_barrier(
          session.process(batch, host_now_ns(), shaper, icons, host, clipboard),
        )
        if session.exit_requested() {
          return
        }
        // Honor file barriers even while AppKit is in its tracking loop.
        if files is Some(_) && source is Some(src) && src.pump(rt) {
          session.request_frame()
        }
      }
      if session.wants_frame() {
        render(true)
      }
    } catch {
      err => resize_error.val = Some(err)
    }
  }
  let ax = WindowAxSync::new(nbax_v2~, nbax_v3~, nbax_v4~, nbax_v5~)
  render(false)
  bench.emit_live("start", ctx, win, rt)
  defer bench.emit_live("stop", ctx, win, rt)
  while !session.exit_requested() {
    let now_ns = host_now_ns()
    if bench.sample_due(now_ns) {
      bench.emit_live("sample", ctx, win, rt)
    }
    bench.drive(win, now_ns, clock.frame_ns)
    if ax.sync(win, rt, now_ns) {
      session.request_frame()
    }
    let wants = session.wants_frame()
    win.set_frame_demand(wants)
    let wait_ms = bench.cap_wait_ms(
      now_ns,
      ax.next_wait_ms(
        now_ns,
        run_wait_ms(wants, now_ns, clock.next_due_ns, clock.frame_ns),
      ),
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
    let batch = ctx.poll_dispatch(wait_ms~, on_live_resize~)
    if resize_error.val is Some(err) {
      raise err
    }
    if files is Some(inbox) {
      inbox.route(batch)
    }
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
    if clock.due(win) && session.wants_frame() {
      render(false)
    }
  }
}

///|
priv struct RunWindow[S, M] {
  shaper : MacosTextShaper
  icons : MacosIconPort
  host : RunHostPort
  clipboard : RunClipboard
  session : @element.WindowSession[S, M]
  clock : RunClock
  toolbar : Toolbar[S, M]?
}

///|
fn[S, M] RunWindow::attach(
  ctx : AppContext,
  win : NativeWindow,
  app : @element.App[S, M],
  init : S,
  width : Int32,
  height : Int32,
  task : ((S) -> M?)?,
  caps : UInt32,
  toolbar : Toolbar[S, M]?,
) -> RunWindow[S, M] raise HostError {
  if toolbar is Some(bar) {
    bar.install(win, init)
  }
  let shaper = MacosTextShaper::for_window(ctx, win)
  let icons = MacosIconPort::for_window(ctx, win)
  let host = RunHostPort::{ win, }
  let clipboard = RunClipboard::{ }
  win.show()
  let (w_pt, h_pt, scale) = match read_run_metrics(win) {
    Some((w_px, h_px, s)) =>
      (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
    None => (Float::from_int(width), Float::from_int(height), 1.0)
  }
  let rt = @element.Runtime::new(app, init, w_pt, h_pt, scale, frame_task?=task)
  rt.set_host_caps(ctx.caps())
  rt.set_shell_caps(ctx.shell_caps() & (run_shell_caps | caps))
  rt.set_primary_mod(ctx.primary_mod())
  rt.set_double_click_interval_ns(double_click_interval_ns())
  let session = @element.WindowSession::new(
    rt,
    win.window_id(),
    on_toolbar?=toolbar.map(bar => (state, index) => bar.activate(state, index)),
  )
  let clock : RunClock = {
    last_tick: 0UL,
    next_due_ns: 0UL,
    frame_ns: 0UL,
    metrics_gen: 0U,
  }
  { shaper, icons, host, clipboard, session, clock, toolbar, }
}

///|
fn[S, M] RunWindow::render(
  self : RunWindow[S, M],
  tracking : Bool,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> Unit raise {
  let { shaper, icons, host, clipboard, session, clock, .. } = self
  let win = host.win
  let metrics = fn() { read_run_metrics(win) }
  let now = host_now_ns()
  let generation = win.metrics_gen()
  // The tracking observer may wake every 8 ms. Only a new drawable size
  // gets a first attempt before the previous size's retry deadline.
  if session.unaccepted_rounds() > 0 &&
    generation == clock.metrics_gen &&
    now < clock.next_due_ns {
    if tracking {
      win.set_frame_demand(true)
    }
    return
  }
  let fps = win.max_fps()
  clock.frame_ns = 1_000_000_000UL /
    (if fps > 0 { fps } else { 60 }).to_uint64()
  clock.next_due_ns = now + clock.frame_ns
  clock.last_tick = win.display_tick_serial()
  clock.metrics_gen = generation
  let _ = session.render(now, shaper, icons, host, clipboard, submit, metrics)
  if self.toolbar is Some(bar) {
    toolbar_enable(win.handle, bar.enabled(session.runtime().state()))
  }
}

///|
fn RunClock::due(self : RunClock, win : NativeWindow) -> Bool {
  let tick = win.display_tick_serial()
  let tick_now = host_now_ns()
  if tick > 0UL {
    // A stalled link can keep reporting its last nonzero serial. Allow one
    // interval of jitter before falling back to the deadline.
    tick != self.last_tick || tick_now >= self.next_due_ns + self.frame_ns
  } else {
    tick_now >= self.next_due_ns
  }
}
