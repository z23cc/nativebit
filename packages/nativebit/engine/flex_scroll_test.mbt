///|
test "flex rounding keeps fitting rows and columns out of the scroll range" {
  let base = @engine.LayoutStyle::default()
  let shaper = @engine.DeterministicMetricsShaper::new()
  for row in [true, false] {
    for grow in [true, false] {
      let arena = @engine.FrameArena::new()
      let scene = @engine.Scene::new()
      let root = arena.push_box(
        -1,
        1UL,
        {
          ..base.with_w(Pt(900)).with_h(Pt(900)),
          direction: if row {
            Row
          } else {
            Column
          },
          overflow: Clip,
          gap: 10,
        },
        None,
        -1,
        -1,
      )
      for i, size in (if grow { [22.0F, 230.0F] } else { [399.0F, 821.0F] }) {
        let style = if row {
          base.with_w(Pt(size))
        } else {
          base.with_h(Pt(size))
        }
        ignore(
          arena.push_box(
            root,
            i.to_uint64() + 2UL,
            { ..style, flex_grow: Float::from_int(i + 1), flex_shrink: 1, },
            None,
            -1,
            -1,
          ),
        )
      }
      arena.set_root(root)
      scene.reconcile(arena)
      scene.layout(900, 900, shaper)
      let last = scene.layout_rect(scene.find_by_key(3UL)).unwrap()
      let edge = if row { last.x + last.w } else { last.y + last.h }
      assert_eq(edge, 900.0F)
      assert_eq(scene.scroll_limits(scene.root_id()), (0.0, 0.0))
      assert_false(scene.apply_scroll_request(scene.root_id(), 1, 1))
    }
  }
}

///|
test "flex respects constrained sizes and preserves real subpixel overflow" {
  let base = @engine.LayoutStyle::default()
  let shaper = @engine.DeterministicMetricsShaper::new()
  for width in [900.00006F, 920.0F] {
    let arena = @engine.FrameArena::new()
    let scene = @engine.Scene::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..base.with_w(Pt(900)).with_h(Pt(80)), direction: Row, overflow: Clip, },
      None,
      -1,
      -1,
    )
    ignore(
      arena.push_box(
        root,
        2UL,
        { ..base.with_w(Pt(400)).with_min_w(Pt(400)), flex_shrink: 1, },
        None,
        -1,
        -1,
      ),
    )
    ignore(
      arena.push_box(
        root,
        3UL,
        {
          ..base.with_w(Pt(width - 400)).with_min_w(Pt(width - 400)),
          flex_shrink: 1,
        },
        None,
        -1,
        -1,
      ),
    )
    arena.set_root(root)
    scene.reconcile(arena)
    scene.layout(900, 80, shaper)
    let limits = scene.scroll_limits(scene.root_id())
    assert_eq(limits, ((width - 900).to_double(), 0.0))
    assert_true(scene.apply_scroll_request(scene.root_id(), 1, 0))
  }
}

///|
test "fractional flex lines fit with a fixed tail and retain cross-axis overflow" {
  let base = @engine.LayoutStyle::default()
  let shaper = @engine.DeterministicMetricsShaper::new()
  for fixed in [false, true] {
    for pad in [0.0F, 3.1F] {
      let scene = @engine.Scene::new()
      let root = scene.create_box(1UL, {
        ..base.with_w(Pct(100)).with_h(Pt(100)),
        direction: Row,
        overflow: Clip,
        gap: 6.4,
        pad_l: pad,
        pad_r: pad,
      })
      assert_true(scene.set_root_node(root))
      for j in 0..<3 {
        let size = Float::from_int(24 + j * 15) / 7
        let leaf = scene.create_box((j + 2).to_uint64(), {
          ..base.with_w(Pt(size)).with_h(Pt(106)),
          flex_grow: if fixed && j == 2 {
            0.0F
          } else {
            Float::from_int(j + 1)
          },
        })
        assert_true(scene.append_child(root, leaf))
      }
      for i in 0..<1024 {
        let w = 500.0F + Float::from_int(i) / 3
        scene.layout(w, 100, shaper)
        assert_eq(scene.scroll_limits(root), (0.0, 6.0))
      }
      if fixed {
        let last = scene.layout_rect(scene.find_by_key(4UL)).unwrap()
        assert_eq(last.w, 54.0F / 7)
      }
    }
  }
}

///|
test "negative main margin cannot hide an earlier sibling's overflow" {
  let base = @engine.LayoutStyle::default()
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, {
    ..base.with_w(Pt(100)).with_h(Pt(50)),
    direction: Row,
    overflow: Clip,
  })
  assert_true(scene.set_root_node(root))
  let first = scene.create_box(2UL, base.with_w(Pt(110)))
  let tail = scene.create_box(3UL, {
    ..base.with_w(Pt(10)),
    margin_l: -30,
    flex_grow: 1,
  })
  assert_true(scene.append_child(root, first))
  assert_true(scene.append_child(root, tail))
  scene.layout(100, 50, @engine.DeterministicMetricsShaper::new())
  assert_eq(scene.scroll_limits(root), (10.0, 0.0))
}
