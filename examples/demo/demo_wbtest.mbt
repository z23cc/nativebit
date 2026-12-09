///|
test "M1.1 ARC gate: libnb_host_macos.a is compiled with -fobjc-arc (nb_host_arc == 1)" {
  assert_true(@macos_host.host_arc_enabled())
}

///|
test "M1.1 host integration: AppContext lifecycle, Metal device, and element/engine lowering" {
  let app = @macos_host.AppContext::new()
  assert_true(app.is_alive())
  assert_true(app.metal_available())

  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let actions = @element.lower(demo_view(true), arena)
  scene.reconcile(arena)
  assert_eq(arena.node_count(), 3)
  assert_eq(actions.length(), 1)
  let btn_id = scene.children_ids(scene.root_id())[0]
  guard scene.action_ref(btn_id) is Some((scope, slot)) else {
    abort("expected action ref on demo button")
  }
  assert_true(actions.dispatch_click(scope, slot) is Some(Toggle))

  app.destroy()
  assert_false(app.is_alive())
  assert_false(app.metal_available())
}
