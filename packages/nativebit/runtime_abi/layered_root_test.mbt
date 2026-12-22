///|
/// A host whose root is the layered root, with the owner it was mounted in.
fn layered_fixture() -> (
  @runtime_abi.RuntimeHost,
  MockBundle,
  Ref[@signal.Scope?],
) {
  let owner : Ref[@signal.Scope?] = Ref(None)
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=600.0,
  )
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version=contract_v, mount_root=(
      d,
      sc,
      key,
      layout,
    ) => {
      owner.val = Some(sc)
      d.mount_layered_root_in(sc, key, layout~)
    }),
  )
  let bundle = MockBundle::new()
  bundle.host = Some(host)
  (host, bundle, owner)
}

///|
test "a layered root mounts and disposes 100 times with a layer open and leaves nothing behind" {
  let (host, bundle, owner) = layered_fixture()
  let built = Ref(0)
  let gone = Ref(0)
  bundle.on_mount = (h, _, _) => {
    let sc = owner.val.unwrap()
    let ok = h
      .driver()
      .show_layer(sc.child(), () => true, @signal.LayerSpec::new(20UL), (
        lsc,
        content,
      ) => {
        built.val += 1
        lsc.on_cleanup(() => gone.val += 1)
        let _ = @signal.NodeHandle::box(lsc, h.driver().scene(), 21UL)
        ignore(content)
      })
    if ok {
      0
    } else {
      -1
    }
  }
  assert_eq(host.load(bundle, task_templates), 0)
  let driver = host.driver()
  let graph = driver.graph()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scopes0 = graph.live_scopes()
  let subs0 = graph.live_subscriptions()
  let nodes0 = driver.scene().live_node_count()
  for i in 0..<100 {
    assert_eq(host.mount(), 0)
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    assert_eq(built.val, i + 1)
    assert_true(driver.root() is Some(_))
    // The stack root, main and the open layer's nodes are all in the scene.
    assert_true(driver.scene().live_node_count() >= nodes0 + 4)
    assert_eq(host.dispose(host.root_scope()), 0)
    assert_eq(gone.val, i + 1)
    assert_true(driver.root() is None)
    assert_eq(graph.live_scopes(), scopes0)
    assert_eq(graph.live_subscriptions(), subs0)
    assert_eq(driver.scene().live_node_count(), nodes0)
  }
  assert_eq(host.close(), 0)
  assert_eq(host.live_handles(), 0)
}

///|
test "a failed mount takes its layered root down and the next mount stacks layers again" {
  let (host, bundle, owner) = layered_fixture()
  let fail_next = Ref(true)
  bundle.on_mount = (h, _, _) => {
    let ok = h
      .driver()
      .show_layer(
        owner.val.unwrap().child(),
        () => true,
        @signal.LayerSpec::new(20UL),
        (_, _) => (),
      )
    if fail_next.val || !ok {
      -1
    } else {
      0
    }
  }
  assert_eq(host.load(bundle, task_templates), 0)
  let driver = host.driver()
  let scopes0 = driver.graph().live_scopes()
  let nodes0 = driver.scene().live_node_count()
  assert_true(host.mount() != 0)
  assert_true(driver.root() is None)
  assert_eq(driver.graph().live_scopes(), scopes0)
  assert_eq(driver.scene().live_node_count(), nodes0)
  fail_next.val = false
  assert_eq(host.mount(), 0)
  assert_true(driver.root() is Some(_))
  assert_eq(host.close(), 0)
}

///|
test "the default host mounts a plain root: no layer can be declared on it" {
  let (host, bundle) = fixture()
  let declared = Ref(true)
  bundle.on_mount = (h, _, _) => {
    let sc = h.driver().root().unwrap().scope()
    declared.val = h
      .driver()
      .show_layer(sc.child(), () => true, @signal.LayerSpec::new(20UL), (_, _) => {
        ()
      })
    0
  }
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  assert_false(declared.val)
  assert_eq(host.close(), 0)
}
