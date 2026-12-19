///|
fn action_list_host(
  click : () -> Unit,
) -> (
  SignalHost,
  RecordingWindow,
  @engine.DeterministicMetricsShaper,
  @engine.StableId,
) raise {
  let (desktop, window, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let driver = host.driver()
  let root = driver.root().unwrap()
  let list = @signal.mount_virtual_list(
    root.scope(),
    root,
    12UL,
    row_h=20.0,
    viewport_h=100.0,
    () => 1000,
    (_, _, _) => (),
  )
  driver.track_virtual_list(list)
  assert_true(driver.on_action(list.node(), click))
  assert_eq(desktop.step(shaper), 0)
  (desktop, window, shaper, list.id())
}

///|
test "discrete glides on an action list leave no settled reports or clicks" {
  let mut clicks = 0
  let (desktop, window, shaper, id) = action_list_host(() => clicks += 1)
  let scene = desktop.host().driver().scene()
  let r = scene.abs_rect(id).unwrap()
  for _ in 0..<4 {
    let start = scene.scroll_offset_d(id).unwrap().1
    desktop.handle_events([
      Scroll(
        1U,
        window.now,
        None,
        None,
        false,
        0U,
        r.x + 5.0,
        r.y + 5.0,
        0.0,
        40.0,
      ),
    ])
    assert_eq(desktop.step(shaper), 0)
    assert_true(scene.has_active_scroll_inertia())
    for i = 0; i < 60 && desktop.needs_frame(); i = i + 1 {
      window.now += 50_000_000UL
      assert_eq(desktop.step(shaper), 0)
    }
    assert_false(desktop.needs_frame())
    assert_true(scene.scroll_offset_d(id).unwrap().1 > start + 40.0)
  }
  assert_eq(clicks, 0)
  assert_eq(scene.take_scroll_settled().length(), 0)
}

///|
test "OS momentum end on an action list drops the report without an inertia tick" {
  let mut clicks = 0
  let (desktop, window, shaper, id) = action_list_host(() => clicks += 1)
  let scene = desktop.host().driver().scene()
  let r = scene.abs_rect(id).unwrap()
  let x = r.x + 5.0
  let y = r.y + 5.0
  desktop.handle_events([
    Scroll(1U, window.now, None, Began, true, 0U, x, y, 0.0, 20.0),
    Scroll(1U, window.now, None, Ended, true, 0U, x, y, 0.0, 4.0),
  ])
  assert_eq(scene.scroll_offset_d(id).unwrap().1, 24.0)
  assert_false(scene.has_active_scroll_inertia())
  assert_eq(scene.take_scroll_settled().length(), 0)
  assert_eq(desktop.step(shaper), 0)
  assert_eq(clicks, 0)
}

///|
priv struct FrameClock {
  mut ready_ms : UInt64
  mut frame_ms : UInt64
}

///|
impl @signal.FrameWorkPort for FrameClock with fn ready(self, now, _) {
  self.ready_ms = now
  false
}

///|
impl @signal.FrameWorkPort for FrameClock with fn before_frame(self, now, _) {
  self.frame_ms = now
  true
}

///|
impl @signal.FrameWorkPort for FrameClock with fn deadline(_) {
  None
}

///|
impl @signal.FrameWorkPort for FrameClock with fn after_layout(_, _) {
  ()
}

///|
impl @signal.FrameWorkPort for FrameClock with fn flush_commands(_) {
  true
}

///|
test "the host advances inertia in nanoseconds and frame tasks in whole milliseconds" {
  let (desktop, window, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  window.now = 1_000_000UL
  assert_eq(desktop.step(shaper), 0)
  let clock : FrameClock = { ready_ms: 0UL, frame_ms: 0UL, }
  assert_true(host.driver().install_frame_work(clock))
  window.now = 2_900_000UL
  assert_false(desktop.needs_frame())
  assert_eq(clock.ready_ms, 2UL)
  scroll_list(desktop, window)
  assert_eq(desktop.step(shaper), 0)
  assert_eq(list_offset(host), 40.0)
  assert_eq(clock.frame_ms, 2UL)
  window.now = 19_100_000UL
  assert_true(desktop.needs_frame())
  assert_eq(clock.ready_ms, 19UL)
  assert_eq(desktop.step(shaper), 0)
  assert_eq(clock.frame_ms, 19UL)
  // A wheel delta of 40 starts at 320 pt/s. Truncating the clocks gives
  // 17 ms (45.44 pt) instead of the actual 16.2 ms (45.184 pt).
  let offset = list_offset(host)
  assert_true((offset - 45.184).abs() < 0.0001, msg="offset=\{offset}")
}
