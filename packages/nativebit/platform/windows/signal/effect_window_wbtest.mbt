///|
/// An app that is one effect.
priv struct EffectApp {
  driver : @signal_core.SceneDriver
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn mount(self, _, _) {
  guard self.driver.root() is Some(root) else { return -1 }
  let effect = @effect.Effect::new(p => {
    let { x, y, } = p.uv()
    @effect.V4::rgb(x, y, 0.5)
  })
  self.driver.bind_effect(root, effect)
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for EffectApp with fn close(_) {
  0
}

///|
fn effect_app() -> @runtime_abi.RuntimeHost {
  let driver = @signal_core.SceneDriver::new(@signal_core.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="windows"),
  )
  host.load_static(EffectApp::{ driver, }) |> ignore
  host
}

///|
test "the app of the window with an effect mounts" {
  assert_eq(effect_app().mount(), 0)
}

///|
#cfg(platform="windows")
extern "C" fn nb_host_app_simulate_device_lost(app_handle : Int64) -> Int32 = "nb_host_app_simulate_device_lost"

///|
#cfg(platform="windows")
test "a window with an effect sleeps again after the device is lost" {
  let ctx = @win.AppContext::new_warp()
  defer ctx.destroy()
  let win = ctx.test_create_logical_window(64, 48, 1.0)
  defer win.destroy()
  let host = effect_app()
  let driver = host.driver()
  driver.set_surface_host(Some(signal_surface_host(ctx, win)))
  let sig = @signal_host.SignalHost::new(
    host,
    SignalWinWindow::new(win, app=ctx),
    width_pt=64.0,
    height_pt=48.0,
  )
  defer sig.shutdown() |> ignore
  let shaper = @win.WinTextShaper::for_window(ctx, win)
  // One turn of the loop of `run_signal`.
  let turn = () => {
    sig.step_paced(
      shaper,
      generation=win.metrics_gen(),
      frame_ns=SIGNAL_FRAME_NS,
    )
    |> ignore
    sig.check_mount()
    sig.check_stall()
    win.set_frame_demand(sig.needs_frame())
    ctx.ack_barrier(sig.process(ctx.poll_dispatch(wait_ms=sig.wait_ms())))
  }
  let owes = () => driver.needs_frame() || driver.ext_needs_frame()
  // Turns until the effect is drawn, and the number of frames that took.
  let sleeps = () => {
    let before = sig.stat(0)
    for _ in 0..<500 {
      turn()
      if !owes() && !driver.pictures_pending() {
        let frames = sig.stat(0)
        for _ in 0..<5 {
          turn()
          assert_false(owes())
        }
        assert_eq(sig.stat(0), frames)
        return frames - before
      }
    }
    fail("the window never sleeps")
  }
  assert_true(sleeps() is (1..<=4))
  for _ in 0..<2 {
    assert_eq(nb_host_app_simulate_device_lost(ctx.surface_context()), 1)
    let frames = sleeps()
    assert_true(frames is (1..<=6), msg="\{frames} frames")
    // The frame it sleeps on shows a surface.
    assert_true(driver.surface_ext().last_accepted() is Some((_, Some(_), _)))
  }
  assert_eq(ctx.device_gen(), 3U)
}
