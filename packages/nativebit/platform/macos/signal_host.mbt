///|
extern "C" fn nb_host_window_set_file_drop(
  window_handle : Int64,
  enabled : Int32,
) -> Int32 = "nb_host_window_set_file_drop"

///|
/// Nested dispatch batches drained by one live-resize callback before it renders.
let live_resize_max_batches : Int32 = 8

///|
/// The macOS window behind the shared `@signal_host.SignalHost` loop.
pub using @signal_host {trait SignalWindowPort}

///|
/// The macOS name of the shared Signal host loop.
pub type SignalMacHost = @signal_host.SignalHost

///|
pub impl SignalWindowPort for NativeWindow with fn submit(self, bytes) {
  self.with_popups(() => self.submit_packet(bytes))
}

///|
pub impl SignalWindowPort for NativeWindow with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  NativeWindow::sync_ime_model(
    self, active, session, seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
pub impl SignalWindowPort for NativeWindow with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  NativeWindow::sync_ime_geometry(self, session, caret, rect)
}

///|
pub impl SignalWindowPort for NativeWindow with fn discard_ime(self, session) {
  NativeWindow::discard_ime(self, session)
}

///|
pub impl SignalWindowPort for NativeWindow with fn write_clipboard(_, text) {
  clipboard_set_text(text) |> ignore
}

///|
pub impl SignalWindowPort for NativeWindow with fn request_copy(_, text, done) {
  done(if clipboard_set_text(text) { Done } else { Denied })
}

///|
pub impl SignalWindowPort for NativeWindow with fn read_clipboard(_) {
  clipboard_get_text()
}

///|
pub impl SignalWindowPort for NativeWindow with fn write_clip(_, clip) {
  clipboard_set_rich(clip.text, clip.html) |> ignore
}

///|
pub impl SignalWindowPort for NativeWindow with fn read_clip(_) {
  let (text, html) = clipboard_get_rich()
  { text, html, }
}

///|
#borrow(png, paths, text)
extern "C" fn write_data(
  handle : Int64,
  kind : Int32,
  png : Bytes,
  n : Int32,
  paths : String,
  units : Int32,
  text : String,
  len : Int32,
) -> Int32 = "nb_host_transfer"

///|
pub impl SignalWindowPort for NativeWindow with fn transfer(
  self,
  kind,
  png,
  paths,
  text,
) {
  let n = png.length()
  let units = paths.length()
  write_data(self.handle, kind, png, n, paths, units, text, text.length())
}

///|
#borrow(out)
extern "C" fn read_data(
  out : FixedArray[Byte],
  cap : Int32,
  limit : Int32,
) -> Int32 = "nb_host_clipboard_get_data"

///|
pub impl SignalWindowPort for NativeWindow with fn read_clip_data(_) {
  @clip_codec.read_data(
    read_data,
    @signal.MAX_CLIP_BYTES,
    bytes => @signal.Png(bytes),
    paths => @signal.Files(paths),
  )
}

///|
pub impl SignalWindowPort for NativeWindow with fn ax_active(self) {
  self.ax_is_active()
}

///|
pub impl SignalWindowPort for NativeWindow with fn ax_expire(self, now_ns) {
  NativeWindow::ax_check_inactivity(self, now_ns)
}

///|
pub impl SignalWindowPort for NativeWindow with fn now_ns(_) {
  host_now_ns()
}

///|
#borrow(text, marks, lines, boxes)
extern "C" fn stage_ax_text(
  window : Int64,
  rev : UInt32,
  id : UInt64,
  text : String,
  length : Int32,
  focus : Int32,
  upstream : Int32,
  marks : FixedArray[Byte],
  lines : FixedArray[Int32],
  count : Int32,
  boxes : FixedArray[Int32],
  words : Int32,
  start : Int32,
  removed : Int32,
  inserted : Int32,
) -> Int32 = "nb_host_window_ax_text_v1"

///|
pub impl SignalWindowPort for NativeWindow with fn encode_ax(
  self,
  driver,
  rev,
  baseline,
) {
  driver.encode_ax_text_v1(rev, baseline, (stamp, t) => {
    let (a, b, c) = t.splice
    stage_ax_text(
      self.handle,
      stamp,
      t.id,
      t.value,
      t.value.length(),
      t.focus,
      if t.upstream {
        1
      } else {
        0
      },
      t.marks,
      t.lines,
      t.lines.length(),
      t.boxes,
      t.boxes.length(),
      a,
      b,
      c,
    ) ==
    1
  })
}

///|
pub impl SignalWindowPort for NativeWindow with fn publish_ax(self, bytes, rev) {
  let flags = bytes[28].to_uint() |
    (bytes[29].to_uint() << 8) |
    (bytes[30].to_uint() << 16) |
    (bytes[31].to_uint() << 24)
  self.publish_ax_packet({
    bytes,
    rev,
    external_values: [],
    next_published_values: Map([]),
    tree_truncated: (flags & 0x80000000U) != 0U,
    str_truncated: (flags & 0x40000000U) != 0U,
  })
}

///|
pub impl SignalWindowPort for NativeWindow with fn window_id(self) {
  NativeWindow::window_id(self)
}

///|
pub impl SignalWindowPort for NativeWindow with fn drag_picker(self) {
  Some(@effects.drag_picker(self.handle))
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_file_hover(self, cb) {
  @effects.file_hover(self.handle, cb)
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_file_drop(self, enabled) {
  let _ = nb_host_window_set_file_drop(self.handle, if enabled { 1 } else { 0 })
}

///|
pub impl SignalWindowPort for NativeWindow with fn supports_ext(_self) {
  true
}

///|
pub impl SignalWindowPort for NativeWindow with fn submit_ext(
  self,
  base_bytes,
  sidecar_bytes,
  _required_caps,
  _metrics_gen,
) {
  self.with_popups(() => self.submit_packet_ext(base_bytes, sidecar_bytes))
}

///|
pub impl SignalWindowPort for NativeWindow with fn metrics_gen(self) {
  NativeWindow::metrics_gen(self)
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_cursor(self, cursor) {
  NativeWindow::set_cursor(self, cursor)
}

///|
pub impl SignalWindowPort for NativeWindow with fn titlebar_insets(self) {
  let (height, safe_left, safe_right) = self.caption_insets()
  { height, safe_left, safe_right, }
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  NativeWindow::set_drag_rects(self, metrics_gen, rects)
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_resize_regions(
  self,
  metrics_gen,
  regions,
) {
  NativeWindow::set_resize_regions(
    self,
    metrics_gen,
    regions.map(p => (p.0.code(), p.1)),
  )
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_menu(
  self,
  bytes,
  revision,
) {
  if self.handle == 0L {
    return false
  }
  if revision != 0UL && revision == self.last_menu_revision {
    return true
  }
  if self.set_menu_raw(bytes) {
    self.last_menu_revision = revision
    true
  } else {
    false
  }
}

///|
pub impl SignalWindowPort for NativeWindow with fn popup_context_menu(
  self,
  bytes,
  trigger_seq_id,
  x_pt,
  y_pt,
) {
  if self.handle == 0L {
    return false
  }
  nb_host_menu_popup(
    self.handle,
    bytes,
    bytes.length(),
    x_pt,
    y_pt,
    trigger_seq_id,
  ) ==
  1
}

///|
/// The Signal window's file dialogs: `NSOpenPanel` / `NSSavePanel` sheets on that one window.
/// Any other window id is refused.
priv struct SignalDialogPort {
  ctx : AppContext
  win : NativeWindow
}

///|
impl @host.DialogPort for SignalDialogPort with fn begin_file_dialog(
  self,
  window_id,
  kind,
  spec,
) {
  guard window_id != 0U && window_id == self.win.window_id() else {
    return Err("unknown_window")
  }
  try self.ctx.begin_file_dialog(self.win, kind, spec) catch {
    _ => Err("dialog_begin_failed")
  } noraise {
    req => Ok(req)
  }
}

///|
impl @host.DialogPort for SignalDialogPort with fn cancel_file_dialog(
  self,
  req_id,
) {
  self.ctx.cancel_file_dialog(req_id)
}

///|
/// Opens one window and runs `host` in it until the window closes, then
/// closes the host and releases the window. The bundle must already be
/// loaded; it is mounted on the first step. With `--nb-snapshot` first on the
/// command line it opens no window and writes the first frame as a PNG instead
/// (see `parse_snapshot_args`).
///
/// `toolbar` is installed before the window shows and its enabled mask follows the app each turn.
/// `on_close` is asked before a close or Cmd+Q ends the run (`SignalHost::new`); a refused quit
/// request is cancelled at once, and the app ends the run later with `request_exit`. `on_turn`
/// runs after every turn's input and step, live resize included.
pub fn run_signal(
  host : @runtime_abi.RuntimeHost,
  title~ : String = "NativeBit",
  unified_titlebar~ : Bool = false,
  width~ : Int32 = 900,
  height~ : Int32 = 600,
  toolbar? : SignalToolbar,
  on_window? : (AppContext, NativeWindow) -> Unit raise,
  on_close? : () -> Bool,
  on_menu_command? : (UInt32, UInt64, UInt32) -> Unit,
  on_turn? : (SignalMacHost) -> Unit,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  @signal_host.validate_window_size(width, height)
  @host.check_host_protocol(host_protocol_versions())
  if parse_snapshot_args(@env.args()) is Some(req) {
    run_signal_snapshot(host, req, width, height)
    return
  }
  let bench = RunBench::from_env(host_now_ns())
  defer bench.emit_exit()
  let ctx = AppContext::new()
  defer ctx.destroy()
  let drain = services.map(f => ctx.attach_services(f))
  // `SignalMacHost` publishes NBAX v7 packets and takes AX actions by their
  // `packed_id` from the dispatch ledger.
  @host.check_nbax_v7(ctx.shell_caps())
  let win = NativeWindow::new(ctx, string_to_utf8_bytes(title), width, height)
  defer win.destroy()
  let shaper = MacosTextShaper::for_window(ctx, win)
  // Keymaps resolve `Mod` when they are bound, so this precedes the mount.
  host.driver().set_primary_mod(ctx.primary_mod())
  @signal_desktop.install_pointer_lock(
    host.driver(),
    win.window_id(),
    ctx.window_port(),
  )
  install_dictionary(host.driver(), win.window_id(), ctx.window_port())
  host.driver().set_haptic_output(haptic)
  // Installed before the driver binds the window, so a refused toolbar leaves nothing bound.
  if toolbar is Some(bar) {
    bar.install(win)
  }
  if on_window is Some(install) {
    install(ctx, win)
  }
  // One window per driver: an open one is refused before this one shows (rule K).
  guard host
    .driver()
    .bind_window(win.window_id(), dialogs=SignalDialogPort::{ ctx, win, }) else {
    raise @signal_host.DriverInUse
  }
  host
  .driver()
  .set_surface_host(
    Some(signal_surface_host(ctx, () => window_scale(win), window=win)),
  )
  if unified_titlebar {
    win.set_unified_titlebar(true)
  }
  win.install_popups(host)
  win.show()
  let (w_px, h_px, s) = win.metrics()
  let (width_pt, height_pt, scale) = if w_px > 0 && h_px > 0 && s > 0.0 {
    (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
  } else {
    (Float::from_int(width), Float::from_int(height), 1.0)
  }
  let mac = SignalMacHost::new(
    host,
    unified_titlebar~,
    win,
    width_pt~,
    height_pt~,
    scale~,
    on_close?,
    // Clears the native pending token so the next Cmd+Q asks again.
    cancel_quit=token => ctx.cancel_quit(token) |> ignore,
    on_toolbar_action?=toolbar.map(bar => index => bar.activate(index)),
    on_menu_command?,
  )
  // The mask follows whatever the turn changed, `on_turn` included.
  let after_turn = fn() {
    if on_turn is Some(f) {
      f(mac)
    }
    if toolbar is Some(bar) {
      bar.sync(win)
    }
  }
  // Open sheets are cancelled while the window and its context still exist.
  defer mac.shutdown() |> ignore
  defer {
    let token = mac.quit_token()
    if token != 0UL {
      // The window closes itself; `confirm_quit` would end the process here.
      ctx.accept_quit(token) |> ignore
    }
  }
  defer win.set_frame_demand(false)
  // The one place a step runs, in the loop and inside live resize alike, so each submit is
  // counted once by the bench and once toward `SubmitStalled`.
  let step = fn() raise {
    win.sync_popups()
    let fps = win.max_fps()
    let frame_ns = 1_000_000_000UL /
      (if fps > 0 { fps } else { 60 }).to_uint64()
    if mac.step_paced(shaper, generation=win.metrics_gen(), frame_ns~)
      is Some({ submitted: Some(result), .. }) {
      bench.on_submit(result)
    }
    mac.check_stall()
  }
  let resize_error : Ref[Error?] = Ref(None)
  let in_resize = Ref(false)
  let resize_demand = Ref(false)
  // AppKit runs this inside its live-resize tracking loop, where the main loop below is
  // suspended. It never blocks, never reinstalls itself and never tears the window down: a
  // close only sets the exit flag, and the first error is re-raised once the poll returns.
  let on_live_resize = fn() -> Unit {
    if in_resize.val || resize_error.val is Some(_) || mac.exit_requested() {
      return
    }
    in_resize.val = true
    @signal.turn_stage(Input) |> ignore
    defer @signal.turn_stage(Idle) |> ignore
    try {
      for _i = 0; _i < live_resize_max_batches; _i = _i + 1 {
        let batch = ctx.poll_dispatch(wait_ms=0)
        if batch.items.is_empty() && batch.max_barrier_serial == 0UL {
          break
        }
        ctx.ack_barrier(mac.process(batch))
        if mac.exit_requested() {
          break
        }
      }
      @signal.turn_stage(App) |> ignore
      if !mac.exit_requested() && mac.needs_frame() {
        step()
      }
      after_turn()
      // AppKit clears the tick's frame request first; this asks for the next one.
      let demand = mac.needs_frame()
      win.set_frame_demand(demand)
      resize_demand.val = resize_demand.val || demand
    } catch {
      err => resize_error.val = Some(err)
    }
    in_resize.val = false
  }
  @signal.turn_stage(App) |> ignore
  defer @signal.turn_stage(Idle) |> ignore
  step()
  after_turn()
  bench.emit_signal("start", ctx, win, host)
  defer bench.emit_signal("stop", ctx, win, host)
  while !mac.exit_requested() {
    let mut wait_ms = mac.wait_ms()
    if bench.next_deadline_ns() != 0UL {
      let now = host_now_ns()
      if bench.sample_due(now) {
        bench.emit_signal("sample", ctx, win, host)
      }
      let frame_ns = if bench.scroll_pt > 0.0 {
        let fps = win.max_fps()
        1_000_000_000UL / (if fps > 0 { fps } else { 60 }).to_uint64()
      } else {
        0UL
      }
      bench.drive(win, now, frame_ns)
      wait_ms = bench.cap_wait_ms(now, wait_ms)
    }
    // Commands and AX actions arrive through the same ordered ledger as
    // events; a plain event poll would fail on the first one.
    @signal.turn_stage(Idle) |> ignore
    let batch = ctx.poll_dispatch(wait_ms~, on_live_resize~)
    if resize_error.val is Some(err) {
      raise err
    }
    if resize_demand.val {
      // The loop paces itself with `wait_ms`; the display link was only for the tracking loop.
      resize_demand.val = false
      win.set_frame_demand(false)
    }
    @signal.turn_stage(Input) |> ignore
    ctx.ack_barrier(mac.process(batch))
    @signal.turn_stage(App) |> ignore
    if mac.exit_requested() {
      break
    }
    if drain is Some(f) {
      f()
    }
    step()
    after_turn()
  }
}

///|
pub impl SignalWindowPort for NativeWindow with fn set_unified_titlebar(
  self,
  enabled,
) {
  NativeWindow::set_unified_titlebar(self, enabled)
}

///|
pub impl SignalWindowPort for NativeWindow with fn window_maximized(self) {
  nb_macos_window_action(self.handle, 0) != 0
}

///|
pub impl SignalWindowPort for NativeWindow with fn minimize_window(self) {
  nb_macos_window_action(self.handle, 1) != 0
}

///|
pub impl SignalWindowPort for NativeWindow with fn toggle_maximize_window(self) {
  nb_macos_window_action(self.handle, 2) != 0
}

///|
pub impl SignalWindowPort for NativeWindow with fn close_window(self) {
  nb_macos_window_action(self.handle, 3) != 0
}
