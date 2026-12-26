///|
/// Main button at the top left of a layered window, shown once.
fn press_fixture() -> ModalFixture raise {
  let f = modal_fixture()
  assert_true(lframe(f.d) is Staged(_))
  f
}

///|
fn ring(d : @signal.SceneDriver, n : @signal.NodeHandle) -> Bool {
  let @engine.StateMask(mask) = d.scene().node_state_mask(n.id())
  (mask & @engine.state_focus_visible) != 0U
}

///|
fn pressed(d : @signal.SceneDriver, n : @signal.NodeHandle) -> Bool {
  let @engine.StateMask(mask) = d.scene().node_state_mask(n.id())
  (mask & @engine.state_active) != 0U
}

///|
test "an unnumbered driver press has real capture until release or cancellation" {
  for phase in [@engine.PointerPhase::Up, Cancel] {
    let f = press_fixture()
    f.d.push_pointer(5.0, 5.0, Down)
    let scene = f.d.scene()
    assert_eq(scene.captured_pointer(), f.main_btn.id())
    f.d.push_pointer(5.0, 5.0, phase)
    assert_false(scene.captured_pointer().is_present())
    assert_eq(invoked(f.d), if phase is Up { [10] } else { [] })
  }
}

///|
test "the pressed look follows the pointer out of the button and back" {
  let f = press_fixture()
  let d = f.d
  d.push_pointer(5.0, 5.0, Down, seq_id=3U)
  assert_true(pressed(d, f.main_btn))
  d.push_pointer(300.0, 200.0, Move, seq_id=3U)
  assert_false(pressed(d, f.main_btn))
  assert_eq(d.scene().captured_pointer(), f.main_btn.id())
  d.push_pointer(5.0, 5.0, Move, seq_id=3U)
  assert_true(pressed(d, f.main_btn))
  d.push_pointer(300.0, 200.0, Up, seq_id=3U)
  assert_false(d.scene().captured_pointer().is_present())
  assert_eq(invoked(d), [])
}

///|
test "events of another press neither move nor end the one that is held" {
  for target in [(5.0F, true), (300.0F, false)] {
    let f = press_fixture()
    let d = f.d
    d.push_pointer(target.0, 5.0, Move)
    // A blank press is numbered like any other.
    d.push_pointer(target.0, 5.0, Down, seq_id=7U)
    assert_eq(d.scene().captured_pointer().is_present(), target.1)
    d.push_pointer(5.0, 5.0, Move, seq_id=6U)
    d.push_pointer(5.0, 5.0, Cancel, seq_id=6U)
    d.push_pointer(5.0, 5.0, Up, seq_id=6U)
    assert_eq(d.scene().captured_pointer().is_present(), target.1)
    assert_eq(d.scene().hovered_id() == f.main_btn.id(), target.1)
    d.push_pointer(5.0, 5.0, Up, seq_id=7U)
    assert_false(d.scene().captured_pointer().is_present())
    assert_eq(invoked(d), if target.1 { [10] } else { [] })
    // It ended once.
    d.push_pointer(5.0, 5.0, Up, seq_id=7U)
    assert_eq(invoked(d), [])
  }
}

///|
/// A 40×40 box to the right of the main button, dragged and drawn pressed.
fn drag_box(
  f : ModalFixture,
  handler : (@signal.DragEvent) -> Unit,
) -> @signal.NodeHandle raise {
  let d = f.d
  let main = d.root().unwrap()
  let box = lbtn(d, main.scope(), main, 0x20UL, 30, w=40.0, h=40.0)
  assert_true(d.on_drag(box, handler))
  assert_true(lframe(d) is Staged(_))
  box
}

///|
test "every end of a drag frees the scene before its handler hears of it" {
  let ends : Array[(String, (ModalFixture, Float, Float) -> Unit)] = [
    ("up", (f, x, y) => f.d.push_pointer(x, y, Up)),
    ("cancel", (f, x, y) => f.d.push_pointer(x, y, Cancel)),
    ("new press", (f, x, y) => f.d.push_pointer(x, y, Down)),
    ("cancel_drag", (f, _, _) => f.d.cancel_drag() |> ignore),
    ("escape", (f, _, _) => f.d.push_key(esc()) |> ignore),
    ("capture", (f, _, _) => f.d.cancel_pointer_capture() |> ignore),
    ("window", (f, _, _) => f.d.push_window_focus(false)),
    ("modal", (f, _, _) => f.d.invoke_app(() => f.open.set(true))),
  ]
  for item in ends {
    let f = press_fixture()
    let d = f.d
    let heard : Array[(@engine.PointerPhase, Bool)] = []
    let box = drag_box(f, ev => {
      heard.push((ev.phase, d.scene().captured_pointer().is_present()))
    })
    let r = d.scene().abs_rect(box.id()).unwrap()
    let (x, y) = (r.x + 5.0, r.y + 5.0)
    d.push_pointer(x, y, Down)
    (item.1)(f, x, y)
    assert_eq(heard.length() >= 2, true, msg=item.0)
    assert_eq(heard[0], (Down, true), msg=item.0)
    assert_eq(
      heard[1],
      (if item.0 == "up" { Up } else { Cancel }, false),
      msg=item.0,
    )
  }
}

///|
test "a drag node that goes away releases the press on a child that stays" {
  let f = press_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let own = d.root_scope().child()
  let outer = @signal.NodeHandle::box(own, d.scene(), 0x21UL)
  assert_true(main.append(outer))
  assert_true(d.on_drag(outer, _ => ()))
  assert_true(lframe(d) is Staged(_))
  d.push_pointer(5.0, 5.0, Down)
  assert_true(d.scene().captured_pointer().is_present())
  d.push_pointer(5.0, 5.0, Cancel)
  let inner = lbtn(d, d.root_scope(), outer, 0x22UL, 40)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(inner.id()).unwrap()
  d.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  assert_true(d.dragging())
  assert_true(d.scene().captured_pointer().is_present())
  own.dispose()
  assert_false(d.dragging())
  assert_false(d.scene().captured_pointer().is_present())
}

///|
test "a click hides the keyboard ring and a blank press drops the focus" {
  let f = press_fixture()
  let d = f.d
  assert_true(d.focus_id(f.main_btn.id()))
  assert_true(ring(d, f.main_btn))
  // On the control that has the focus already, too.
  lclick(d, f.main_btn)
  assert_eq(d.scene().focused_id(), f.main_btn.id())
  assert_false(ring(d, f.main_btn))
  let mut blurred = 0
  assert_true(d.on_blur(f.main_btn, () => blurred += 1))
  lclick_at(d, 300.0, 200.0)
  assert_false(d.scene().focused_id().is_present())
  assert_eq(blurred, 1)
  lclick(d, f.main_btn)
  assert_eq(d.scene().focused_id(), f.main_btn.id())
  assert_false(ring(d, f.main_btn))
}

///|
test "a disabled control under a press keeps the focus where it is" {
  let f = press_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let off = lbtn(d, main.scope(), main, 0x23UL, 50)
  d
  .scene()
  .set_control_flags(off.id(), @engine.ctrl_focusable | @engine.ctrl_disabled)
  |> ignore
  assert_true(lframe(d) is Staged(_))
  assert_true(d.focus_id(f.main_btn.id()))
  lclick(d, off)
  assert_eq(d.scene().focused_id(), f.main_btn.id())
}

///|
test "a blank press leaves a text field its focus, selection and composition" {
  let f = press_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let text = @signal.TextBuffer::new(main.scope(), initial="hello")
  let field = d
    .mount_text_field(
      main.scope(),
      main,
      0x24UL,
      text,
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  assert_true(lframe(d) is Staged(_))
  assert_true(d.focus_id(field.id()))
  let session = d.ime_session()
  assert_true(d.push_ime_marked("ni", session~))
  let before = d.ime_model()
  lclick_at(d, 300.0, 250.0)
  assert_eq(d.scene().focused_id(), field.id())
  assert_eq(d.ime_model(), before)
  // Nor does a press on a host view's own area give it up.
  let view = lbtn(d, main.scope(), main, 0x25UL, 60)
  d
  .scene()
  .set_control_flags(view.id(), @engine.ctrl_focusable | @engine.ctrl_host_view)
  |> ignore
  assert_true(lframe(d) is Staged(_))
  assert_true(d.focus_id(view.id()))
  lclick_at(d, 300.0, 250.0)
  assert_eq(d.scene().focused_id(), view.id())
}

///|
test "a modal that opens between press and release takes the press away" {
  let f = press_fixture()
  let d = f.d
  d.push_pointer(5.0, 5.0, Down)
  d.invoke_app(() => f.open.set(true))
  assert_false(d.scene().captured_pointer().is_present())
  d.push_pointer(5.0, 5.0, Up)
  assert_eq(invoked(d), [])
  // The first frame of the modal is not taken, and it closes again.
  assert_true(lframe(d, submit=_ => Retry) is Staged(Retry))
  d.push_pointer(5.0, 5.0, Down)
  d.push_pointer(5.0, 5.0, Up)
  assert_eq(invoked(d), [])
  d.push_key(esc()) |> ignore
  assert_eq(f.dismissed, [Cancel])
  assert_true(lframe(d) is Staged(Accepted))
  lclick(d, f.main_btn)
  assert_eq(invoked(d), [10])
}

///|
test "Tab and Space in one batch run the button they reach, and neither reaches past a modal" {
  let f = press_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let mut native = 0
  // Mounted since the last frame.
  let fresh = box_at(d, 0x27UL, main)
  d.scene().set_control_flags(fresh.id(), @engine.ctrl_focusable) |> ignore
  assert_true(d.on_action(fresh, () => native += 1))
  let tab = () => d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  let space = () => {
    d.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  }
  tab()
  space()
  assert_eq(invoked(d), [10])
  tab()
  assert_eq(d.scene().focused_id(), fresh.id())
  space()
  assert_eq(native, 1)
  assert_true(lframe(d) is Staged(Accepted))
  assert_true(d.focus_id(f.main_btn.id()))
  d.invoke_app(() => f.open.set(true))
  tab()
  space()
  assert_eq(native, 1)
  assert_eq(invoked(d), [])
}

///|
test "an unpublished modal keeps text and IME from the page" {
  let f = press_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let text = @signal.TextBuffer::new(main.scope())
  let field = d
    .mount_text_field(
      main.scope(),
      main,
      0x26UL,
      text,
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  assert_true(lframe(d) is Staged(_))
  assert_true(d.focus_id(field.id()))
  let session = d.ime_session()
  d.invoke_app(() => f.open.set(true))
  d.push_paste("paste") |> ignore
  d.push_ime_marked("ni", session~) |> ignore
  d.push_ime_commit("x", session~) |> ignore
  d.push_key(@signal.KeyInput::text("y")) |> ignore
  assert_eq(text.text(), "")
}
