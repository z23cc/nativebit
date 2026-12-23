///|
test "ADR-3: downscaled text keeps unscaled glyph ink" {
  let scene = Scene::new()
  let arena = FrameArena::new()
  let root = arena.push_box(-1, 1UL, LayoutStyle::default(), None, -1, -1)
  let label = arena.push_text(
    root,
    2UL,
    {
      ..LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(20.0)),
      overflow: Visible,
    },
    None,
    "abcdefghij",
    TextStyle::default(),
    -1,
    -1,
  )
  arena.set_transform(
    label,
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
  arena.set_root(root)
  scene.reconcile_with_springs(arena)
  scene.layout(100.0, 50.0, DeterministicMetricsShaper::new())
  ignore(scene.evaluate_springs_and_xforms(0UL))
  let id = scene.children_ids(scene.root_id())[0]
  scene.set_layout_rect(id, { ..LayoutRect::zero(), x: -30.0, w: 4.0, h: 20.0, })
  let clear = @nb.Color::transparent()
  let culled = decode_packet(scene.encode_presented(100.0, 50.0, 1.0, clear))
  let (ext, _, _) = scene.encode_ext(100.0, 50.0, 1.0, clear, 0U)
  let culled_ext = decode_packet(ext)
  scene.cull_reach_pt = 1.0e9
  let reference = decode_packet(scene.encode_presented(100.0, 50.0, 1.0, clear))
  assert_true(scene.needs_presented_encode())
  assert_eq(scene.layout_rect(id).unwrap().x, -30.0)
  assert_true(reference.cmds is [DrawShape(_, _, _, -30.0, _, _, _, _)])
  assert_eq([culled.cmds, culled_ext.cmds], [reference.cmds, reference.cmds])
}
