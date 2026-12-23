///|
test "intrinsic deficits include internal gaps, padding, fixed and fractional tracks" {
  for (cols, rows) in [(2, 2), (99, 99), (0, -1)] {
    let s = Scene::new()
    let root = s.create_box(1UL, {
      ..LayoutStyle::default()
      .with_w(Pt(110))
      .with_grid([Fixed(20), Content], rows=[Content, Content]),
      gap: 4,
      pad_l: 3,
      pad_t: 5,
      overflow: Clip,
    })
    assert_true(s.set_root_node(root))
    let a = wrap_box(
      s,
      root,
      2UL,
      cull_fixed(80, 40).with_span(columns=cols, rows~),
    )
    let b = wrap_box(s, root, 3UL, cull_fixed(10, 10))
    s.layout(110, 200, DeterministicMetricsShaper::new())
    let r = s.layout_rect(a).unwrap()
    let t = s.layout_rect(b).unwrap()
    assert_eq((r.x, r.y), (3.0, 5.0))
    if cols > 1 {
      assert_eq((r.w, r.h, t.x, t.y), (80.0, 40.0, 3.0, 49.0))
    } else {
      assert_eq((r.w, r.h, t.x, t.y), (20.0, 40.0, 27.0, 5.0))
    }
  }
}

///|
fn grid_update(s : Scene, seed : Int32) -> Unit raise {
  let base = LayoutStyle::default()
  let columns = Array::make(2 + seed % 3, GridTrack::Fraction(1))
  let styles = [
    {
      ..base.with_w(Pt(120)).with_h(Pt(32)).with_grid(columns),
      overflow: Clip,
      gap: 2,
    },
    {
      ..cull_fixed(30, 20).with_span(columns=1 + seed % 4, rows=1 + seed % 2),
      overflow: Clip,
    },
    base.with_grid([Fraction(1), Fraction(2)]),
    base.with_h(Pt(Float::from_int(10 + seed % 30))),
    base.with_h(Pt(12)),
    base.with_h(Pt(60)),
  ]
  for i, st in styles {
    let key = (i + 1).to_uint64()
    let id = s.find_by_key(key)
    if s.is_valid(id) {
      s.set_layout(id, st) |> ignore
    } else if i == 0 {
      assert_true(s.set_root_node(s.create_box(key, st)))
    } else {
      wrap_box(
        s,
        s.find_by_key(if i == 3 || i == 4 { 3UL } else { 1UL }),
        key,
        st,
      )
      |> ignore
    }
  }
  s.layout(120, 32, DeterministicMetricsShaper::new())
  s.set_scroll_offset(s.root_id(), 0, 8)
  s.clear_dirty(dirty_layout)
}

///|
test "random span and column edits match a fresh scrolled nested grid" {
  let incremental = Scene::new()
  let mut seed = 53
  for _ in 0..<100 {
    seed = seed * 16807 % 65521
    grid_update(incremental, seed)
    let fresh = Scene::new()
    grid_update(fresh, seed)
    for key in [1UL, 2UL, 3UL, 4UL, 5UL, 6UL] {
      assert_eq(
        incremental.abs_rect(incremental.find_by_key(key)),
        fresh.abs_rect(fresh.find_by_key(key)),
      )
    }
  }
}

///|
test "grid reuses a clean subtree and reserves invisible cells until detached" {
  let s = Scene::new()
  let base = LayoutStyle::default()
  let root = s.create_box(
    1UL,
    base.with_w(Pt(90)).with_grid([Fraction(1), Fraction(2)]),
  )
  assert_true(s.set_root_node(root))
  let left = wrap_box(s, root, 2UL, base)
  let item = wrap_box(s, left, 3UL, base.with_h(Pt(8)))
  let right = wrap_box(s, root, 4UL, base)
  wrap_box(s, right, 5UL, base.with_h(Pt(30))) |> ignore
  let shaper = DeterministicMetricsShaper::new()
  s.layout(90, 90, shaper)
  s.clear_dirty(dirty_layout)
  let before = s.layout_reused
  assert_true(s.set_layout(item, base.with_h(Pt(14))))
  s.layout(90, 90, shaper)
  assert_true(s.layout_reused > before)
  assert_eq(s.layout_rect(right).unwrap().x, 30.0)
  assert_true(s.remove_subtree(left))
  s.layout(90, 90, shaper)
  assert_eq(s.layout_rect(right).unwrap().x, 0.0)
}
