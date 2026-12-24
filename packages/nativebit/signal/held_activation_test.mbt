///|
test "a held Space does not invoke the accepted action focus just moved to" {
  let (driver, first, sc) = native_fixture()
  let next = @signal.NodeHandle::box(
    sc,
    driver.scene(),
    200UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
  )
  assert_true(driver.root().unwrap().append(next))
  next.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(driver.register_action(next, 55))
  assert_true(
    driver.on_action(first, () => driver.focus_id(next.id()) |> ignore),
  )
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_true(driver.focus_id(first.id()))
  let space = @signal.KeyInput::key(@engine.vk_space)
  assert_eq(driver.push_key(space), L2_5)
  assert_eq(driver.scene().focused_id(), next.id())
  driver.take_actions() |> ignore
  assert_eq(driver.push_key({ ..space, repeat: true, }), L2_5)
  assert_eq(driver.take_actions(), [])
  assert_eq(driver.push_key(space), L2_5)
  assert_eq(driver.take_actions().length(), 1)
}
