///|
test "ADR-3: downscaled text keeps unscaled caret geometry" {
  let scene = Scene::new()
  let arena = FrameArena::new()
  let root = arena.push_box(-1, 1UL, LayoutStyle::default(), None, -1, -1)
  let text = arena.push_text(
    root,
    2UL,
    LayoutStyle::default().with_w(Pt(8.0)).with_h(Pt(18.0)),
    None,
    "X",
    TextStyle::default(),
    -1,
    -1,
  )
  arena.set_transform(
    text,
    {
      ..TransformStyle::default(),
      scale_x: 0.25,
      scale_y: 0.25,
      pivot_x: 0.0,
      pivot_y: 0.0,
      zooms_text: false,
    },
    [],
  )
  arena.set_text_target(root, text)
  arena.set_root(root)
  scene.reconcile_with_springs(arena)
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(64.0, 64.0, shaper)
  ignore(scene.evaluate_springs_and_xforms(0UL))
  let id = scene.text_slot_of(scene.root_id())
  scene.set_layout_rect(id, { ..scene.layout_rect(id).unwrap(), x: -32.0, })
  let edit = TextEditState::new(text="X").apply_pointer_caret(1, Downstream)
  let style = { ..TextOverlayStyle::default(), caret_w_pt: 36.0, }
  ignore(
    scene.apply_text_edit_overlay(
      scene.root_id(),
      edit,
      style,
      true,
      false,
      64.0,
      64.0,
      shaper,
    ),
  )
  let clear = @nb.Color::transparent()
  let plain = decode_packet(scene.encode(64.0, 64.0, 1.0, clear))
  assert_eq(plain.cmds, [DrawQuadRange(0U, 1U)])
  assert_eq(plain.quads[0].fill, style.caret_color)
  let (ext, _, _) = scene.encode_ext(64.0, 64.0, 1.0, clear, 0U)
  let presented = scene.encode_presented(64.0, 64.0, 1.0, clear)
  assert_eq([decode_packet(ext).quads, decode_packet(presented).quads], [
    plain.quads,
    plain.quads,
  ])
}
