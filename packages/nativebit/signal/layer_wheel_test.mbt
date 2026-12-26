///|
/// A layered window whose page is a list 400 points wide and 200 high, of rows 20 high.
fn wheel_list() -> (@signal.SceneDriver, @signal.VirtualListHandle) raise {
  let (d, main) = layered()
  let scope = main.scope()
  let list = @signal.mount_virtual_list(
    scope,
    main,
    0x40UL,
    row_h=20.0,
    viewport_h=200.0,
    () => 1000,
    (s, p, i) => {
      let b = @signal.NodeHandle::box(
        s,
        d.scene(),
        0x1000UL + i.to_uint64(),
        layout=@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(20.0)),
      )
      p.append(b) |> ignore
      d.register_action(b, 1000 + i) |> ignore
    },
  )
  d.track_virtual_list(list)
  assert_true(lframe(d) is Staged(_))
  (d, list)
}

///|
fn offset_y(d : @signal.SceneDriver, n : @signal.NodeHandle) -> Double {
  d.scene().scroll_offset_d(n.id()).unwrap_or((-1.0, -1.0)).1
}

///|
test "a wheel over a row that went away since the frame still scrolls the list" {
  let (d, list) = wheel_list()
  let shown = d.scene().hit_test_accepted(50.0, 50.0)
  assert_true(d.push_scroll(50.0, 50.0, 0.0, 2000.0))
  assert_false(d.scene().is_valid(shown))
  assert_eq(offset_y(d, list.node()), 2000.0)
  assert_true(d.push_scroll(50.0, 50.0, 0.0, 60.0))
  assert_eq(offset_y(d, list.node()), 2060.0)
  // A press there finds nobody.
  lclick_at(d, 50.0, 50.0)
  assert_eq(invoked(d), [])
}

///|
test "a popup that went away since the frame still keeps the wheel and presses from the page" {
  let (d, list) = wheel_list()
  let open = d.root_scope().signal(true)
  popover(d, 0x700UL, open, [], (s, m) => {
    lbtn(d, s, m, 0x701UL, 70, w=120.0, h=80.0) |> ignore
  })
  assert_true(lframe(d) is Staged(_))
  let button = d.scene().find_by_key(0x701UL)
  let r = d.scene().abs_rect(button).unwrap()
  let (x, y) = (r.x + 5.0, r.y + 5.0)
  assert_true(y < 200.0)
  d.invoke_app(() => open.set(false))
  assert_false(d.scene().is_valid(button))
  assert_false(d.push_scroll(x, y, 0.0, 60.0))
  assert_eq(offset_y(d, list.node()), 0.0)
  lclick_at(d, x, y)
  assert_eq(invoked(d), [])
  // Once the window shows it gone, the page has the wheel again.
  assert_true(lframe(d) is Staged(_))
  assert_true(d.push_scroll(x, y, 0.0, 60.0))
  assert_eq(offset_y(d, list.node()), 60.0)
}

///|
test "a modal keeps the wheel from the page from the moment it opens" {
  let (d, list) = wheel_list()
  let open = d.root_scope().signal(false)
  popover(d, 0x700UL, open, [], modal=true, (s, m) => {
    lbtn(d, s, m, 0x701UL, 70) |> ignore
  })
  assert_true(lframe(d) is Staged(_) || !d.needs_frame())
  // A flick of the page is under way.
  assert_true(
    d.push_scroll(50.0, 180.0, 0.0, 40.0, phase=Changed, now_ns=1_000UL),
  )
  assert_true(
    d.push_scroll(50.0, 180.0, 0.0, 40.0, momentum=Began, now_ns=2_000UL),
  )
  let at = offset_y(d, list.node())
  d.invoke_app(() => open.set(true))
  for i in 0..<2 {
    assert_false(
      d.push_scroll(50.0, 180.0, 0.0, 40.0, momentum=Changed, now_ns=3_000UL),
    )
    if i == 0 {
      assert_true(lframe(d) is Staged(_))
    }
  }
  assert_false(
    d.push_scroll(50.0, 180.0, 0.0, 0.0, momentum=Ended, now_ns=4_000UL),
  )
  assert_eq(offset_y(d, list.node()), at)
  // The page's flick is over, so the modal hovers.
  let button = d.scene().find_by_key(0x701UL)
  let r = d.scene().abs_rect(button).unwrap()
  d.push_pointer(r.x + 5.0, r.y + 5.0, Move)
  assert_eq(d.scene().hovered_id(), button)
}
