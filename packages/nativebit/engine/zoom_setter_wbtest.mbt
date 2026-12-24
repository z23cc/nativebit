///|
let zoom_springs : Array[SpringSpec] = [
  SpringSpec::new(ScaleX, SpringConfig::snappy(), initial=Scalar(2.0)),
  SpringSpec::new(ScaleY, SpringConfig::snappy(), initial=Scalar(2.0)),
]

///|
/// The zoom that text in `scene` is encoded with, in the packet's bits.
fn drawn_text_zoom(scene : Scene) -> UInt32 raise {
  scene.sync_spring_targets(0UL)
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let bytes = scene.encode_presented(
    300.0,
    200.0,
    1.0,
    @nb.Color::transparent(),
  )
  guard decode_packet(bytes).cmds is [DrawShape(_, _, _, _, _, _, _, zoom), ..] else {
    fail("no text")
  }
  zoom
}

///|
test "a zoom on its way to 1 zooms text, set by either way" {
  for target in [(1.0 : Float), 1.25] {
    let zoom : TransformStyle = {
      ..TransformStyle::default(),
      scale_x: target,
      scale_y: target,
      pivot_x: 0.0,
      pivot_y: 0.0,
      zooms_text: true,
    }
    let arena = FrameArena::new()
    let root = arena.push_text(
      -1,
      1UL,
      cull_fixed(70.0, 20.0),
      None,
      "zoom",
      TextStyle::default(),
      -1,
      -1,
    )
    arena.set_transform(root, zoom, [])
    arena.set_springs(root, zoom_springs)
    arena.set_root(root)
    let scene = Scene::new()
    scene.reconcile_with_springs(arena)
    scene.layout(300.0, 200.0, DeterministicMetricsShaper::new())
    assert_eq(drawn_text_zoom(scene), zoom_bits(2.0), msg="arena \{target}")
    let scene = Scene::new()
    let root = scene.create_text(
      1UL,
      cull_fixed(70.0, 20.0),
      "zoom",
      TextStyle::default(),
    )
    scene.set_root_node(root) |> ignore
    scene.set_node_transform(root, zoom, []) |> ignore
    scene.set_node_springs(root, zoom_springs) |> ignore
    scene.layout(300.0, 200.0, DeterministicMetricsShaper::new())
    assert_eq(drawn_text_zoom(scene), zoom_bits(2.0), msg="scene \{target}")
  }
}

///|
test "a zoom replaces the state deltas left over from a transform" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(100.0, 100.0))
  scene.set_root_node(root) |> ignore
  scene.layout(300.0, 200.0, DeterministicMetricsShaper::new())
  assert_true(scene.set_node_zoom(root, 2.0, 0.0, 0.0))
  assert_false(scene.set_node_zoom(root, 2.0, 0.0, 0.0))
  let zoom = scene.cold.unwrap().springs.unwrap().base_xforms[pack_stable_id(
      root,
    )]
  scene.set_node_transform(root, zoom, [
    {
      mask: StateMask::none(),
      patch: TransformPatch::new().translate(100.0, 0.0),
    },
  ])
  |> ignore
  assert_true(scene.set_node_zoom(root, 2.0, 0.0, 0.0))
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  scene.encode_presented(300.0, 200.0, 1.0, @nb.Color::transparent()) |> ignore
  scene.on_submit_result_presented(Accepted, 300.0, 200.0)
  assert_eq(scene.presented_rect(root).unwrap().x, 0.0)
}
