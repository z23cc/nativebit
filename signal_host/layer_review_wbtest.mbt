///|
/// D1a review rev-1 R10: a RuntimeHost mount replaces a layered root.
test "R10: RuntimeHost.mount over a layered root detaches it; dialog refuses" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(bundle, templates), 0)
  let main = driver.mount_layered_root(500UL).unwrap()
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
  assert_false(ok)
  host.flush(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_false(driver.scene().find_by_key(501UL).is_present())
  assert_false(driver.scene().has_layer_stack())
}
