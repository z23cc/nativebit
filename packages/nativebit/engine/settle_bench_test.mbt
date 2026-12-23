///|
test "focused settlement 10000 nodes" (b : @bench.T) {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default().with_h(Pt(1.0)).with_w(Pt(100.0))
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default(),
    None,
    -1,
    -1,
  )
  arena.set_root(root)
  for i in 0..<9999 {
    arena.push_box(root, i.to_uint64() + 2UL, layout, None, -1, -1) |> ignore
  }
  scene.reconcile(arena)
  let id = scene.children_ids(scene.root_id())[0]
  scene.set_control_flags(id, @engine.ctrl_focusable) |> ignore
  scene.layout(100.0, 10000.0, @engine.DeterministicMetricsShaper::new())
  scene.publish_accepted_keymap()
  guard scene.focus_id(id, 100.0, 10000.0) else { abort("no focus") }
  b.bench(fn() { b.keep(scene.settle_focus_scopes(100.0, 10000.0)) })
}
