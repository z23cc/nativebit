///|
test "post requires a live session and hands the callback the current app" {
  let entry = SignalWebEntry::new((host : @runtime_abi.RuntimeHost) => host)
  let calls = []
  assert_eq(entry.post(host => calls.push(host)), 0)
  assert_true(calls.is_empty())
  let live = mounted_entry()
  let app = live.app().unwrap()
  assert_eq(live.post(host => calls.push(host)), 1)
  assert_eq(calls.length(), 1)
  assert_true(physical_equal(calls[0], app))
  assert_eq(app.close(), 0)
}

///|
test "post and pointer actions replay in arrival order after Retry" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let driver = host.driver()
  let root = driver.root().unwrap()
  let layout = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0))
  let button = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    41UL,
    layout~,
  )
  assert_true(root.append(button))
  let log = []
  assert_true(driver.on_action(button, () => log.push("click")))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper, submit=_ => Retry) is Frame(_, Some(Retry)))
  assert_eq(entry.post(_ => log.push("before")), 1)
  entry.push_pointer(50.0, 10.0, 0, 0, 8, 17)
  entry.push_pointer(50.0, 10.0, 2, 0, 8, 17)
  assert_eq(entry.post(_ => log.push("after")), 1)
  assert_true(log.is_empty())
  assert_true(host.flush(shaper) is Frame(_, Some(Accepted)))
  assert_eq(log, ["before", "click", "after"])
  assert_eq(host.close(), 0)
}

///|
test "reinitializing the entry discards posts waiting on the old session" {
  let entry = mounted_entry()
  let old = entry.app().unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(old.flush(shaper, submit=_ => Retry) is Frame(_, Some(Retry)))
  let calls = []
  assert_eq(entry.post(app => calls.push(app)), 1)
  assert_true(calls.is_empty())
  // Exercise init's session swap without linking browser submit imports in moonrun.
  entry.in_init = true
  old.driver().on_submit_result(UnsupportedFeature)
  assert_eq(old.dispose(old.root_scope()), 0)
  assert_eq(old.close(), 0)
  let next = mounted_entry()
  entry.web = next.web
  entry.app = next.app
  entry.in_init = false
  assert_true(old.state() is Closed)
  assert_true(calls.is_empty())
  assert_eq(entry.post(app => calls.push(app)), 1)
  assert_eq(calls.length(), 1)
  assert_true(physical_equal(calls[0], next.app().unwrap()))
  assert_eq(next.app().unwrap().close(), 0)
}

///|
test "disposing without reinitializing drops a post queued during Retry" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper, submit=_ => Retry) is Frame(_, Some(Retry)))
  let mut calls = 0
  assert_eq(entry.post(_ => calls += 1), 1)
  assert_eq(calls, 0)
  // Model release's detach and queue drain. WebTextShaper disposal imports
  // host.release_shape, which is not available to moonrun.
  entry.web = None
  entry.app = None
  host.driver().on_submit_result(UnsupportedFeature)
  assert_eq(calls, 0)
  assert_eq(host.dispose(host.root_scope()), 0)
  assert_eq(host.close(), 0)
  assert_eq(entry.post(_ => calls += 1), 0)
  assert_eq(calls, 0)
}
