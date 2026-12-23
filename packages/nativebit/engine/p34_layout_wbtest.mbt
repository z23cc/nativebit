///|
fn wrap_box(
  scene : Scene,
  parent : StableId,
  key : UInt64,
  style : LayoutStyle,
) -> StableId raise {
  let child = scene.create_box(key, style)
  assert_true(scene.append_child(parent, child))
  child
}

///|
fn wrap_tree() -> Scene raise {
  let scene = Scene::new()
  let full = LayoutStyle::default().with_w(Pct(100.0))
  let root = scene.create_box(1UL, { ..full, pad_t: 2.0, pad_b: 3.0, })
  assert_true(scene.set_root_node(root))
  let column = wrap_box(scene, root, 2UL, full)
  let row = wrap_box(scene, column, 3UL, {
    ..full,
    direction: Row,
    flex_wrap: true,
    gap: 4.0,
  })
  ignore(wrap_box(scene, row, 4UL, cull_fixed(40.0, 10.0)))
  ignore(wrap_box(scene, row, 5UL, cull_fixed(56.0, 16.0)))
  ignore(wrap_box(scene, column, 6UL, cull_fixed(10.0, 7.0)))
  scene
}

///|
test "Row wraps one point past exact fit and resizes auto-height ancestors in both directions" {
  let scene = wrap_tree()
  let shaper = DeterministicMetricsShaper::new()
  let widths : Array[Float] = [100.0, 99.0, 100.0]
  for width in widths {
    scene.layout(width, 200.0, shaper)
    scene.clear_dirty(dirty_layout)
    let fresh = wrap_tree()
    fresh.layout(width, 200.0, DeterministicMetricsShaper::new())
    for key in [1UL, 2UL, 3UL, 4UL, 5UL, 6UL] {
      assert_eq(
        scene.layout_rect(scene.find_by_key(key)),
        fresh.layout_rect(fresh.find_by_key(key)),
      )
    }
    let row_h : Float = if width == 100.0 { 16.0 } else { 30.0 }
    let second = scene.layout_rect(scene.find_by_key(5UL)).unwrap()
    if width == 100.0 {
      assert_eq((second.x, second.y), (44.0, 0.0))
    } else {
      assert_eq((second.x, second.y), (0.0, 14.0))
    }
    assert_eq(scene.layout_rect(scene.find_by_key(3UL)).unwrap().h, row_h)
    assert_eq(scene.layout_rect(scene.find_by_key(6UL)).unwrap().y, row_h)
    assert_eq(scene.layout_rect(scene.find_by_key(2UL)).unwrap().h, row_h + 7.0)
    assert_eq(scene.layout_rect(scene.root_id()).unwrap().h, row_h + 12.0)
  }
}

///|
test "Row flexes each line separately and measures nested wraps at the placed widths" {
  let scene = Scene::new()
  let row : LayoutStyle = {
    ..LayoutStyle::default().with_w(Pt(100.0)),
    direction: Row,
    flex_wrap: true,
  }
  let root = scene.create_box(1UL, { ..row, gap: 4.0, })
  assert_true(scene.set_root_node(root))
  let grow : LayoutStyle = { ..row.with_w(Pt(30.0)), flex_grow: 1.0, }
  let first = wrap_box(scene, root, 2UL, grow)
  let second = wrap_box(scene, root, 3UL, { ..grow, flex_grow: 3.0, })
  let third = wrap_box(scene, root, 4UL, row.with_w(Pt(120.0)))
  // Growing 30 to 39 fits two 19pt items. Shrinking 120 to 100 splits two 55pt items.
  ignore(wrap_box(scene, first, 5UL, cull_fixed(19.0, 10.0)))
  ignore(wrap_box(scene, first, 6UL, cull_fixed(19.0, 10.0)))
  ignore(wrap_box(scene, third, 7UL, cull_fixed(55.0, 10.0)))
  let last = wrap_box(scene, third, 8UL, cull_fixed(55.0, 10.0))
  scene.layout(100.0, 200.0, DeterministicMetricsShaper::new())
  assert_eq(scene.abs_rect(first), Some(@nb.Rect::new(0.0, 0.0, 39.0, 10.0)))
  assert_eq(scene.abs_rect(second), Some(@nb.Rect::new(43.0, 0.0, 57.0, 10.0)))
  assert_eq(scene.abs_rect(third), Some(@nb.Rect::new(0.0, 14.0, 100.0, 20.0)))
  assert_eq(scene.layout_rect(last).unwrap().y, 10.0)
  assert_eq(scene.layout_rect(root).unwrap().h, 34.0)
}

///|
test "Row counts gaps around a zero-size item and places an unshrinkable oversized item alone" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, {
    ..LayoutStyle::default().with_w(Pt(50.0)),
    direction: Row,
    flex_wrap: true,
    gap: 3.0,
  })
  assert_true(scene.set_root_node(root))
  let big = wrap_box(scene, root, 2UL, cull_fixed(60.0, 9.0))
  ignore(wrap_box(scene, root, 3UL, cull_fixed(22.0, 10.0)))
  let zero = wrap_box(scene, root, 4UL, cull_fixed(0.0, 0.0))
  let last = wrap_box(scene, root, 5UL, cull_fixed(22.0, 8.0))
  scene.layout(50.0, 100.0, DeterministicMetricsShaper::new())
  assert_eq(scene.abs_rect(big), Some(@nb.Rect::new(0.0, 0.0, 60.0, 9.0)))
  let z = scene.layout_rect(zero).unwrap()
  assert_eq((z.x, z.y, z.w, z.h), (25.0, 12.0, 0.0, 0.0))
  assert_eq(scene.abs_rect(last), Some(@nb.Rect::new(28.0, 12.0, 22.0, 8.0)))
  let r = scene.layout_rect(root).unwrap()
  assert_eq((r.h, r.content_w), (22.0, 60.0))
}

///|
test "align_self inherits and overrides cross-axis alignment in Row and Column" {
  let directions : Array[FlexDirection] = [Row, Column]
  let modes : Array[AlignSelf] = [Auto, Start, Center, End, Stretch]
  let offsets : Array[Float] = [30.0, 0.0, 15.0, 30.0, 0.0]
  for direction in directions {
    let scene = Scene::new()
    let root = scene.create_box(1UL, {
      ..cull_fixed(40.0, 40.0),
      direction,
      align_items: End,
    })
    assert_true(scene.set_root_node(root))
    let children : Array[StableId] = []
    for i, align_self in modes {
      let cross : Dim = if align_self is Stretch { Auto } else { Pt(10.0) }
      let style = if direction is Row {
        cull_fixed(8.0, 0.0).with_h(cross)
      } else {
        cull_fixed(0.0, 8.0).with_w(cross)
      }
      children.push(
        wrap_box(scene, root, i.to_uint64() + 2UL, { ..style, align_self, }),
      )
    }
    scene.layout(40.0, 40.0, DeterministicMetricsShaper::new())
    for i, child in children {
      let r = scene.layout_rect(child).unwrap()
      let (offset, size) = if direction is Row {
        (r.y, r.h)
      } else {
        (r.x, r.w)
      }
      assert_eq(offset, offsets[i])
      assert_eq(size, if modes[i] is Stretch { 40.0 } else { 10.0 })
    }
  }
}

///|
test "reconcile updates auto height and line alignment after single-field edits" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let build = (flex_wrap : Bool, align_self : AlignSelf) => {
    let arena = FrameArena::new()
    let style : LayoutStyle = {
      ..LayoutStyle::default().with_w(Pt(50.0)),
      direction: Row,
      flex_wrap,
      align_items: Start,
    }
    let row = arena.push_box(-1, 1UL, style, None, -1, -1)
    let _ = arena.push_box(row, 2UL, cull_fixed(50.0, 20.0), None, -1, -1)
    let _ = arena.push_box(row, 3UL, cull_fixed(25.0, 12.0), None, -1, -1)
    let child : LayoutStyle = { ..cull_fixed(25.0, 4.0), align_self, }
    let _ = arena.push_box(row, 4UL, child, None, -1, -1)
    arena.set_root(row)
    scene.reconcile(arena)
    scene.layout(50.0, 100.0, shaper)
    scene.clear_dirty(dirty_layout)
  }
  build(false, Auto)
  let root = scene.root_id()
  let last = scene.find_by_key(4UL)
  assert_eq(scene.layout_rect(root).unwrap().h, 20.0)
  assert_eq(scene.layout_rect(last).unwrap().y, 0.0)
  build(true, Auto)
  assert_eq(scene.layout_rect(root).unwrap().h, 32.0)
  assert_eq(scene.layout_rect(last).unwrap().y, 20.0)
  build(true, End)
  assert_eq(scene.layout_rect(last).unwrap().y, 28.0)
  build(false, End)
  assert_eq(scene.layout_rect(root).unwrap().h, 20.0)
  assert_eq(scene.layout_rect(last).unwrap().y, 16.0)
}

///|
test "changing only flex_wrap reflows a fixed boundary and only align_self repositions it" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(100.0, 80.0),
    align_items: Start,
  })
  assert_true(scene.set_root_node(root))
  let style : LayoutStyle = {
    ..cull_fixed(60.0, 40.0),
    direction: Row,
    overflow: Clip,
  }
  let row = wrap_box(scene, root, 2UL, style)
  ignore(wrap_box(scene, row, 3UL, cull_fixed(40.0, 12.0)))
  let last = wrap_box(scene, row, 4UL, cull_fixed(40.0, 10.0))
  scene.layout(100.0, 80.0, shaper)
  scene.clear_dirty(dirty_layout)
  assert_true(scene.is_relayout_boundary(row.idx))
  assert_eq(scene.layout_rect(last).unwrap().x, 40.0)
  let wrapped : LayoutStyle = { ..style, flex_wrap: true, }
  assert_true(scene.set_layout(row, wrapped))
  scene.layout(100.0, 80.0, shaper)
  assert_eq(scene.abs_rect(last), Some(@nb.Rect::new(0.0, 12.0, 40.0, 10.0)))
  scene.clear_dirty(dirty_layout)
  assert_true(scene.is_relayout_boundary(row.idx))
  let aligned : LayoutStyle = { ..wrapped, align_self: End, }
  assert_true(scene.set_layout(row, aligned))
  scene.layout(100.0, 80.0, shaper)
  assert_eq(scene.abs_rect(last), Some(@nb.Rect::new(40.0, 12.0, 40.0, 10.0)))
  scene.clear_dirty(dirty_layout)
  let before = scene.layout_work()
  scene.reset_measure_cache_stats()
  assert_false(scene.set_layout(row, aligned))
  scene.layout(100.0, 80.0, shaper)
  assert_eq(scene.layout_work(), before)
  assert_eq(scene.measure_cache_stats(), (0, 0))
}

///|
test "a wrapping row sized to its content keeps it on one line at fractional sizes" {
  let mut bad = 0
  let shaper = DeterministicMetricsShaper::new()
  for a = 0; a < 40; a = a + 1 {
    for p = 0; p < 40; p = p + 1 {
      let scene = Scene::new()
      let wa : Float = (10.1 : Float) + Float::from_int(a) * 0.37
      let wb : Float = (23.3 : Float) + Float::from_int(a) * 0.73
      let pad : Float = (3.1 : Float) + Float::from_int(p) * 0.31
      let gap : Float = (1.7 : Float) + Float::from_int(p) * 0.13
      let root = scene.create_box(1UL, {
        ..LayoutStyle::default().with_w(Pct(100.0)),
        align_items: Start,
      })
      assert_true(scene.set_root_node(root))
      let row = wrap_box(scene, root, 2UL, {
        ..LayoutStyle::default(),
        direction: Row,
        flex_wrap: true,
        gap,
        pad_l: pad,
        pad_r: pad,
      })
      let k0 = wrap_box(scene, row, 4UL, cull_fixed(wa, 10.0))
      ignore(wrap_box(scene, row, 5UL, cull_fixed(wb, 10.0)))
      let k2 = wrap_box(scene, row, 6UL, cull_fixed(wa, 10.0))
      scene.layout(900.0, 400.0, shaper)
      if scene.abs_rect(k0).unwrap().y != scene.abs_rect(k2).unwrap().y {
        bad += 1
      }
    }
  }
  assert_eq(bad, 0)
}

///|
test "one line in a taller wrapping row is aligned and stretched over the row's height" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, LayoutStyle::default())
  assert_true(scene.set_root_node(root))
  let center : LayoutStyle = {
    ..LayoutStyle::default(),
    direction: Row,
    flex_wrap: true,
    align_items: Center,
  }
  let fixed = wrap_box(scene, root, 2UL, center.with_h(Pt(44.0)))
  let in_fixed = wrap_box(scene, fixed, 3UL, cull_fixed(20.0, 20.0))
  let least = wrap_box(scene, root, 4UL, center.with_min_h(Pt(44.0)))
  let in_least = wrap_box(scene, least, 5UL, cull_fixed(20.0, 20.0))
  let stretch : LayoutStyle = { ..center, align_items: Stretch, }
  let tall = wrap_box(scene, root, 6UL, stretch.with_h(Pt(44.0)))
  let in_tall = wrap_box(
    scene,
    tall,
    7UL,
    LayoutStyle::default().with_w(Pt(20.0)),
  )
  scene.layout(200.0, 400.0, DeterministicMetricsShaper::new())
  assert_eq(scene.layout_rect(in_fixed).unwrap().y, 12.0)
  assert_eq(scene.layout_rect(in_least).unwrap().y, 12.0)
  assert_eq(scene.layout_rect(in_tall).unwrap().h, 44.0)
}

///|
test "a wrapping row is as tall as its placed lines when min_w or an item exceeds the space" {
  // (row min_w, item widths, expected row width, expected item tops)
  let cases : Array[(Float, Array[Float], Float, Array[Float])] = [
    (100.0, [30.0, 30.0, 30.0], 100.0, [0.0, 0.0, 0.0]),
    (0.0, [60.0, 20.0, 20.0, 20.0], 50.0, [0.0, 10.0, 10.0, 20.0]),
  ]
  for align in ([Start, Center, Stretch] : Array[AlignItems]) {
    for item in cases {
      let (min_w, widths, row_w, tops) = item
      let scene = Scene::new()
      let root = scene.create_box(1UL, {
        ..LayoutStyle::default().with_w(Pt(50.0)),
        align_items: align,
      })
      assert_true(scene.set_root_node(root))
      let row = wrap_box(scene, root, 2UL, {
        ..LayoutStyle::default().with_min_w(Pt(min_w)),
        direction: Row,
        flex_wrap: true,
      })
      let items = widths.mapi((i, w) => {
        wrap_box(scene, row, 10UL + i.to_uint64(), {
          ..cull_fixed(w, 10.0),
          flex_shrink: 0.0,
        })
      })
      let after = wrap_box(scene, root, 3UL, cull_fixed(10.0, 10.0))
      scene.layout(50.0, 400.0, DeterministicMetricsShaper::new())
      let bottom = tops[tops.length() - 1] + 10.0
      assert_eq(scene.layout_rect(row).unwrap().w, row_w)
      assert_eq(scene.layout_rect(row).unwrap().h, bottom)
      assert_eq(items.map(id => scene.layout_rect(id).unwrap().y), tops)
      assert_eq(scene.layout_rect(after).unwrap().y, bottom)
    }
  }
}
