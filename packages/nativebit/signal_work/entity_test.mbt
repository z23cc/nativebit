///|
test "two readers share state, peek stays untracked and close publishes absence" {
  let (driver, _) = work_fixture()
  let window = @signal_work.WindowContext::new(driver)
  let root = driver.root_scope()
  let base = driver.graph().live_subscriptions()
  let model = window.entity("v1")
  let a = []
  let b = []
  let samples = []
  root.effect(() => a.push(model.get()))
  root.effect(() => b.push(model.get()))
  root.effect(() => samples.push(model.peek()))
  assert_true(window.invoke(() => ()))
  assert_true(
    window.invoke(() => {
      model.set("v2") |> ignore
      model.set("v3") |> ignore
    }),
  )
  assert_true(window.invoke(() => model.close()))
  assert_eq(a, [Some("v1"), Some("v3"), None])
  assert_eq(b, a)
  assert_eq(samples, [Some("v1")])
  assert_false(model.set("late"))
  assert_eq(driver.graph().live_subscriptions(), base)
  root.dispose()
}

///|
test "close cancels queued work before the last mounted reader leaves" {
  let (driver, work) = work_fixture()
  let window = @signal_work.WindowContext::new(driver)
  let root = driver.root_scope()
  let first = root.child()
  let second = root.child()
  let doc = window.entity(10)
  let log = []
  doc.resources().on_cleanup(() => log.push("buffer"))
  assert_true(doc.retain_until(first))
  assert_true(doc.retain_until(second))
  let jobs : @signal_work.ScopedTasks[Int32, Int32] = work
    .tasks(doc.scope(), 1, _ => log.push("cancel"), (_, _) => {
      log.push("delivered")
    })
    .unwrap()
  assert_true(jobs.start(1, () => 100))
  assert_eq(jobs.post(1, Complete(11)), Accepted)
  doc.close()
  doc.close()
  assert_eq(log, ["cancel"])
  assert_false(doc.retain_until(root))
  assert_eq(jobs.post(1, Complete(12)), Dropped)
  first.dispose()
  assert_false(doc.resources().is_disposed())
  second.dispose()
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(log, ["cancel", "buffer"])
  root.dispose()
}

///|
test "repeated close and reopen keeps old callbacks inert and window scopes bounded" {
  let (driver, _) = work_fixture()
  let window = @signal_work.WindowContext::new(driver)
  let root = driver.root_scope()
  let baseline = driver.graph().live_scopes()
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  for i in 0..<100 {
    let old = window.entity(i)
    let late = () => old.set(-1)
    let view = root.child()
    assert_false(old.retain_until(other.root_scope()))
    assert_true(old.retain_until(view))
    view.dispose()
    assert_false(old.retain_until(view))
    old.close()
    let fresh = window.entity(i)
    assert_false(late())
    assert_eq(fresh.peek(), Some(i))
    fresh.scope().dispose()
    assert_eq(driver.graph().live_scopes(), baseline)
  }
  other.root_scope().dispose()
  root.dispose()
}

///|
test "window teardown cancels live models and rejects late dispatch" {
  let (driver, _) = work_fixture()
  let window = @signal_work.WindowContext::new(driver)
  let root = driver.root_scope()
  let view = root.child()
  let model = window.entity(1)
  assert_true(model.retain_until(view))
  let calls = []
  model.resources().on_cleanup(() => calls.push(1))
  root.dispose()
  assert_false(window.invoke(() => calls.push(2)))
  assert_eq(model.get(), None)
  assert_false(model.set(2))
  assert_eq(window.entity(3).get(), None)
  assert_eq(calls, [1])
  assert_eq(driver.graph().live_scopes(), 0)
}

///|
test "reject an independent root on the same graph and circular retention" {
  let (driver, _) = work_fixture()
  let window = @signal_work.WindowContext::new(driver)
  let other = @signal.Scope::root(driver.graph())
  let model = window.entity(1)
  assert_false(model.retain_until(other.child()))
  assert_false(model.retain_until(driver.root_scope()))
  assert_false(model.retain_until(model.resources()))
  assert_false(model.retain_until(model.resources().child()))
  assert_false(model.retain_until(model.scope()))
  model.close()
  assert_true(model.resources().is_disposed())
  driver.root_scope().dispose()
  other.dispose()
  assert_eq(driver.graph().live_scopes(), 0)
}
