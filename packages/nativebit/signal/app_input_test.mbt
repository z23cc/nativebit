///|
test "idle app input batches writes and settles effects before returning" {
  let (driver, _, owner) = native_fixture()
  let value = owner.signal(0)
  let seen = []
  owner.effect(() => seen.push(value.get()))
  driver.graph().flush() |> ignore
  assert_eq(seen, [0])
  let mut batched = false
  assert_true(
    driver.push_app_input(owner, () => {
      batched = driver.graph().is_busy()
      value.set(1)
      value.set(2)
    }),
  )
  assert_true(batched)
  assert_eq(seen, [0, 2])
}

///|
test "Retry replays app input between earlier and later pointer actions" {
  let (driver, node, owner) = native_fixture()
  let log = []
  let value = owner.signal(0)
  let mut settled = -1
  owner.effect(() => settled = value.get())
  assert_true(driver.on_action(node, () => log.push(settled)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    click_node(driver, node)
    try! assert_true(
      driver.push_app_input(owner, () => {
        log.push(1)
        value.set(2)
      }),
    )
    click_node(driver, node)
    try! assert_true(log.is_empty())
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(log, [0, 1, 2])
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(log, [0, 1, 2])
}

///|
test "app input cannot jump a queue left by a graph batch" {
  let (driver, node, owner) = native_fixture()
  let log = []
  assert_true(driver.on_action(node, () => log.push("click")))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.graph().batch(() => click_node(driver, node))
  assert_true(log.is_empty())
  assert_true(driver.push_app_input(owner, () => log.push("app")))
  assert_true(log.is_empty())
  driver.frame(shaper) |> ignore
  assert_eq(log, ["click", "app"])
}

///|
test "queued app input drops a disposed owner and keeps the next live callback" {
  let (driver, _, owner) = native_fixture()
  let child = owner.child()
  let log = []
  let mut queued = false
  driver
  .graph()
  .batch(() => queued = driver.push_app_input(child, () => log.push("disposed")))
  assert_true(queued)
  child.dispose()
  assert_true(driver.push_app_input(owner, () => log.push("live")))
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(log, ["live"])
}

///|
test "disposed and foreign owners reject app input without adding to the queue" {
  let (driver, _, owner) = native_fixture()
  let (_, _, foreign) = native_fixture()
  let child = owner.child()
  child.dispose()
  let log = []
  driver
  .graph()
  .batch(() => {
    if driver.push_app_input(child, () => log.push("disposed")) {
      log.push("accepted disposed")
    }
    if driver.push_app_input(foreign, () => log.push("foreign")) {
      log.push("accepted foreign")
    }
  })
  assert_true(driver.push_app_input(owner, () => log.push("live")))
  assert_eq(log, ["live"])
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(log, ["live"])
}
