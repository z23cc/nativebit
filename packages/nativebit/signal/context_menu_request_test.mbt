///|
fn menu_bytes(tag : Int32) -> FixedArray[Byte] {
  [tag.to_byte(), b'\x01', b'\x02']
}

///|
fn menu_req(
  tag : Int32,
  x : Float,
  y : Float,
  seq : UInt32,
) -> @signal.ContextMenuRequest {
  { bytes: menu_bytes(tag), x_pt: x, y_pt: y, trigger_seq_id: seq, }
}

///|
test "on_context_menu_with_seq delivers position and the triggering seq and records it" {
  let (d, main) = layered()
  assert_eq(d.last_context_menu_seq(), 0U)
  let hits : Array[(Float, Float, UInt32)] = []
  assert_true(
    d.on_context_menu_with_seq(main, (x, y, seq) => hits.push((x, y, seq))),
  )
  // Registering alone triggers nothing.
  assert_eq(d.last_context_menu_seq(), 0U)
  assert_true(lframe(d) is Staged(_))
  d.push_pointer(20.0, 30.0, Down, button=Secondary, seq_id=42U)
  assert_eq(hits, [(20.0, 30.0, 42U)])
  assert_eq(d.last_context_menu_seq(), 42U)
  // A Secondary Up and a primary press do not trigger or change it.
  d.push_pointer(20.0, 30.0, Up, button=Secondary, seq_id=42U)
  d.push_pointer(25.0, 35.0, Down, seq_id=50U)
  d.push_pointer(25.0, 35.0, Up, seq_id=50U)
  assert_eq(hits.length(), 1)
  assert_eq(d.last_context_menu_seq(), 42U)
  // The next Secondary press moves it, a large seq included.
  d.push_pointer(40.0, 50.0, Down, button=Secondary, seq_id=0xFFFFFFF0U)
  assert_eq(hits, [(20.0, 30.0, 42U), (40.0, 50.0, 0xFFFFFFF0U)])
  assert_eq(d.last_context_menu_seq(), 0xFFFFFFF0U)
}

///|
test "on_context_menu keeps its two-argument form and also records the seq" {
  let (d, main) = layered()
  let hits : Array[(Float, Float)] = []
  assert_true(d.on_context_menu(main, (x, y) => hits.push((x, y))))
  assert_true(lframe(d) is Staged(_))
  d.push_pointer(10.0, 12.0, Down, button=Secondary, seq_id=9U)
  assert_eq(hits, [(10.0, 12.0)])
  assert_eq(d.last_context_menu_seq(), 9U)
}

///|
test "on_context_menu_with_seq can register immediately after a refusal" {
  let (d, main) = layered()
  assert_true(lframe(d, submit=_ => Retry) is Staged(Retry))
  let hits = []
  assert_true(d.on_context_menu_with_seq(main, (_, _, seq) => hits.push(seq)))
  assert_true(lframe(d) is Staged(Accepted))
  d.push_pointer(20.0, 30.0, Down, button=Secondary, seq_id=42U)
  assert_eq(hits, [42U])
}

///|
test "request_context_menu without a seq inherits the last triggering seq" {
  let (d, main) = layered()
  assert_true(d.on_context_menu_with_seq(main, (_, _, _) => ()))
  assert_true(lframe(d) is Staged(_))
  // Before any trigger the inherited seq is 0.
  assert_true(d.request_context_menu(menu_bytes(1), 5.0, 6.0))
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, 5.0, 6.0, 0U)))
  d.push_pointer(20.0, 20.0, Down, button=Secondary, seq_id=42U)
  assert_eq(d.last_context_menu_seq(), 42U)
  assert_true(d.request_context_menu(menu_bytes(2), 20.0, 21.0))
  assert_eq(d.take_context_menu_request(), Some(menu_req(2, 20.0, 21.0, 42U)))
}

///|
test "request_context_menu with an explicit seq uses it, including zero" {
  let (d, main) = layered()
  assert_true(d.on_context_menu_with_seq(main, (_, _, _) => ()))
  assert_true(lframe(d) is Staged(_))
  d.push_pointer(20.0, 20.0, Down, button=Secondary, seq_id=42U)
  assert_true(
    d.request_context_menu(menu_bytes(3), 1.0, 2.0, trigger_seq_id=7U),
  )
  assert_eq(d.take_context_menu_request(), Some(menu_req(3, 1.0, 2.0, 7U)))
  // An explicit 0 is not the same as omitting the argument.
  assert_true(
    d.request_context_menu(menu_bytes(4), 1.0, 2.0, trigger_seq_id=0U),
  )
  assert_eq(d.take_context_menu_request(), Some(menu_req(4, 1.0, 2.0, 0U)))
  // The explicit value does not disturb what later requests inherit.
  assert_eq(d.last_context_menu_seq(), 42U)
  assert_true(d.request_context_menu(menu_bytes(5), 1.0, 2.0))
  assert_eq(d.take_context_menu_request(), Some(menu_req(5, 1.0, 2.0, 42U)))
}

///|
test "request_context_menu refuses an empty payload and keeps the earlier request" {
  let (d, _) = layered()
  assert_eq(d.take_context_menu_request(), None)
  assert_false(d.request_context_menu([], 1.0, 2.0))
  assert_false(d.request_context_menu([], 1.0, 2.0, trigger_seq_id=3U))
  assert_eq(d.take_context_menu_request(), None)
  assert_true(
    d.request_context_menu(menu_bytes(6), 3.0, 4.0, trigger_seq_id=1U),
  )
  assert_false(d.request_context_menu([], 9.0, 9.0, trigger_seq_id=2U))
  assert_eq(d.take_context_menu_request(), Some(menu_req(6, 3.0, 4.0, 1U)))
}

///|
test "a repeated request replaces the unconsumed one" {
  let (d, _) = layered()
  assert_true(
    d.request_context_menu(menu_bytes(7), 1.0, 1.0, trigger_seq_id=1U),
  )
  assert_true(
    d.request_context_menu(menu_bytes(8), 2.0, 2.0, trigger_seq_id=2U),
  )
  assert_true(
    d.request_context_menu(menu_bytes(9), 3.0, 3.0, trigger_seq_id=3U),
  )
  assert_eq(d.take_context_menu_request(), Some(menu_req(9, 3.0, 3.0, 3U)))
  // Exactly one request was staged.
  assert_eq(d.take_context_menu_request(), None)
}

///|
test "take_context_menu_request is None without a request and consumes exactly once" {
  let (d, _) = layered()
  assert_eq(d.take_context_menu_request(), None)
  assert_true(
    d.request_context_menu(menu_bytes(1), 8.0, 9.0, trigger_seq_id=5U),
  )
  let req = d.take_context_menu_request()
  assert_eq(req, Some(menu_req(1, 8.0, 9.0, 5U)))
  // Cleared immediately, with no `ContextMenuDismissed` event to do it.
  assert_eq(d.take_context_menu_request(), None)
  // A fresh request after consumption is staged again.
  assert_true(
    d.request_context_menu(menu_bytes(2), 1.0, 1.0, trigger_seq_id=6U),
  )
  assert_eq(d.take_context_menu_request(), Some(menu_req(2, 1.0, 1.0, 6U)))
}

///|
test "take_context_menu_request keeps the newest request during submit" {
  let (d, _) = layered()
  let result = lframe(d, submit=_ => {
    try! assert_true(d.is_in_frame())
    try! assert_true(
      d.request_context_menu(menu_bytes(1), 4.0, 5.0, trigger_seq_id=11U),
    )
    try! assert_eq(d.take_context_menu_request(), None)
    try! assert_eq(d.take_context_menu_request(), None)
    try! assert_true(
      d.request_context_menu(menu_bytes(2), 6.0, 7.0, trigger_seq_id=12U),
    )
    try! assert_eq(d.take_context_menu_request(), None)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_false(d.is_in_frame())
  assert_eq(d.take_context_menu_request(), Some(menu_req(2, 6.0, 7.0, 12U)))
  assert_eq(d.take_context_menu_request(), None)
}

///|
test "a context menu request is available once after Retry" {
  let (d, _) = layered()
  let result = lframe(d, submit=_ => {
    try! assert_true(
      d.request_context_menu(menu_bytes(1), 4.0, 5.0, trigger_seq_id=11U),
    )
    try! assert_eq(d.take_context_menu_request(), None)
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, 4.0, 5.0, 11U)))
  assert_true(lframe(d) is Staged(Accepted))
  assert_eq(d.take_context_menu_request(), None)
}

///|
test "taking a request cancels the pointer session so the late Up clicks nothing" {
  let (d, main) = layered()
  let button = lbtn(d, main.scope(), main, 2UL, 10)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(button.id()).unwrap()
  let (x, y) = (r.x + 2.0, r.y + 2.0)
  d.push_pointer(x, y, Down)
  assert_true(d.request_context_menu(menu_bytes(1), x, y, trigger_seq_id=3U))
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, x, y, 3U)))
  assert_false(d.scene().captured_pointer().is_present())
  assert_false(d.scene().hovered_id().is_present())
  d.push_pointer(x, y, Up)
  assert_eq(invoked(d), [])
  // The button still works for a fresh click afterwards.
  lclick(d, button)
  assert_eq(invoked(d), [10])
}

///|
test "without taking the request the same press does click, so the cancel is what stops it" {
  let (d, main) = layered()
  let button = lbtn(d, main.scope(), main, 2UL, 10)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(button.id()).unwrap()
  let (x, y) = (r.x + 2.0, r.y + 2.0)
  d.push_pointer(x, y, Down)
  assert_true(d.request_context_menu(menu_bytes(1), x, y))
  d.push_pointer(x, y, Up)
  assert_eq(invoked(d), [10])
}

///|
test "a take refused during submit does not cancel the pointer" {
  let (d, main) = layered()
  let button = lbtn(d, main.scope(), main, 2UL, 10)
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(button.id()).unwrap()
  let (x, y) = (r.x + 2.0, r.y + 2.0)
  d.push_pointer(x, y, Down)
  let result = lframe(d, submit=_ => {
    try! assert_true(
      d.request_context_menu(menu_bytes(1), x, y, trigger_seq_id=4U),
    )
    try! assert_eq(d.take_context_menu_request(), None)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  // The press survived the refused take, so its release still clicks.
  d.push_pointer(x, y, Up)
  assert_eq(invoked(d), [10])
  // The request was kept through all of it.
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, x, y, 4U)))
  assert_eq(d.take_context_menu_request(), None)
}

///|
test "taking a request cancels an open drag and the drag hears Cancel once" {
  let (d, main) = layered()
  let box = @signal.NodeHandle::box(
    main.scope(),
    d.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(60.0)),
  )
  assert_true(main.append(box))
  let phases : Array[@engine.PointerPhase] = []
  assert_true(d.on_drag(box, ev => phases.push(ev.phase)))
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(box.id()).unwrap()
  let (x, y) = (r.x + 10.0, r.y + 10.0)
  d.push_pointer(x, y, Down)
  d.push_pointer(x + 5.0, y, Move)
  assert_true(d.dragging())
  assert_eq(phases, [Down, Move])
  assert_true(d.request_context_menu(menu_bytes(1), x, y, trigger_seq_id=8U))
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, x, y, 8U)))
  assert_false(d.dragging())
  assert_eq(phases, [Down, Move, Cancel])
  // The release the native menu may swallow reaches no drag handler.
  d.push_pointer(x + 5.0, y, Up)
  assert_eq(phases, [Down, Move, Cancel])
  // Another take has nothing left to do.
  assert_eq(d.take_context_menu_request(), None)
  assert_eq(phases, [Down, Move, Cancel])
}

///|
test "a Secondary press that triggers the handler can stage a request the host takes at the next safe point" {
  let (d, main) = layered()
  let button = lbtn(d, main.scope(), main, 2UL, 10, w=100.0, h=100.0)
  assert_true(
    d.on_context_menu_with_seq(button, (x, y, seq) => {
      d.request_context_menu(menu_bytes(1), x, y, trigger_seq_id=seq) |> ignore
    }),
  )
  assert_true(lframe(d) is Staged(_))
  let r = d.scene().abs_rect(button.id()).unwrap()
  let (x, y) = (r.x + 4.0, r.y + 4.0)
  // The primary press is held while the right click arrives.
  d.push_pointer(x, y, Down)
  d.push_pointer(x, y, Down, button=Secondary, seq_id=77U)
  assert_eq(d.last_context_menu_seq(), 77U)
  // Rule F: the context menu already took the pointer, so the held press clicks nothing.
  d.push_pointer(x, y, Up)
  assert_eq(invoked(d), [])
  assert_eq(d.take_context_menu_request(), Some(menu_req(1, x, y, 77U)))
  assert_eq(d.take_context_menu_request(), None)
}
