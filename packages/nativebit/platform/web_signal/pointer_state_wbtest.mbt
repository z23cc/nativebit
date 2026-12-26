///|
test "a Web press is drawn, released and focused before and after replacing the root" {
  for replaced in [false, true] {
    let entry = mounted_entry()
    let d = entry.app().unwrap().driver()
    let root = if replaced {
      d.mount_root_in(d.root_scope().child(), 2UL).unwrap()
    } else {
      d.root().unwrap()
    }
    let scene = d.scene()
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(80.0))
      .with_h(Pt(24.0))
    let b = @signal.NodeHandle::box(root.scope(), scene, 41UL, layout~)
    assert_true(root.append(b))
    scene.set_control_flags(b.id(), @engine.ctrl_focusable) |> ignore
    let text = @signal.TextBuffer::new(root.scope(), initial="hello")
    text.select_all_on_focus()
    let field = d
      .mount_text_field(root.scope(), root, 42UL, text, layout~)
      .unwrap()
    let mut fired = 0
    assert_true(d.on_action(b, () => fired += 1))
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_true(d.frame(shaper) is Staged(Accepted))
    let state = (bit : UInt32) => {
      let @engine.StateMask(mask) = scene.node_state_mask(b.id())
      (mask & bit) != 0U
    }
    assert_true(d.focus_id(b.id()))
    let press = (x, y, phase, seq) => entry.push_pointer(x, y, phase, 0, 0, seq)
    press(15.0, 5.0, 0, 1)
    assert_eq(scene.captured_pointer(), b.id())
    assert_true(state(@engine.state_active))
    assert_false(state(@engine.state_focus_visible))
    // Out of the button and back, then an event of another press.
    press(350.0, 250.0, 1, 1)
    assert_false(state(@engine.state_active))
    press(15.0, 5.0, 1, 1)
    assert_true(state(@engine.state_active))
    press(15.0, 5.0, 2, 9)
    assert_eq((fired, scene.captured_pointer()), (0, b.id()))
    press(15.0, 5.0, 2, 1)
    assert_eq((fired, scene.captured_pointer().is_present()), (1, false))
    press(15.0, 5.0, 0, 2)
    press(15.0, 5.0, 3, 2)
    assert_eq((fired, scene.captured_pointer().is_present()), (1, false))
    assert_eq(scene.focused_id(), b.id())
    // A blank press takes the focus from a button, not from a field, and selects nothing in it.
    press(350.0, 250.0, 0, 3)
    press(350.0, 250.0, 2, 3)
    assert_false(scene.focused_id().is_present())
    assert_true(d.focus_id(field.id()))
    d.push_key(@signal.KeyInput::selector(@engine.sel_move_right)) |> ignore
    let (at, session) = (text.selection(), d.ime_session())
    assert_eq(at, (5, 5))
    press(350.0, 250.0, 0, 4)
    press(350.0, 250.0, 2, 4)
    assert_eq(scene.focused_id(), field.id())
    assert_eq((text.selection(), d.ime_session()), (at, session))
  }
}
