///|
/// Check the actual scissor and glyph anchor submitted by all three encoders.
fn check_text_clip(
  offset : Float,
  parent_h : Float,
  height : Dim,
) -> Unit raise {
  let scene = Scene::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, parent_h),
    overflow: Clip,
  })
  let text = scene.create_text(
    2UL,
    {
      ..LayoutStyle::default().with_h(height),
      margin_t: offset,
      flex_shrink: 0.0,
      overflow: Clip,
    },
    "gyjp",
    { ..TextStyle::default(), font_size_pt: 16.7, wrap: false, },
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  let shape = scene.shaped_paragraph(text).unwrap()
  let line = shape.lines[0]
  let ink_bottom = line.baseline_y_pt.to_double() +
    line.ink_bottom_pt.to_double()
  let rect = scene.layout_rect(text).unwrap()
  assert_eq(rect.y, offset)
  if height is Auto {
    assert_eq(rect.h, shape.height_pt)
  } else {
    assert_true(rect.h < shape.height_pt)
  }
  let scales : Array[Float] = [1.0, 1.25, 1.5, 2.0]
  let clear = @nb.Color::transparent()
  for scale in scales {
    let plain = decode_packet(scene.encode(64.0, 64.0, scale, clear))
    let presented = decode_packet(
      scene.encode_presented(64.0, 64.0, scale, clear),
    )
    let (base, _, _) = scene.encode_ext(64.0, 64.0, scale, clear, 0U)
    assert_eq(presented.cmds, plain.cmds)
    assert_eq(decode_packet(base).cmds, plain.cmds)
    guard plain.cmds
      is [
        PushClip(_, _, _, parent_px, _),
        PushClip(_, top, _, h, _),
        DrawShape(_, _, _, _, anchor, _, _, _),
        PopClip,
        PopClip,
      ] else {
      fail("expected one clipped text line inside the parent clip")
    }
    let s = scale.to_double()
    let bottom = top + h
    let ink_end = anchor.to_int() + (ink_bottom * s).ceil().to_int()
    assert_eq(anchor.to_int(), (offset.to_double() * s).round().to_int())
    assert_eq(parent_px, (parent_h.to_double() * s).round().to_int())
    if height is Pt(_) {
      let edge = (rect.y.to_double() + rect.h.to_double()) * s
      assert_eq(bottom, edge.round().to_int())
      assert_true(bottom < ink_end)
    } else if parent_px < ink_end {
      assert_eq(bottom, parent_px)
    } else {
      assert_eq(bottom, ink_end)
    }
  }
}

///|
test "a fitting 16.7pt Text preserves the last ink row at fractional offsets" {
  for i = 1; i < 16; i = i + 1 {
    check_text_clip(Float::from_int(i) / 16.0, 64.0, Auto)
  }
}

///|
test "Text still clips at a parent limit or a deliberately short text box" {
  check_text_clip(0.625, 15.0, Auto)
  check_text_clip(0.625, 64.0, Pt(15.0))
}
