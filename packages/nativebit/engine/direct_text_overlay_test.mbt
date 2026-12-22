///|
fn build_overlay_owner(
  scene : @engine.Scene,
  edit : @engine.TextEditState,
  boxed : Bool,
  editable : Bool,
) -> (@engine.StableId, @engine.StableId, @engine.StableId) raise {
  let root = scene.create_box(1UL, {
    ..@engine.LayoutStyle::default().with_w(Pt(160.0)).with_h(Pt(100.0)),
    pad_l: 12.0,
    pad_t: 8.0,
  })
  assert_true(scene.set_root_node(root))
  let field_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(42.0)).with_h(Pt(30.0)),
    overflow: Clip,
  }
  let style : @engine.TextStyle = {
    ..@engine.TextStyle::default(),
    wrap: false,
  }
  let outer = if boxed {
    scene.create_box(2UL, {
      ..field_layout,
      direction: Row,
      align_items: Center,
    })
  } else {
    root
  }
  if boxed {
    assert_true(scene.append_child(root, outer))
  }
  let layout = if boxed {
    { ..@engine.LayoutStyle::default().with_h(Pt(30.0)), flex_shrink: 0.0, }
  } else {
    field_layout
  }
  let text = scene.create_text(3UL, layout, edit.text, style)
  if editable {
    assert_true(scene.set_control_flags(text, @engine.ctrl_editable_text))
  }
  assert_true(scene.append_child(outer, text))
  if boxed {
    assert_true(scene.set_text_target(outer, text))
  }
  let sibling = scene.create_text(4UL, field_layout, "a second field", style)
  assert_true(scene.set_control_flags(sibling, @engine.ctrl_editable_text))
  assert_true(scene.append_child(root, sibling))
  (root, if boxed { outer } else { text }, sibling)
}

///|
test "direct editable text paints marked underline selection and caret like a boxed editor" {
  let edit = @engine.TextEditState::new(text="abcdefghijk").apply_set_marked_text(
    -1,
    0,
    0,
    2,
    "中文",
    [],
  )
  let style = @engine.TextOverlayStyle::default()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut reference = None
  for boxed in [true, false] {
    let scene = @engine.Scene::new()
    let (root, owner, sibling) = build_overlay_owner(scene, edit, boxed, true)
    scene.layout(160.0, 100.0, shaper)
    assert_eq(scene.scroll_offset_d(root), Some((0.0, 0.0)))
    assert_eq(scene.scroll_offset_d(sibling), Some((0.0, 0.0)))
    let caret = scene
      .apply_text_edit_overlay(
        owner, edit, style, true, true, 160.0, 100.0, shaper,
      )
      .unwrap()
    assert_true(caret.visible)
    let (scroll_x, _) = scene.scroll_offset_d(owner).unwrap()
    assert_true(scroll_x > 0.0)
    assert_eq(scene.scroll_offset_d(root), Some((0.0, 0.0)))
    assert_eq(scene.scroll_offset_d(sibling), Some((0.0, 0.0)))
    let packet = @engine.decode_packet(
      scene.encode(160.0, 100.0, 2.0, @nb.Color::transparent()),
    )
    assert_eq(packet.quads.map(quad => quad.fill), [
      style.selection_bg,
      style.underline_unselected,
      style.caret_color,
    ])
    if reference is Some((expected_caret, quads)) {
      assert_eq(caret, expected_caret)
      assert_eq(packet.quads, quads)
    }
    reference = Some((caret, packet.quads))
  }
}

///|
test "direct text overlay refuses a noneditable leaf" {
  let scene = @engine.Scene::new()
  let edit = @engine.TextEditState::new(text="label")
  let (_, text, _) = build_overlay_owner(scene, edit, false, false)
  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.layout(160.0, 100.0, shaper)
  assert_true(
    scene.apply_text_edit_overlay(
      text,
      edit,
      @engine.TextOverlayStyle::default(),
      true,
      true,
      160.0,
      100.0,
      shaper,
    )
    is None,
  )
  assert_eq(
    @engine.decode_packet(
      scene.encode(160.0, 100.0, 2.0, @nb.Color::transparent()),
    ).quads,
    [],
  )
}
