///|
/// D1a review rev-1 R10: a RuntimeHost mount replaces the previous root.
test "R10: RuntimeHost.mount retires the old root and opens a dialog on the new one" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let main = driver.mount_root(500UL).unwrap()
  assert_true(driver.scene().has_layer_stack())
  assert_eq(host.mount(), 0)
  assert_false(main.is_alive())
  let ok = driver.dialog(
    driver.root().unwrap().scope(),
    () => true,
    501UL,
    "Confirm?",
    (_, _) => (),
    (_, _) => (),
    _ => (),
  )
  assert_true(ok)
  host.flush(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_true(driver.scene().find_by_key(501UL).is_present())
  assert_true(driver.scene().has_layer_stack())
  assert_eq(host.close(), 0)
  assert_false(driver.scene().has_layer_stack())
}

///|
/// D1a review rev-2 N01: a layered root and RuntimeHost taking turns leave nothing behind.
test "N01: RuntimeHost replacing a layered root 100 times keeps subscriptions flat" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let s = driver.root_scope()
  let show = s.signal(true)
  let reads = Ref(0)
  let template =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut first = (-1, -1)
  for i in 1..<=100 {
    assert_true(driver.mount_root(500UL) is Some(_))
    assert_true(
      driver.dialog(
        s,
        () => {
          reads.val += 1
          show.get()
        },
        501UL,
        "Confirm?",
        (_, _) => (),
        (_, _) => (),
        _ => (),
      ),
    )
    driver.frame(shaper) |> ignore
    let host = @runtime_abi.RuntimeHost::new(
      driver,
      @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
    )
    let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
    assert_eq(host.load(bundle, template), 0)
    assert_eq(host.mount(), 0)
    host.flush(shaper) |> ignore
    assert_eq(host.close(), 0)
    assert_true(driver.root() is None)
    let now = (s.graph().live_subscriptions(), s.graph().live_scopes())
    if i == 1 {
      first = now
    }
    assert_eq(now, first)
  }
  reads.val = 0
  driver.invoke_app(() => show.set(false))
  assert_eq(reads.val, 0)
}
