///|
test "absolute edges follow parent writing mode and take priority over physical insets" {
  let s = Scene::new()
  let root = s.create_box(1UL, {
    ..cull_fixed(100, 80),
    pad_l: 8,
    border_width: 2,
  })
  assert_true(s.set_root_node(root))
  let item = wrap_box(
    s,
    root,
    2UL,
    cull_fixed(16, 12).with_absolute(
      start=Pct(25),
      left=Pt(7),
      right=Pt(5),
      bottom=Pt(4),
    ),
  )
  let fill = wrap_box(
    s,
    root,
    3UL,
    LayoutStyle::default().with_absolute(
      left=Pt(1),
      right=Pt(5),
      top=Pt(2),
      bottom=Pt(4),
    ),
  )
  let flow = WritingFlow::new(s)
  let port = flow.port(DeterministicMetricsShaper::new())
  for rtl in [false, true, false] {
    flow.set(None, Some(if rtl { Rtl } else { Ltr }))
    s.layout(100, 80, port)
    let r = s.layout_rect(item).unwrap()
    assert_eq((r.x, r.y), (if rtl { 58.0F } else { 26.0F }, 62.0F))
    let f = s.layout_rect(fill).unwrap()
    assert_eq((f.x, f.y, f.w, f.h), (3.0, 4.0, 90.0, 70.0))
  }
  assert_eq(inset(Pct(50), -1), None)
}

///|
test "absolute stacking is stable, clipped and frozen until accept, leaving tree links alone" {
  for presented in [false, true] {
    let s = Scene::new()
    let root = s.create_box(1UL, { ..cull_fixed(60, 40), overflow: Clip, })
    assert_true(s.set_root_node(root))
    let st = cull_fixed(80, 25)
    let a = wrap_box(s, root, 2UL, st.with_absolute(z=2))
    let b = wrap_box(s, root, 3UL, st.with_absolute(z=2))
    let c = wrap_box(s, root, 4UL, st)
    p1_hit_settle(s)
    p1_hit_submit(s, presented, Accepted)
    assert_eq(s.scroll_limits(root).0, 20.0)
    assert_eq(s.hit_test_accepted(10, 10), b)
    assert_false(s.hit_test_accepted(70, 10).is_present())
    assert_eq(s.first_child[root.idx], a.idx)
    assert_eq(s.next_sibling[b.idx], c.idx)
    assert_true(s.set_layout(a, st.with_absolute(z=3)))
    p1_hit_settle(s)
    p1_hit_submit(s, presented, Retry)
    assert_eq(s.hit_test_accepted(10, 10), b)
    p1_hit_submit(s, presented, Accepted)
    assert_eq(s.hit_test_accepted(10, 10), a)
  }
}
