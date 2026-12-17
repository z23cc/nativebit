///|
test "a bound chord produces one command with the binding's scope and action" {
  let (_, driver) = sig_driver()
  assert_eq(driver.primary_mod(), @engine.mod_meta)
  driver.set_primary_mod(@engine.mod_ctrl)
  assert_eq(driver.primary_mod(), @engine.mod_ctrl)
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let chord = @engine.chord_char(driver.primary_mod(), 'k')
  root.bind_keymap(() => ([chord], [42U]), action=(3, 7))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 'k')), L3)
  assert_eq(driver.take_actions(), [Command(42U, 3, 7)])
  assert_eq(driver.take_actions(), [])
}

///|
test "a bound focus trap cycles Tab over only its own controls" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scene = driver.scene()
  let box = key => {
    @signal.NodeHandle::box(
      driver.root_scope(),
      scene,
      key,
      layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
    )
  }
  let trap = box(2UL)
  let first = box(3UL)
  let second = box(4UL)
  let outside = box(5UL)
  assert_true(root.append(trap))
  assert_true(trap.append(first))
  assert_true(trap.append(second))
  assert_true(root.append(outside))
  for node in [first, second, outside] {
    assert_true(scene.set_control_flags(node.id(), @engine.ctrl_focusable))
  }
  trap.bind_focus_scope(() => @engine.scope_trap | @engine.scope_autofocus)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_eq(scene.focused_id(), first.id())
  for node in [second, first, second] {
    assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
    assert_eq(scene.focused_id(), node.id())
  }
}
