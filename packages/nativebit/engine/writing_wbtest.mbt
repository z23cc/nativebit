///|
test "language tag uses an explicit script, never a region by itself" {
  for tag in ["AR_EG", "he", "fa-IR", "ur", "az-Arab-IR", "en-Hebr"] {
    assert_eq(WritingDirection::for_language(tag), Rtl)
  }
  for tag in ["en-EG", "he-Latn", "ar-Latn", "az", "zh-Hant", ""] {
    assert_eq(WritingDirection::for_language(tag), Ltr)
  }
  let style = LayoutStyle::default().with_inline(
    Rtl,
    pad_start=4,
    pad_end=1,
    margin_start=2,
    margin_end=3,
  )
  assert_eq(
    (style.pad_l, style.pad_r, style.margin_l, style.margin_r),
    (1.0, 4.0, 3.0, 2.0),
  )
}

///|
test "RTL mirrors each line and grid row once while preserving physical edges" {
  for grid in [false, true] {
    let s = Scene::new()
    let base = cull_fixed(110, 80)
    let root = s.create_box(1UL, {
      ..(if grid { base.with_grid([Fixed(20), Fixed(40)]) } else { base }),
      direction: Row,
      flex_wrap: true,
      gap: 5,
      pad_l: 3,
      pad_r: 2,
    })
    assert_true(s.set_root_node(root))
    let a = wrap_box(s, root, 2UL, cull_fixed(20, 20))
    let b = wrap_box(s, root, 3UL, cull_fixed(40, 20))
    let nested = wrap_box(s, b, 5UL, cull_fixed(10, 10))
    let c = wrap_box(s, root, 4UL, cull_fixed(50, 20))
    let f = WritingFlow::new(s)
    f.set(None, Some(Rtl))
    f.set(Some(b), Some(Ltr))
    let port = f.port(DeterministicMetricsShaper::new())
    let get = id => s.layout_rect(id).unwrap().x
    for _ in 0..<2 {
      s.layout(110, 80, port)
      assert_eq((get(a), get(b), get(nested)), (88.0, 43.0, 0.0))
      if !grid {
        assert_eq(get(c), 58.0)
      }
      assert_true(s.layout_rect(c).unwrap().y > 0)
    }
    f.set(Some(b), None)
    s.layout(110, 80, port)
    assert_eq(get(nested), 30.0)
    f.set(None, Some(Ltr))
    s.layout(110, 80, port)
    assert_eq((get(a), get(b), get(nested)), (3.0, 28.0, 0.0))
  }
}

///|
test "a moved subtree and a reused slot inherit from their new parent" {
  let s = Scene::new()
  let root = s.create_box(1UL, cull_fixed(200, 120))
  assert_true(s.set_root_node(root))
  let a = wrap_box(s, root, 2UL, cull_fixed(140, 50))
  let b = wrap_box(s, root, 3UL, cull_fixed(140, 50))
  let row = wrap_box(s, a, 4UL, cull_fixed(90, 35))
  let item = wrap_box(s, row, 5UL, cull_fixed(20, 12))
  let f = WritingFlow::new(s)
  f.set(Some(a), Some(Rtl))
  let port = f.port(DeterministicMetricsShaper::new())
  s.layout(200, 120, port)
  assert_eq(s.layout_rect(item).unwrap().x, 70.0)
  assert_true(s.detach_only_child(a, row))
  assert_true(s.append_child(b, row))
  s.layout(200, 120, port)
  assert_eq(s.layout_rect(item).unwrap().x, 0.0)
  assert_true(s.remove_subtree(a))
  let next = wrap_box(s, root, 6UL, cull_fixed(140, 50))
  assert_eq(next.idx, a.idx)
  let child = wrap_box(s, next, 7UL, cull_fixed(20, 12))
  s.layout(200, 120, port)
  assert_eq(s.layout_rect(child).unwrap().x, 0.0)
}

///|
test "physical margins and scroll distance survive an extent change" {
  for row in [true, false] {
    let s = Scene::new()
    let root = s.create_box(1UL, {
      ..cull_fixed(110, 80),
      direction: if row {
        Row
      } else {
        Column
      },
      align_items: Start,
      pad_l: 4,
      pad_r: 7,
      gap: 5,
      overflow: Clip,
    })
    assert_true(s.set_root_node(root))
    let a = wrap_box(s, root, 2UL, {
      ..cull_fixed(20, 20),
      margin_l: 3,
      margin_r: 5,
    })
    let style = {
      ..cull_fixed(130, 20),
      flex_shrink: 0,
      margin_l: 8,
      margin_r: 1,
    }
    let b = wrap_box(s, root, 3UL, style)
    let f = WritingFlow::new(s)
    f.set(None, Some(Rtl))
    let port = f.port(DeterministicMetricsShaper::new())
    s.layout(110, 80, port)
    let box = s.layout_rect(root).unwrap()
    assert_eq(
      box.content_w - s.layout_rect(a).unwrap().x - s.layout_rect(a).unwrap().w,
      12.0,
    )
    assert_eq(s.layout_rect(b).unwrap().x, 12.0)
    let limit = s.scroll_limits(root).0
    assert_eq(s.scroll_offset_d(root), Some((limit, 0.0)))
    s.set_scroll_offset_d(root, limit - 10, 0)
    for width in [180.0F, 130.0F] {
      assert_true(s.set_layout(b, style.with_w(Pt(width))))
      s.layout(110, 80, port)
      assert_eq(
        s.scroll_offset_d(root),
        Some((s.scroll_limits(root).0 - 10, 0.0)),
      )
    }
    f.set(None, None)
    s.layout(110, 80, port)
    assert_eq(s.scroll_offset_d(root), Some((10.0, 0.0)))
  }
}

///|
test "line alignment is reversible on cached plain and formatted text" {
  let s = Scene::new()
  let root = s.create_box(1UL, cull_fixed(200, 160))
  assert_true(s.set_root_node(root))
  let flow = WritingFlow::new(s)
  let port = flow.port(DeterministicMetricsShaper::new())
  for i, align in [TextAlign::Start, Center, End] {
    let basic = TextStyle::default()
    let id = s.create_text(
      2UL + i.to_uint64(),
      cull_fixed(150, 40),
      "word",
      if i == 0 {
        basic
      } else {
        basic.with_format(align~)
      },
    )
    assert_true(s.append_child(root, id))
    for dir in [WritingDirection::Ltr, Rtl, Ltr] {
      flow.set(None, Some(dir))
      s.layout(200, 160, port)
      let line = s.shaped[id.idx].unwrap().lines[0]
      let free = 150.0F - line.width_pt
      let expected = match (dir, align) {
        (_, Center) => free * 0.5
        (Ltr, Start) | (Rtl, End) => 0.0F
        _ => free
      }
      assert_eq(line.x_pt, expected)
    }
  }
}

///|
test "visible overflow goes past inline end and viewport offsets stay physical" {
  let s = Scene::new()
  let root = s.create_box(1UL, { ..cull_fixed(100, 70), direction: Row, })
  assert_true(s.set_root_node(root))
  let first = wrap_box(s, root, 2UL, cull_fixed(80, 20))
  let last = wrap_box(s, root, 3UL, cull_fixed(60, 20))
  let flow = WritingFlow::new(s)
  flow.set(None, Some(Rtl))
  let port = flow.port(DeterministicMetricsShaper::new())
  s.layout(100, 70, port)
  assert_eq(s.layout_rect(first).unwrap().x, 20.0)
  assert_eq(s.layout_rect(last).unwrap().x, -40.0)
  assert_eq(port.flow_placement(root.idx, RightStart), LeftStart)
  assert_eq(
    port.flow_placement(root.idx, ViewportOffset(2, 8)),
    ViewportOffset(2, 8),
  )
}
