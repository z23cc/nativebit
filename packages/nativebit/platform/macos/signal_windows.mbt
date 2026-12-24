///|
extern "C" fn prepare_pump(handle : Int64) -> Int32 = "nb_host_prepare_pump"

///|
/// Runs Signal windows on one AppKit ledger until the last window and hold are gone or the app quits
/// (`@signal_desktop.drive`). `start` opens the first windows and `on_turn` runs after each
/// turn's input and steps; only they may open and close windows. Each window gets its own
/// `AppContext`-shared native window, shaper and dialog sheets; an `AuxPanel` is a
/// non-activating panel owned by its window, an `Isolated` window shapes in its own resource
/// domain. AppKit's live-resize tick drives the window only while it is the only one open.
///
/// `on_app_menu` gets application menu commands (`MenuCommand(0, rev, item)`); without it they
/// go to the primary window. `on_window_error` hears a window that stalled and was closed
/// alone; a stalled primary or last window ends the run with its error.
///
/// `on_window` sees each native window once it is created and before it is shown, to attach
/// what the app needs from it (icon and surface ports, unified titlebar). A raise closes the
/// window and fails its `open`.
pub fn run_signal_windows(
  start : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_turn? : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_app_menu? : (UInt64, UInt32) -> Unit,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
  on_window? : (AppContext, NativeWindow, @signal_desktop.WindowRequest) -> Unit raise,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  @host.check_host_protocol(host_protocol_versions())
  let ctx = AppContext::new()
  defer ctx.destroy()
  let drain = services.map(f => ctx.attach_services(f))
  // Signal windows publish NBAX v7 packets and take AX actions by their `packed_id`.
  @host.check_nbax_v7(ctx.shell_caps())
  let mut first_poll = true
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
    poll=(ms, resize) => {
      // A hold can start the foreground loop before either a window or a service exists.
      if first_poll {
        guard prepare_pump(ctx.handle) != 0 else { raise AppInitFailed }
        first_poll = false
      }
      match resize {
        Some(cb) => ctx.poll_dispatch(wait_ms=ms, on_live_resize=cb)
        None => ctx.poll_dispatch(wait_ms=ms)
      }
    },
    tracking_poll=() => ctx.poll_dispatch(wait_ms=0),
    ack=serial => ctx.ack_barrier(serial),
    // The windows close themselves; `confirm_quit` would end the process here.
    cancel_quit=token => ctx.cancel_quit(token) |> ignore,
    confirm_quit=token => ctx.accept_quit(token) |> ignore,
    on_app_menu?,
    on_window_error?,
  )
}

///|
fn signal_toolbar_item(item : @signal_desktop.ToolbarItem) -> SignalToolbarItem {
  {
    label: item.label,
    symbol: item.symbol,
    enabled: item.enabled,
    on_click: item.on_click,
  }
}

///|
/// A hidden AppKit window for a group's request, its toolbar installed and its driver set to
/// the platform's primary modifier before the first step mounts the bundle.
fn signal_window_ops(
  ctx : AppContext,
  req : @signal_desktop.WindowRequest,
  on_window : ((AppContext, NativeWindow, @signal_desktop.WindowRequest) -> Unit raise)?,
) -> @signal_desktop.NativeWindowOps raise {
  let (role, owner_window_id) = match req.role {
    Peer => (WindowRole::Peer, 0U)
    AuxPanel(owner) => (AuxiliaryNonactivating, owner)
  }
  let domain_policy = match req.domain {
    Shared => DomainPolicy::MainShared
    Isolated => NewIsolated
  }
  let win = NativeWindow::open(ctx, {
    title_utf8: string_to_utf8_bytes(req.title),
    width_pt: req.width,
    height_pt: req.height,
    role,
    domain_policy,
    owner_window_id,
  })
  errdefer win.destroy()
  let shaper = MacosTextShaper::for_window(ctx, win)
  req.host.driver().set_primary_mod(ctx.primary_mod())
  @signal_desktop.install_pointer_lock(
    req.host.driver(),
    win.window_id(),
    ctx.window_port(),
  )
  install_dictionary(req.host.driver(), win.window_id(), ctx.window_port())
  req.host.driver().set_haptic_output(haptic)
  let toolbar = req.toolbar.map(spec => {
    SignalToolbar::grouped(
      spec.groups.map(group => group.map(signal_toolbar_item)),
      navigation=spec.navigation.map(signal_toolbar_item),
      dark=spec.dark,
    )
  })
  if toolbar is Some(bar) {
    bar.install(win)
  }
  if on_window is Some(f) {
    f(ctx, win, req)
  }
  // After `on_window`, so an icon port the app gave its own extension stays.
  req.host
  .driver()
  .set_surface_host(
    Some(signal_surface_host(ctx, () => window_scale(win), window=win)),
  )
  let width = Float::from_int(req.width)
  let height = Float::from_int(req.height)
  {
    window_id: win.window_id(),
    port: win,
    dialogs: SignalDialogPort::{ ctx, win, },
    show: () => {
      win.install_popups(req.host)
      win.show()
    },
    metrics: () => {
      let (w_px, h_px, s) = win.metrics()
      if w_px > 0 && h_px > 0 && s > 0.0 {
        (Float::from_int(w_px) / s, Float::from_int(h_px) / s, s)
      } else {
        (width, height, 1.0)
      }
    },
    step: sig => {
      win.sync_popups()
      let fps = win.max_fps()
      let frame_ns = 1_000_000_000UL /
        (if fps > 0 { fps } else { 60 }).to_uint64()
      sig.step_paced(shaper, generation=win.metrics_gen(), frame_ns~)
    },
    set_frame_demand: demand => win.set_frame_demand(demand),
    release_shapes: scene => scene.release_all_shapes(shaper),
    destroy: () => win.destroy(),
    toolbar_action: toolbar.map(bar => index => bar.activate(index)),
    sync_chrome: () => if toolbar is Some(bar) { bar.sync(win) },
  }
}
