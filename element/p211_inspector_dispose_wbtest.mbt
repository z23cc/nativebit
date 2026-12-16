///|
/// The eager `Accepted`-boundary Inspector capture is held as the function
/// `set_inspector_capture` installed, and that function closes over the runtime's scene.
/// `dispose` has to drop it along with the snapshot it produced, or a disposed runtime keeps
/// its scene reachable through a closure nothing will ever call again.
test "P2.11: dispose drops the installed inspector capture" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let app : App[Float, Float] = {
    update: (_, m) => m,
    view: _ => {
      div().key(1UL).w_pt(200.0).h_pt(100.0).bg(@nb.Color::rgb(15, 23, 42))
    },
    on_host: _ => None,
  }
  let rt = Runtime::new(app, 0.0, 200.0, 100.0, 1.0)
  assert_true(rt.inspector_capture is None)
  rt.set_inspector_capture(true)
  assert_true(rt.inspector_capture is Some(_))
  rt.dispose(shaper, icon_port)
  assert_true(rt.inspector_capture is None)
  assert_true(rt.last_accepted_inspector_snapshot is None)
}
