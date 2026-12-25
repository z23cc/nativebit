///|
test "appear progress eases out and an appear scope remembers keys" {
  assert_eq(appear_progress(0, false), 0.0)
  assert_eq(appear_progress(600, false), 1.0)
  assert_eq(appear_progress(9999, false), 1.0)
  assert_eq(appear_progress(-5, false), 0.0)
  assert_eq(appear_progress(0, true), 1.0)
  assert_true(appear_progress(300, false) > 0.5)
  let scope = AppearScope::new()
  assert_eq(scope.played("visits"), false)
  scope.mark("visits")
  assert_eq(scope.played("visits"), true)
  let other = AppearScope::new()
  assert_eq(other.played("visits"), false)
}

///|
test "appear timing begins at the first tick after a slow mount" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL).unwrap()
  let sc = root.scope()
  let progress = sc.signal(0.0)
  let ext = @signal.WorkbenchExt::new(d)
  appear(@widgets.Ui::new(d, sc), sc, progress, ext, None, None)
  let tick = (ms : UInt64) => {
    d.set_frame_time_ns(ms * 1_000_000UL)
    d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    progress.get()
  }
  assert_eq(tick(0UL), 0.0)
  assert_eq(tick(400UL), 0.0)
  assert_eq(tick(700UL), appear_progress(300, false))
  assert_eq(tick(1000UL), 1.0)
}
