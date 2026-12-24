///|
test "a queued fill keeps the stops it was given" {
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let given : Array[(Float, @nb.Color)] = [(0, blue), (0.5, red), (1, blue)]
  let packet = (edit : (Array[(Float, @nb.Color)]) -> Unit) => {
    let stops = given.copy()
    let enc = SidecarEncoder::new(1U, 0U)
    enc.push_fill_quad(0U, Linear(0.5, 0.02, 0), stops)
    enc.push_fill_quad(1U, Stripes(0, 3, 8), [(0, blue), (1, red)])
    edit(stops)
    enc.finish()
  }
  let kept = packet(_ => ())
  assert_eq(kept.length(), 32 + 2 * 48 + 5 * 8)
  // Shrinking comes first: growing wrote past the end when the length was cached.
  assert_eq(packet(stops => stops.pop() |> ignore), kept)
  assert_eq(packet(stops => stops[1] = (0.25, blue)), kept)
  assert_eq(packet(stops => stops.push((2, red))), kept)
}

///|
test "both staging paths drop the fill motion of a freed node" {
  let paint = {
    ..PaintStyle::default(),
    fill: BoxFill::stripes(3, 5, @nb.Color::rgb(128, 20, 5)),
  }
  let motion : FillMotion = { from: 0, to: 1, period_ns: 100UL, }
  let motions = (scene : Scene) => {
    match scene.cold {
      Some({ ext: Some(ext), .. }) => ext.fill_motions.length()
      _ => 0
    }
  }
  let scene = Scene::new()
  let arena = FrameArena::new()
  for _ in 0..<3 {
    arena.set_root(
      arena.push_box(-1, 1UL, LayoutStyle::default(), Some(paint), -1, -1),
    )
    scene.reconcile_with_springs(arena)
    assert_true(scene.set_fill_motion(scene.root_id(), Some(motion)))
    scene.reconcile_with_springs(arena)
    assert_eq(motions(scene), 1)
    arena.clear()
    scene.reconcile_with_springs(arena)
    assert_eq(motions(scene), 0)
    assert_false(scene.has_fill_loops())
  }
  let direct = Scene::new()
  let node = direct.create_box(1UL, LayoutStyle::default(), paint~)
  direct.set_root_node(node) |> ignore
  assert_true(direct.set_fill_motion(node, Some(motion)))
  direct.prune_direct_ext()
  assert_eq(motions(direct), 1)
  assert_true(direct.remove_subtree(node))
  direct.prune_direct_ext()
  assert_eq(motions(direct), 0)
}
