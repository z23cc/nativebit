///|
priv struct Dialogs {
  app : @native.AppContext
  win : @native.NativeWindow
}

///|
impl @host.DialogPort for Dialogs with fn begin_file_dialog(
  self,
  id,
  kind,
  spec,
) {
  guard id != 0U && id == self.win.window_id() else {
    return Err("unknown_window")
  }
  try
    self.app.begin_file_dialog_wire(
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
impl @host.DialogPort for Dialogs with fn cancel_file_dialog(self, id) {
  self.app.cancel_file_dialog(id)
}

///|
#borrow(out)
extern "C" fn caption(app : Int64, id : UInt32, out : FixedArray[Float]) = "nb_linux_caption"

///|
extern "C" fn monitor(app : Int64) = "nb_linux_session"

///|
extern "C" fn interval(app : Int64, id : UInt32) -> UInt64 = "nb_linux_interval"

///|
/// Run peer windows on GTK's UI thread. Only the shared desktop loop owns application turns.
pub fn run_signal_windows(
  start : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_turn? : (@signal_desktop.SignalWindowManager) -> Unit raise,
  on_window_error? : (UInt32, @signal_host.SignalRunError) -> Unit,
  on_window? : (
    @native.AppContext,
    @native.NativeWindow,
    @signal_desktop.WindowRequest,
  ) -> Unit raise,
  shutdown_reason? : () -> String,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  @host.check_host_protocol(@native.host_protocol_versions())
  let app = @native.AppContext::new()
  defer app.destroy()
  @host.check_nbax_v7(app.shell_caps())
  monitor(app.surface_context())
  let drain = services.map(f => app.attach_services(f))
  let live : Map[UInt32, @signal_host.SignalHost] = Map([])
  @signal_desktop.drive(
    start,
    on_turn=m => {
      if drain is Some(f) {
        f()
      }
      if on_turn is Some(f) {
        f(m)
      }
    },
    create=req => open(app, req, live, on_window),
    poll=(ms, _) => {
      if shutdown_reason is Some(f) {
        app.set_shutdown_reason(f())
      }
      let idle = on_turn is None &&
        ms == @signal_desktop.IDLE_WAIT_MS &&
        !live.is_empty() &&
        !live.values().any(h => h.has_deadline())
      app.poll_dispatch(wait_ms=if idle { -1 } else { ms })
    },
    window_port=app.window_port(),
    ack=s => app.ack_barrier(s),
    cancel_quit=t => app.cancel_quit(t) |> ignore,
    confirm_quit=t => app.confirm_quit(t) |> ignore,
    pace_in_loop=true,
    on_window_error?,
  )
}

///|
fn open(
  app : @native.AppContext,
  req : @signal_desktop.WindowRequest,
  live : Map[UInt32, @signal_host.SignalHost],
  on_window : ((
    @native.AppContext,
    @native.NativeWindow,
    @signal_desktop.WindowRequest,
  ) -> Unit raise)?,
) -> @signal_desktop.NativeWindowOps raise {
  let win = @native.NativeWindow::open(app, {
    title_utf8: @utf8.encode(req.title),
    width_pt: req.width,
    height_pt: req.height,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: match req.role {
      Peer => 0U
      AuxPanel(owner) => owner
    },
  })
  errdefer win.destroy()
  let shaper = @native.WinTextShaper::for_window(app, win)
  let driver = req.host.driver()
  driver.set_primary_mod(app.primary_mod())
  @signal_desktop.install_pointer_lock(
    driver,
    win.window_id(),
    app.window_port(),
  )
  let metrics = () => {
    let (w, h, s) = win.metrics()
    (Float::from_int(w) / s, Float::from_int(h) / s, s)
  }
  if on_window is Some(f) {
    f(app, win, req)
  }
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(
        @native.WinSurfacePort::new(app, scale=() => metrics().2),
        video_context=app.surface_context(),
        wide=@desktop_wide.port(() => app.surface_context(), win.window_id()),
        caps=app.caps(),
        icons=Icons::{ win, raw: @native.WinIconPort::for_window(app, win), },
        images=@native.WinImagePort::new(app),
        effects=app.effect_port(),
        fonts=app.fonts(),
        outlines=app.outlines(),
        reduced_motion=@native.prefers_reduced_motion,
        reduced_transparency=@native.prefers_reduced_transparency,
      ),
    ),
  )
  let id = win.window_id()
  {
    window_id: id,
    port: @binding.SignalWinWindow::new(win, app~, system_caption=() => {
      let sizes = FixedArray::make(3, 0.0F)
      caption(app.surface_context(), id, sizes)
      { height: sizes[0], safe_left: sizes[1], safe_right: sizes[2], }
    }),
    dialogs: Dialogs::{ app, win, },
    show: () => {
      win.install_popups(req.host)
      win.show()
    },
    metrics,
    step: sig => {
      win.sync_popups()
      live[id] = sig
      sig.step_paced(
        shaper,
        generation=win.metrics_gen(),
        frame_ns=interval(app.surface_context(), id),
      )
    },
    set_frame_demand: demand => win.set_frame_demand(demand),
    release_shapes: scene => scene.release_all_shapes(shaper),
    destroy: () => {
      live.remove(id)
      win.destroy()
    },
    toolbar_action: None,
    sync_chrome: () => (),
  }
}

///|
pub fn run_signal(
  host : @runtime_abi.RuntimeHost,
  title~ : String = "NativeBit",
  width~ : Int32 = 900,
  height~ : Int32 = 600,
  on_close? : () -> Bool,
  on_window? : (@native.AppContext, @native.NativeWindow) -> Unit raise,
  shutdown_reason? : () -> String,
  services? : (Int64) -> (() -> Unit, () -> Unit),
) -> Unit raise {
  run_signal_windows(
    m => {
      m.open(
        () => host,
        title~,
        width~,
        height~,
        primary=true,
        on_close?,
        extended_packets=true,
      )
      |> ignore
    },
    on_window=(ctx, win, _) => if on_window is Some(f) { f(ctx, win) },
    shutdown_reason?,
    services?,
  )
}

///|
extern "C" fn actions() -> Int32 = "nb_linux_notification_actions"

///|
/// Button support reported by the last notification capability query, if known.
pub fn notification_actions() -> Bool? {
  match actions() {
    1 => Some(true)
    0 => Some(false)
    _ => None
  }
}
