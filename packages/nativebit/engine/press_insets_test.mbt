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
test "retired insets still shield the row but never beat a real sibling" {
  let (s, root, left) = direct_ext_scene()
  let style = @engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16))
  let right = s.create_box(3, style.with_press_insets(left=24))
  s.set_layout(root, {
    ..style.with_w(Pt(300)).with_h(Pt(200)),
    direction: Row,
    gap: 8,
  })
  |> ignore
  s.set_layout(left, style) |> ignore
  assert_true(s.append_child(root, right))
  for id in [root, left, right] {
    assert_true(s.set_action(id, 1, id.idx))
  }
  direct_ext_frame(s, 1, Accepted)
  assert_true(
    s.apply_pointer(1U, Down, 32, 8) is Captured(id, _, _) && id == right,
  )
  assert_true(s.remove_subtree(right))
  direct_ext_frame(s, 2, Retry)
  assert_eq(s.apply_pointer(1U, Up, 32, 8), NoOp)
  assert_eq(s.apply_pointer(2U, Down, 20, 8), NoOp)
  assert_eq(s.apply_pointer_ext(3U, Down, 32, 8), NoOp)
  assert_eq(s.hit_test_context_menu_candidates_ext(32, 8), [])
  assert_true(
    s.apply_pointer(4U, Down, 12, 8) is Captured(id, _, _) && id == left,
  )
  assert_true(
    s.apply_pointer(4U, Up, 12, 8) is ClickCompleted(id, _, _) && id == left,
  )
}

///|
test "removed text inputs cannot start or continue a selection" {
  let (s, _, field) = direct_ext_scene()
  assert_true(
    s.set_control_flags(field, @engine.ctrl_focusable | @engine.ctrl_text_input),
  )
  direct_ext_frame(s, 1, Accepted)
  assert_true(
    s.apply_pointer(1U, Down, 4, 4) is TextInputDown(id, _, _) && id == field,
  )
  assert_true(s.remove_subtree(field))
  assert_eq(s.apply_pointer(1U, Move, 5, 5), NoOp)
  assert_eq(s.apply_pointer(1U, Up, 5, 5), NoOp)
  assert_eq(s.apply_pointer_ext(2U, Down, 4, 4), NoOp)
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

///|
fn inset_in_row(
  flags : UInt32,
  ext : Bool,
  shield~ : Bool = false,
) -> Unit raise {
  let (s, row, cell) = direct_ext_scene()
  let icon = s.create_box(3, {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(16))
    .with_h(Pt(16))
    .with_press_insets(left=12),
    margin_l: 24,
  })
  let sibling = s.create_box(
    4,
    @engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16)),
  )
  s.set_layout(row, {
    ..@engine.LayoutStyle::default().with_w(Pt(300)).with_h(Pt(200)),
    direction: Row,
  })
  |> ignore
  s.set_layout(cell, {
    ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
    margin_l: -16,
  })
  |> ignore
  assert_true(s.replace_children(row, [sibling, cell]))
  assert_true(s.append_child(cell, icon))
  for id in [row, sibling, icon] {
    s.set_action(id, 1, 1) |> ignore
  }
  if shield {
    s.set_control_flags(cell, @engine.ctrl_pointer_barrier) |> ignore
  }
  s.set_control_flags(row, flags) |> ignore
  if ext {
    direct_ext_frame(s, 1, Accepted)
  } else {
    s.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    s.publish_accepted_snapshot(300, 200)
  }
  let press = (p, x) => {
    if ext {
      s.apply_pointer_ext(1U, p, x, 8)
    } else {
      s.apply_pointer(1U, p, x, 8)
    }
  }
  for
    point in (
      [(14, if shield { icon } else { sibling }), (26, icon), (20, icon)] :
      Array[(Float, @engine.StableId)]) {
    let (x, target) = point
    let down = press(Down, x)
    let up = press(Up, x)
    if flags == @engine.ctrl_disabled {
      assert_true(down is NoOp && up is NoOp)
    } else {
      assert_true(down is Captured(id, _, _) && id == target)
      assert_true(up is ClickCompleted(id, _, _) && id == target)
    }
  }
}

///|
test "an inset beats a clickable row but not a sibling" {
  for ext in [false, true] {
    inset_in_row(0U, ext)
  }
}

///|
test "an inset beats its pointer barrier but not a sibling" {
  for ext in [false, true] {
    inset_in_row(@engine.ctrl_pointer_barrier, ext)
  }
}

///|
test "disabled ancestors block real and extended press targets equally" {
  for ext in [false, true] {
    inset_in_row(@engine.ctrl_disabled, ext)
  }
}

///|
test "an actionless barrier behind the inset stops the search before a covered branch" {
  for ext in [false, true] {
    inset_in_row(0U, ext, shield=true)
  }
}

///|
test "a pointer over a node that is gone hovers nothing" {
  for ext in [false, true] {
    let (s, _, left) = direct_ext_scene()
    s.set_layout(
      left,
      @engine.LayoutStyle::default().with_w(Pt(16)).with_h(Pt(16)),
    )
    |> ignore
    s.set_action(left, 1, 1) |> ignore
    direct_ext_frame(s, 1, Accepted)
    if !ext {
      s.publish_accepted_snapshot(300, 200)
    }
    let move_to = x => {
      let _ = if ext {
        s.apply_pointer_ext(0U, Move, x, 8)
      } else {
        s.apply_pointer(0U, Move, x, 8)
      }
    }
    move_to(8)
    assert_true(s.hovered_id() == left)
    s.remove_subtree(left) |> ignore
    move_to(9)
    assert_false(s.hovered_id().is_present())
  }
}
