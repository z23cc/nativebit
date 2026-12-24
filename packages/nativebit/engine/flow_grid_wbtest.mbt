///|
test "wrapped columns reverse per line and share hit order with absolute siblings" {
  let s = Scene::new()
  let root = s.create_box(1UL, {
    ..cull_fixed(100, 70).with_flow(reverse=true, wrap=true),
    gap: 4,
    justify_content: SpaceEvenly,
  })
  assert_true(s.set_root_node(root))
  let ids : Array[Int32] = []
  for i in 0..<3 {
    ids.push(wrap_box(s, root, i.to_uint64() + 2UL, cull_fixed(20, 30)).idx)
  }
  let top = wrap_box(
    s,
    root,
    10UL,
    cull_fixed(10, 12).with_absolute(top=Pt(36)),
  )
  p1_hit_settle(s)
  p1_hit_submit(s, false, Accepted)
  assert_eq(s.rects[ids[0]].y, 38.0)
  assert_eq(s.rects[ids[1]].y, 2.0)
  assert_eq((s.rects[ids[2]].x, s.rects[ids[2]].y), (24.0, 20.0))
  assert_eq(s.accepted_hits.map(e => e.id.idx), [
    root.idx,
    ids[2],
    ids[1],
    ids[0],
    top.idx,
  ])
  assert_eq(s.hit_test_accepted(5, 39), top)
  assert_eq(s.first_child[root.idx], ids[0])
}

///|
test "baseline uses first shaped line, ignores absolute text and sizes to descent" {
  let s = Scene::new()
  let root = s.create_box(1UL, {
    ..LayoutStyle::default().with_w(Pt(180)),
    direction: Row,
    align_items: Baseline,
    justify_content: SpaceAround,
  })
  assert_true(s.set_root_node(root))
  let box = wrap_box(s, root, 2UL, cull_fixed(10, 36))
  for i, size in [10.0F, 22.0F, 70.0F] {
    let base = { ..LayoutStyle::default(), pad_t: 3, }
    let id = s.create_text(
      i.to_uint64() + 3UL,
      if i == 2 {
        base.with_absolute()
      } else {
        base
      },
      "A",
      { ..TextStyle::default(), font_size_pt: size, },
    )
    assert_true(s.append_child(root, id))
  }
  s.layout(180, 120, DeterministicMetricsShaper::new())
  assert_true(s.rects[box.idx].x > 0)
  let mut height = 36.0F
  for i in [box.idx + 1, box.idx + 2] {
    let r = s.rects[i]
    assert_true(
      (r.y + 3 + s.shaped[i].unwrap().lines[0].baseline_y_pt - 36).abs() < 0.001,
    )
    height = height.max(r.y + r.h)
  }
  assert_eq(s.rects[root.idx].h, height)
}

///|
test "dense positioning reserves later spans and collapses empty repeat tracks" {
  let s = Scene::new()
  let base = { ..cull_fixed(200, 100), gap: 4, }
  let grid = mode => {
    base.with_repeat(44, mode, rows=[Fixed(20), Fixed(20)]).with_dense()
  }
  let root = s.create_box(1UL, grid(Fill))
  assert_true(s.set_root_node(root))
  let item = cull_fixed(10, 10)
  let wide = wrap_box(s, root, 2UL, item.with_span(columns=2))
  let hole = wrap_box(s, root, 3UL, item)
  let fixed = wrap_box(s, root, 4UL, item.with_cell(column=1, row=0))
  let shaper = DeterministicMetricsShaper::new()
  s.layout(200, 100, shaper)
  assert_eq(s.rects[wide.idx].x, 102.0)
  assert_eq(s.rects[fixed.idx].x, 51.0)
  assert_eq(s.rects[hole.idx].x, 0.0)
  assert_false(s.children_y_sorted[root.idx])
  assert_true(s.set_layout(wide, item.with_absolute()))
  assert_true(s.set_layout(root, grid(Fit)))
  s.layout(200, 100, shaper)
  assert_eq(s.rects[fixed.idx].x, 102.0)
  assert_eq(s.rects[hole.idx].w, 98.0)
  assert_eq(grid_axis([MinMax(60, 1), Fraction(3)], [], true, 100, 0), [
    60.0F, 40.0F,
  ])
}
