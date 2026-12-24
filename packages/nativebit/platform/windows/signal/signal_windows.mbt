///|
/// Runs Signal windows on one Win32 ledger until the last window and hold are gone or the app is asked to
/// quit (`@signal_desktop.drive`). `start` opens the first windows and `on_turn` runs after each
/// turn's input and steps; only they may open and close windows. Windows share the resource
/// domain. An `AuxPanel` does not activate and is closed with its owner by the group, and
/// a requested toolbar is not drawn. `warp` renders through WARP, for machines without a GPU.
///
/// `on_app_menu` gets application menu commands (`MenuCommand(0, rev, item)`); without it they
/// go to the primary window. `on_window_error` hears a window that stalled and was closed
/// alone; a stalled primary or last window ends the run with its error.
///
/// `on_window` sees each native window once it is created and before it is shown. A raise
/// closes the window and fails its `open`. Return a nonempty `shutdown_reason` while any
/// window risks losing work. An empty reason allows session end without a close vote.
pub fn run_signal_windows(
  start : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_turn? : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_app_menu? : (UInt64, UInt32) -> Unit,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
  warp~ : Bool = false,
  shutdown_reason? : () -> String,
  on_window? : (
    @win.AppContext,
    @win.NativeWindow,
    @signal_desktop.WindowRequest,
  ) -> Unit raise,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  @host.check_host_protocol(@win.host_protocol_versions())
  let ctx = if warp {
    @win.AppContext::new_warp()
  } else {
    @win.AppContext::new()
  }
  defer ctx.destroy()
  let sync_reason = shutdown_sync(ctx, shutdown_reason)
  let drain = services.map(f => ctx.attach_services(f))
  // Signal windows publish NBAX v7 packets and take AX actions by their `packed_id`.
  @host.check_nbax_v7(ctx.shell_caps())
  @signal_desktop.drive(
    start,
    on_turn=manager => {
      if drain is Some(f) {
        f()
      }
      if on_turn is Some(f) {
        f(manager)
      }
    },
    window_port=ctx.window_port(),
    create=req => signal_window_ops(ctx, req, on_window),
    poll=(ms, _) => {
      sync_reason()
      ctx.poll_dispatch(wait_ms=ms)
    },
    ack=serial => ctx.ack_barrier(serial),
    cancel_quit=token => ctx.cancel_quit(token) |> ignore,
    // The run honours the quit, so the token is confirmed before the context goes.
    confirm_quit=token => ctx.confirm_quit(token) |> ignore,
    pace_in_loop=true,
    on_app_menu?,
    on_window_error?,
  )
}

///|
/// A hidden standard window for a group's request, its driver set to the platform's primary
/// modifier before the first step mounts the bundle.
fn signal_window_ops(
  ctx : @win.AppContext,
  req : @signal_desktop.WindowRequest,
  on_window : ((
    @win.AppContext,
    @win.NativeWindow,
    @signal_desktop.WindowRequest,
  ) -> Unit raise)?,
) -> @signal_desktop.NativeWindowOps raise {
  let win = @win.NativeWindow::standard(ctx, req.title, req.width, req.height)
  errdefer win.destroy()
  if req.role is AuxPanel(owner) {
    let v = FixedArray::make(14, 0.0)
    v[0] = owner.to_double()
    let call = ctx.window_port()
    guard call(win.window_id(), 21, v, "") else {
      raise @signal_desktop.WindowError::Unsupported
    }
  }
  let shaper = @win.WinTextShaper::for_window(ctx, win)
  req.host.driver().set_primary_mod(ctx.primary_mod())
  @signal_desktop.install_pointer_lock(
    req.host.driver(),
    win.window_id(),
    ctx.window_port(),
  )
  if on_window is Some(f) {
    f(ctx, win, req)
  }
  // After `on_window`, so an icon port the app gave its own extension stays.
  req.host.driver().set_surface_host(Some(signal_surface_host(ctx, win)))
  let width = Float::from_int(req.width)
  let height = Float::from_int(req.height)
  {
    window_id: win.window_id(),
    port: SignalWinWindow::new(win, app=ctx),
    dialogs: SignalDialogPort::{ ctx, win, },
    show: () => {
      win.install_popups(req.host)
      win.show()
    },
    metrics: () => {
      match read_metrics(win) {
        Some((w_px, h_px, s)) =>
          (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
        None => (width, height, 1.0)
      }
    },
    step: sig => {
      win.sync_popups()
      sig.step_paced(
        shaper,
        generation=win.metrics_gen(),
        frame_ns=SIGNAL_FRAME_NS,
      )
    },
    set_frame_demand: demand => win.set_frame_demand(demand),
    release_shapes: scene => scene.release_all_shapes(shaper),
    destroy: () => win.destroy(),
    toolbar_action: None,
    sync_chrome: () => (),
  }
}
