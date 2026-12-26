///|
test "desktop host routes an unnumbered press, cancellation and blank click" {
  let (mac, _, _, field, _) = mac_two_fields()
  let driver = mac.host().driver()
  let scene = driver.scene()
  let root = driver.root().unwrap()
  let layout = @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(24))
  let b = @signal.NodeHandle::box(root.scope(), scene, 41UL, layout~)
  assert_true(root.append(b))
  scene.set_control_flags(b.id(), @engine.ctrl_focusable) |> ignore
  let mut clicks = 0
  assert_true(driver.on_action(b, () => clicks += 1))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = scene.abs_rect(b.id()).unwrap()
  let press = (phase : @engine.PointerPhase, offset : Float) => {
    mac.handle_events([
      Pointer(1U, 0UL, 0U, phase, Primary, 0U, r.x + offset, r.y + 2.0),
    ])
  }
  let state = (bit : UInt32) => {
    let @engine.StateMask(mask) = scene.node_state_mask(b.id())
    (mask & bit) != 0U
  }
  assert_true(driver.focus_id(b.id()))
  assert_true(state(@engine.state_focus_visible))
  press(Down, 2)
  assert_true(state(@engine.state_active))
  assert_false(state(@engine.state_focus_visible))
  press(Move, 120)
  assert_false(state(@engine.state_active))
  press(Move, 2)
  assert_true(state(@engine.state_active))
  press(Up, 2)
  assert_eq((clicks, scene.captured_pointer().is_present()), (1, false))
  press(Down, 2)
  press(Cancel, 2)
  assert_eq((clicks, scene.captured_pointer().is_present()), (1, false))
  assert_eq(scene.focused_id(), b.id())
  press(Down, 120)
  press(Up, 120)
  assert_false(scene.focused_id().is_present())
  assert_true(driver.focus_id(field.id()))
  let session = driver.ime_session()
  press(Down, 120)
  press(Up, 120)
  assert_eq((scene.focused_id(), driver.ime_session()), (field.id(), session))
}
