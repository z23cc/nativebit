///|
test "a host binding round-trips through the C trampoline" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="smoke@1"),
  )
  let src =
    #|globalThis.__nbRowTemplatesJson = '{"version":1,"contract_version":"smoke@1","templates":[]}';
    #|let h;
    #|globalThis.__nbApp = {
    #|  load(host, meta) { h = host; return JSON.parse(meta).abi_version === 1 ? 0 : -5; },
    #|  mount(scope, root) { return h.nb_rt_create_box(scope, root, 5, 0, 0) > 0 ? 0 : -3; },
    #|  dispatch() { return 0; }, flush() { return 0; }, drain() { return 0; },
    #|  dispose() { return 0; }, close() { h = undefined; return 0; },
    #|};
  let bundle = @quickjs.QuickJsBundle::new(host, src)
  assert_eq(host.load(bundle, bundle.row_templates_json()), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_true(driver.scene().find_by_key(5UL).is_present())
  assert_eq(bundle.host_calls(), 1L)
  assert_eq(host.close(), @runtime_abi.OK)
  assert_true(bundle.is_closed())
}
