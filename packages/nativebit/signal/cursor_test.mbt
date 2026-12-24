///|
test "the closest node under the pointer decides the cursor" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let d = f.driver
  let scene = d.scene()
  assert_true(d.bind_cursor(f.page, _ => Some(OpenHand)))
  // From (40, 30), each 20 high: plain, unsure, field, button, disabled with a link in it.
  f.add(10UL, zoom_box(100.0, 20.0)) |> ignore
  let unsure = f.add(11UL, zoom_box(100.0, 20.0))
  assert_true(d.bind_cursor(unsure, _ => None))
  let text = @signal.TextBuffer::new(f.scope, initial="text")
  d.mount_text_field(f.scope, f.page, 12UL, text, layout=zoom_box(100.0, 20.0))
  |> ignore
  let button = f.add(13UL, zoom_box(100.0, 20.0))
  assert_true(d.on_action(button, () => ()))
  let off = f.add(14UL, zoom_box(100.0, 20.0))
  let link = @signal.NodeHandle::box(
    f.scope,
    scene,
    15UL,
    layout=zoom_box(100.0, 20.0),
  )
  assert_true(off.append(link))
  assert_true(d.mark_link(link))
  assert_true(d.bind_cursor(off, _ => Some(Crosshair)))
  assert_true(scene.set_control_flags(off.id(), @engine.ctrl_disabled))
  assert_eq(d.cursor(), None)
  f.frame()
  let over = (y : Float) => {
    d.push_pointer(60.0, y, Move)
    d.cursor()
  }
  assert_eq(over(40.0), Some(OpenHand))
  assert_eq(over(60.0), Some(OpenHand))
  assert_eq(over(80.0), Some(IBeam))
  assert_eq(over(100.0), None)
  assert_eq(over(120.0), None)
  assert_true(scene.set_control_flags(off.id(), @engine.ctrl_none))
  f.frame()
  assert_eq(over(120.0), Some(PointingHand))
  assert_eq(over(300.0), None)
  // The window's edge: hosts report a pointer that left there.
  d.push_pointer(-1.0, -1.0, Move)
  assert_eq(d.cursor(), None)
}

///|
test "a drag keeps the cursor of the node it began on until it ends" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let d = f.driver
  let grip = f.add(10UL, zoom_box(50.0, 20.0))
  assert_true(
    d.bind_cursor(grip, at => {
      Some(if at.dragging { ClosedHand } else { OpenHand })
    }),
  )
  assert_true(d.on_drag(grip, _ => ()))
  let link = f.add(11UL, zoom_box(50.0, 20.0))
  assert_true(d.mark_link(link))
  f.frame()
  d.push_pointer(50.0, 35.0, Move)
  assert_eq(d.cursor(), Some(OpenHand))
  d.push_pointer(50.0, 35.0, Down)
  assert_eq(d.cursor(), Some(ClosedHand))
  for y in ([60.0, 250.0] : Array[Float]) {
    d.push_pointer(50.0, y, Move)
    assert_eq(d.cursor(), Some(ClosedHand))
  }
  d.push_pointer(50.0, 60.0, Up)
  assert_eq(d.cursor(), Some(PointingHand))
}

///|
test "a cursor goes with its node, in the middle of its drag too" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let d = f.driver
  let scope = f.scope.child()
  let grip = @signal.NodeHandle::box(
    scope,
    d.scene(),
    10UL,
    layout=zoom_box(50.0, 20.0),
  )
  assert_true(f.page.append(grip))
  assert_true(d.bind_cursor(grip, _ => Some(ResizeRow)))
  assert_true(d.on_drag(grip, _ => ()))
  f.frame()
  d.push_pointer(50.0, 35.0, Down)
  assert_eq(d.cursor(), Some(ResizeRow))
  scope.dispose()
  assert_eq(d.cursor(), None)
  f.frame()
  assert_eq(d.cursor(), None)
  assert_false(d.bind_cursor(grip, _ => Some(ResizeRow)))
}

///|
test "a cursor by place gets the points the node was laid out in" {
  let f = zoom_fx(() => (2.0, 10.0, 20.0))
  let d = f.driver
  let seen : Array[@signal.CursorPoint] = []
  let node = f.add(10UL, zoom_box(100.0, 20.0))
  assert_true(
    d.bind_cursor(node, at => {
      seen.push(at)
      Some(if at.x - at.rect.x < 4.0 { ResizeLeftRight } else { OpenHand })
    }),
  )
  f.frame()
  let left = d.scene().accepted_node(node.id()).unwrap().window_rect()
  d.push_pointer(left.x + 7.0, left.y + 6.0, Move)
  assert_eq(d.cursor(), Some(ResizeLeftRight))
  let at = seen[seen.length() - 1]
  assert_eq((at.x - at.rect.x, at.y - at.rect.y), (3.5, 3.0))
  assert_eq((at.rect.w, at.rect.h, at.dragging), (100.0, 20.0, false))
  d.push_pointer(left.x + 9.0, left.y + 6.0, Move)
  assert_eq(d.cursor(), Some(OpenHand))
}

///|
test "selecting text keeps the I-beam wherever the pointer goes, without any binding" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let d = f.driver
  let text = @signal.TextBuffer::new(f.scope, initial="some text")
  d.mount_text_field(f.scope, f.page, 12UL, text, layout=zoom_box(100.0, 20.0))
  |> ignore
  f.frame()
  d.push_pointer(60.0, 40.0, Move)
  assert_eq(d.cursor(), Some(IBeam))
  d.push_pointer(60.0, 40.0, Down)
  d.push_pointer(60.0, 200.0, Move)
  assert_eq(d.cursor(), Some(IBeam))
  d.push_pointer(60.0, 200.0, Up)
  assert_eq(d.cursor(), None)
}
