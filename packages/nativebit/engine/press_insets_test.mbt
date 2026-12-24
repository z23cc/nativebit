///|
test "actual targets beat adjacent insets and the topmost inset wins between targets" {
  for ext in [false, true] {
    let (s, root, left) = direct_ext_scene()
    let style = @engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16))
    let right = s.create_box(3, style.with_press_insets(left=24))
    s.set_layout(root, {
      ..style.with_w(Pt(300)).with_h(Pt(200)),
      direction: Row,
      gap: 8,
    })
    |> ignore
    s.set_layout(left, style.with_press_insets(left=-10, right=24, bottom=8))
    |> ignore
    s.append_child(root, right) |> ignore
    s.set_action(left, 1, 1) |> ignore
    s.set_action(right, 1, 2) |> ignore
    direct_ext_frame(s, 1, Accepted)
    if !ext {
      s.publish_accepted_snapshot(300, 200)
    }
    let press = (p, x, y) => {
      if ext {
        s.apply_pointer_ext(1U, p, x, y)
      } else {
        s.apply_pointer(1U, p, x, y)
      }
    }
    for
      pt in (
        [
          (1, 8, left),
          (12, 8, left),
          (32, 8, right),
          (20, 8, right),
          (8, 22, left),
        ] : Array[(Float, Float, @engine.StableId)]) {
      let (x, y, want) = pt
      assert_true(press(Down, x, y) is Captured(got, _, _) && got == want)
      assert_eq(s.captured_rect().w, 16)
      assert_true(press(Up, x, y) is ClickCompleted(got, _, _) && got == want)
    }
    assert_false(s.hovered_id() == left)
    assert_false(s.hit_test_accepted_ext(8, 22) == left)
    assert_eq(s.accepted_node(left).unwrap().window_rect().w, 16)
    press(Down, 2, 3) |> ignore
    assert_true(press(Up, 2, 21) is ClickCompleted(at, _, _) && at == left)
  }
}

///|
test "a rotated and scaled parent's clip cuts the expanded local press rectangle" {
  let (s, _, parent) = direct_ext_scene()
  let st = @engine.LayoutStyle::default()
  s.set_layout(parent, {
    ..st.with_w(Pt(48)).with_h(Pt(48)),
    margin_l: 80,
    margin_t: 60,
    overflow: Clip,
  })
  |> ignore
  s.set_node_transform(parent, turned_by(90, scale=1.5), []) |> ignore
  let card = s.create_box(
    9,
    st.with_w(Pt(16)).with_h(Pt(16)).with_press_insets(right=40, bottom=-1),
  )
  s.set_action(card, 1, 1) |> ignore
  s.append_child(parent, card) |> ignore
  direct_ext_frame(s, 1, Accepted)
  let real = s.accepted_node(card).unwrap()
  for
    pt in (
      [(42, 8, true), (51, 8, false), (8, 17, false)] :
      Array[(Float, Float, Bool)]) {
    let (x, y) = real.window_point(pt.0, pt.1)
    assert_false(real.contains(x, y))
    s.apply_pointer_ext(1U, Down, x, y) |> ignore
    assert_eq(
      s.apply_pointer_ext(1U, Up, x, y) is ClickCompleted(_, _, _),
      pt.2,
    )
  }
}
