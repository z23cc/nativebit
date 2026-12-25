///|
/// A Win32 window as the shared Signal host loop sees it.
struct SignalWinWindow {
  win : @win.NativeWindow
  app : @win.AppContext?
  system_caption : (() -> @signal_core.TitlebarInsets)?
}

///|
/// With `app`, a frame refused because the graphics device is gone asks for a new one, and the
/// loop's next submit draws on it.
pub fn SignalWinWindow::new(
  win : @win.NativeWindow,
  app? : @win.AppContext,
  system_caption? : () -> @signal_core.TitlebarInsets,
) -> SignalWinWindow {
  { win, app, system_caption, }
}

///|
fn SignalWinWindow::recover_lost_device(self : SignalWinWindow) -> Unit {
  if self.app is Some(app) && !app.d3d11_available() {
    app.recover_device() |> ignore
  }
}

///|
pub fn SignalWinWindow::window(self : SignalWinWindow) -> @win.NativeWindow {
  self.win
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn submit(
  self,
  bytes,
) {
  let result = self.win.submit_packet(bytes)
  if result is Retry {
    self.recover_lost_device()
  }
  result
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn sync_ime_model(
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
  self.win.sync_ime_model(
    active, session, seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  self.win.sync_ime_geometry(session, caret, rect)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn discard_ime(
  self,
  session,
) {
  self.win.discard_ime(session)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn write_clipboard(
  _,
  text,
) {
  @win.clipboard_set_text(text) |> ignore
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn request_copy(
  _,
  text,
  done,
) {
  done(if @win.clipboard_set_text(text) { Done } else { Denied })
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn read_clipboard(
  _,
) {
  @win.clipboard_get_text()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn write_clip(
  _,
  clip,
) {
  @win.clipboard_set_rich(clip.text, clip.html) |> ignore
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn read_clip(_) {
  let (text, html) = @win.clipboard_get_rich()
  { text, html, }
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn transfer(
  self,
  kind,
  png,
  paths,
  text,
) {
  self.win.transfer(kind, png, paths, text)
}

///|
#borrow(out)
extern "C" fn read_data(
  out : FixedArray[Byte],
  cap : Int32,
  limit : Int32,
) -> Int32 = "nb_host_clipboard_get_data"

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn read_clip_data(
  _,
) {
  @clip_codec.read_data(
    read_data,
    @signal_core.MAX_CLIP_BYTES,
    bytes => @signal_core.Png(bytes),
    paths => @signal_core.Files(paths),
  )
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn ax_active(
  self,
) {
  self.win.ax_is_active()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn ax_expire(
  self,
  now_ns,
) {
  self.win.ax_check_inactivity(now_ns)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn now_ns(_) {
  @win.host_now_ns()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn encode_ax(
  self,
  driver,
  rev,
  baseline,
) {
  driver.encode_ax_text_v1(rev, baseline, (stamp, t) => {
    self.win.stage_text(stamp, t)
  })
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn publish_ax(
  self,
  bytes,
  rev,
) {
  let flags = bytes[28].to_uint() |
    (bytes[29].to_uint() << 8) |
    (bytes[30].to_uint() << 16) |
    (bytes[31].to_uint() << 24)
  self.win.publish_ax_packet({
    bytes,
    rev,
    external_values: [],
    next_published_values: Map([]),
    tree_truncated: (flags & @host.nbax_rev_flag_tree_truncated) != 0U,
    str_truncated: (flags & @host.nbax_rev_flag_str_truncated) != 0U,
  })
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn window_id(
  self,
) {
  self.win.window_id()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_file_hover(
  self,
  cb,
) {
  self.win.set_file_hover(cb)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn drag_picker(
  self,
) {
  Some(self.win.drag_picker())
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_file_drop(
  self,
  enabled,
) {
  self.win.set_file_drop(enabled)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn supports_ext(
  _self,
) {
  true
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn submit_ext(
  self,
  base_bytes,
  sidecar_bytes,
  _required_caps,
  _metrics_gen,
) {
  let result = self.win.submit_packet_ext(base_bytes, sidecar_bytes)
  if result is Retry {
    self.recover_lost_device()
  }
  result
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn metrics_gen(
  self,
) {
  self.win.metrics_gen()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_cursor(
  self,
  cursor,
) {
  self.win.set_cursor(cursor)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn titlebar_insets(
  self,
) {
  if self.system_caption is Some(f) {
    return f()
  }
  let (height, safe_left) = self.win.titlebar_insets()
  { height, safe_left, safe_right: 0.0, }
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
/// The Signal window's file dialogs: non-blocking `IFileOpenDialog` / `IFileSaveDialog` owned
/// by that one window. Any other window id is refused.
priv struct SignalDialogPort {
  ctx : @win.AppContext
  win : @win.NativeWindow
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
  try
    self.ctx.begin_file_dialog_wire(
      self.win,
      kind.to_wire_u32(),
      @dialog_codec.encode_file_dialog_spec(spec),
    )
  catch {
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
/// The Windows host exposes no display clock, so resubmits after a refused frame wait one 60 Hz
/// period.
const SIGNAL_FRAME_NS : UInt64 = 16_666_667UL

///|
/// Same-generation `(width_px, height_px, scale)`, or `None` while the size is changing or empty.
fn read_metrics(win : @win.NativeWindow) -> (Int32, Int32, Float)? {
  let gen_before = win.metrics_gen()
  let (w_px, h_px, scale) = win.metrics()
  guard win.metrics_gen() == gen_before && w_px > 0 && h_px > 0 && scale > 0.0 else {
    return None
  }
  Some((w_px, h_px, scale))
}

///|
/// Sample before entering Win32 so WM_QUERYENDSESSION never re-enters the app.
fn shutdown_sync(ctx : @win.AppContext, read : (() -> String)?) -> () -> Unit {
  guard read is Some(reason) else { return () => () }
  let mut previous = ""
  fn() {
    let current = reason()
    if current != previous {
      ctx.set_shutdown_reason(current)
      previous = current
    }
  }
}

///|
/// Opens one standard window and runs `host` in it until the window closes (close button,
/// Alt+F4) or the app is asked to quit, then closes the host and releases the window. The
/// bundle must already be loaded; it is mounted on the first step. Raises
/// `@host.HostProtocolError` for a mismatched host library or one without NBAX v7, and host
/// errors unchanged. Return a nonempty `shutdown_reason` while ending the session would
/// lose work. An empty reason lets Windows end the session without asking `on_close`.
pub fn run_signal(
  host : @runtime_abi.RuntimeHost,
  title~ : String = "NativeBit",
  unified_titlebar~ : Bool = false,
  width~ : Int32 = 900,
  height~ : Int32 = 600,
  on_close? : () -> Bool,
  shutdown_reason? : () -> String,
  on_menu_command? : (UInt32, UInt64, UInt32) -> Unit,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  @signal_host.validate_window_size(width, height)
  @host.check_host_protocol(@win.host_protocol_versions())
  let ctx = @win.AppContext::new()
  defer ctx.destroy()
  let sync_reason = shutdown_sync(ctx, shutdown_reason)
  let drain = services.map(f => ctx.attach_services(f))
  // `SignalHost` publishes NBAX v7 packets and takes AX actions by their `packed_id` from the
  // dispatch ledger.
  @host.check_nbax_v7(ctx.shell_caps())
  let win = @win.NativeWindow::standard(ctx, title, width, height)
  defer win.destroy()
  let shaper = @win.WinTextShaper::for_window(ctx, win)
  // Keymaps resolve `Mod` when they are bound, so this precedes the mount.
  host.driver().set_primary_mod(ctx.primary_mod())
  @signal_desktop.install_pointer_lock(
    host.driver(),
    win.window_id(),
    ctx.window_port(),
  )
  // One window per driver: an open one is refused before this one shows (rule K).
  guard host
    .driver()
    .bind_window(win.window_id(), dialogs=SignalDialogPort::{ ctx, win, }) else {
    raise @signal_host.DriverInUse
  }
  host.driver().set_surface_host(Some(signal_surface_host(ctx, win)))
  if unified_titlebar {
    win.set_unified_titlebar(true)
  }
  win.install_popups(host)
  win.show()
  let port = SignalWinWindow::new(win, app=ctx)
  let sig = match read_metrics(win) {
    Some((w_px, h_px, s)) =>
      @signal_host.SignalHost::new(
        host,
        port,
        unified_titlebar~,
        width_pt=Float::from_int(w_px) / s,
        on_close?,
        cancel_quit=token => ctx.cancel_quit(token) |> ignore,
        height_pt=Float::from_int(h_px) / s,
        scale=s,
        on_menu_command?,
      )
    None =>
      @signal_host.SignalHost::new(
        host,
        port,
        unified_titlebar~,
        width_pt=Float::from_int(width),
        on_close?,
        cancel_quit=token => ctx.cancel_quit(token) |> ignore,
        height_pt=Float::from_int(height),
        on_menu_command?,
      )
  }
  // Open dialogs are cancelled while the window and its context still exist.
  defer sig.shutdown() |> ignore
  defer win.set_frame_demand(false)
  defer {
    let token = sig.quit_token()
    if token != 0UL {
      // The run honours the quit, so the pending token is confirmed before the context goes.
      ctx.confirm_quit(token) |> ignore
    }
  }
  // A bundle that cannot mount, or a window that keeps turning frames down, ends the run; the
  // deferred cleanup still runs.
  let step = fn() raise {
    win.sync_popups()
    sig.step_paced(
      shaper,
      generation=win.metrics_gen(),
      frame_ns=SIGNAL_FRAME_NS,
    )
    |> ignore
    sig.check_mount()
    sig.check_stall()
  }
  @signal_core.turn_stage(App) |> ignore
  defer @signal_core.turn_stage(Idle) |> ignore
  step()
  while !sig.exit_requested() {
    win.set_frame_demand(sig.needs_frame())
    // Commands and AX actions arrive through the same ordered ledger as events. Always
    // acknowledge, even for the closing batch: the pump stops taking OS input while a focus
    // barrier is outstanding.
    sync_reason()
    @signal_core.turn_stage(Idle) |> ignore
    let batch = ctx.poll_dispatch(wait_ms=sig.wait_ms())
    @signal_core.turn_stage(Input) |> ignore
    ctx.ack_barrier(sig.process(batch))
    @signal_core.turn_stage(App) |> ignore
    if sig.exit_requested() {
      break
    }
    if drain is Some(f) {
      f()
    }
    step()
  }
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_unified_titlebar(
  self,
  enabled,
) {
  self.win.set_unified_titlebar(enabled)
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn draws_window_controls(
  self,
) {
  self.system_caption is None
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_window_controls(
  self,
  gen,
  controls,
) {
  self.win.set_window_controls(
    gen,
    controls.map(pair => {
      let kind : Float = match pair.0 {
        Minimize => 1
        Maximize => 2
        Close => 3
      }
      (kind, pair.1)
    }),
  )
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn set_resize_regions(
  self,
  gen,
  regions,
) {
  self.win.set_resize_regions(
    gen,
    regions.map(pair => (Float::from_int(pair.0.code()), pair.1)),
  )
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn window_maximized(
  self,
) {
  self.win.window_maximized()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn minimize_window(
  self,
) {
  self.win.minimize_window()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn toggle_maximize_window(
  self,
) {
  self.win.toggle_maximize_window()
}

///|
pub impl @signal_host.SignalWindowPort for SignalWinWindow with fn close_window(
  self,
) {
  self.win.close_window()
}
