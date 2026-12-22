///|
test "D1b3 p32 context menu hit and cancel_pointer_capture clears stuck press" {
  let (d, main) = layered()
  let s = main.scope()
  let hits : Array[(String, Float, Float)] = []
  assert_true(d.on_context_menu(main, (x, y) => hits.push(("panel", x, y))))
  let button = lbtn(d, s, main, 2UL, 10, w=120.0, h=40.0)
  let inner = @signal.NodeHandle::box(
    s,
    d.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(40.0)),
  )
  assert_true(main.append(inner))
  assert_true(d.on_context_menu(inner, (x, y) => hits.push(("inner", x, y))))
  assert_true(lframe(d) is Staged(_))
  lclick(d, button)
  assert_eq(invoked(d), [10])
  let r = d.scene().abs_rect(inner.id()).unwrap()
  let x = r.x + 20.0
  let y = r.y + 20.0
  d.push_pointer(20.0, 20.0, Down)
  d.push_pointer(x, y, Down, button=Secondary)
  assert_eq(hits, [("inner", x, y)])
  // Rule F ends the primary press before the context handler runs.
  assert_false(d.cancel_pointer_capture())
  d.push_pointer(20.0, 20.0, Up)
  assert_eq(invoked(d), [])
  d.push_pointer(20.0, 20.0, Down, button=Secondary)
  d.push_pointer(20.0, 20.0, Up, button=Secondary)
  assert_eq(hits, [("inner", x, y), ("panel", 20.0, 20.0)])
  d.push_pointer(20.0, 20.0, Move)
  d.push_pointer(20.0, 20.0, Down)
  assert_true(d.cancel_pointer_capture())
  assert_false(d.scene().captured_pointer().is_present())
  assert_false(d.scene().hovered_id().is_present())
  d.push_pointer(20.0, 20.0, Up)
  assert_eq(invoked(d), [])
  lclick(d, button)
  assert_eq(invoked(d), [10])
}

///|
test "D1b3 p32 context menu stays within the popup and an outside secondary press only dismisses" {
  let (d, main) = layered()
  let open = main.scope().signal(true)
  let dismissed = []
  let hits = []
  assert_true(d.on_context_menu(main, (x, y) => hits.push((x, y))))
  popover(d, 10UL, open, dismissed, placement=ViewportOffset(160.0, 10.0), (
    s,
    mount,
  ) => lbtn(d, s, mount, 11UL, 11, w=100.0, h=80.0) |> ignore)
  assert_true(lframe(d) is Staged(_))
  d.push_pointer(180.0, 30.0, Down, button=Secondary)
  assert_eq(hits, [])
  assert_eq(dismissed, [])
  d.push_pointer(20.0, 20.0, Down, button=Secondary)
  assert_eq(dismissed, [10UL])
  assert_eq(hits, [])
  lframe(d) |> ignore
  d.push_pointer(20.0, 20.0, Down, button=Secondary)
  assert_eq(hits, [(20.0, 20.0)])
}

///|
test "D1b3 p32 context menu overlapping siblings bubbles to parent not covered sibling" {
  let (d, main) = layered()
  let s = main.scope()
  let hits = []
  assert_true(d.on_context_menu(main, (x, y) => hits.push(("parent", x, y))))
  let size = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(50.0))
  let back = @signal.NodeHandle::box(s, d.scene(), 2UL, layout=size)
  assert_true(main.append(back))
  assert_true(d.on_context_menu(back, (x, y) => hits.push(("back", x, y))))
  let front = @signal.NodeHandle::box(s, d.scene(), 3UL, layout={
    ..size,
    margin_t: -50.0,
  })
  assert_true(main.append(front))
  assert_true(d.register_action(front, 30))
  assert_true(lframe(d) is Staged(_))
  assert_eq(d.scene().abs_rect(front.id()), d.scene().abs_rect(back.id()))
  lclick_at(d, 25.0, 25.0)
  assert_eq(invoked(d), [30])
  d.push_pointer(25.0, 25.0, Down, button=Secondary)
  assert_eq(hits, [("parent", 25.0, 25.0)])
}

///|
/// base/popup_runtime_test: custom popover padding lies over an actionable button.
test "D1b3 custom popover surface blocks background button clicks" {
  let (d, main) = layered()
  let s = main.scope()
  lbtn(d, s, main, 501UL, 1, w=130.0, h=30.0) |> ignore
  let under = lbtn(d, s, main, 502UL, 2, w=180.0, h=90.0)
  let dismissed = []
  popover(d, 503UL, s.signal(true), dismissed, anchor_key=501UL, (sc, mount) => {
    let panel = @signal.NodeHandle::box(sc, d.scene(), 504UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(240.0)),
      pad_t: 24.0,
      pad_l: 24.0,
      pad_b: 24.0,
      pad_r: 24.0,
    })
    mount.append(panel) |> ignore
    lbtn(d, sc, panel, 505UL, 3, h=30.0) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  let panel = d.scene().abs_rect(d.scene().find_unique_by_key(504UL)).unwrap()
  let b = d.scene().abs_rect(under.id()).unwrap()
  let x = panel.x + 40.0
  let y = panel.y + 16.0
  assert_true(x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h)
  lclick_at(d, x, y)
  assert_eq(invoked(d), [])
  assert_eq(dismissed, [])
  lclick_at(d, x, panel.y + 32.0)
  assert_eq(invoked(d), [3])
}
