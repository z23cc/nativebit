///|
priv struct LoadProbe {
  metadata : Array[String]
  on_load : () -> Int32
  mut mounted : Bool
}

///|
fn LoadProbe::new(on_load~ : () -> Int32 = () => OK) -> LoadProbe {
  { metadata: [], on_load, mounted: false, }
}

///|
impl BundlePort for LoadProbe with fn load(self, meta) {
  self.metadata.push(meta)
  (self.on_load)()
}

///|
impl BundlePort for LoadProbe with fn mount(self, _, _) {
  self.mounted = true
  OK
}

///|
impl BundlePort for LoadProbe with fn dispatch(_, _, _, _) {
  OK
}

///|
impl BundlePort for LoadProbe with fn flush(_) {
  OK
}

///|
impl BundlePort for LoadProbe with fn drain(_, _) {
  OK
}

///|
impl BundlePort for LoadProbe with fn dispose(_, _) {
  OK
}

///|
impl BundlePort for LoadProbe with fn close(_) {
  OK
}

///|
fn static_load_host(
  config~ : HostConfig = HostConfig::new(contract_version="counter@1"),
) -> RuntimeHost {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=600.0,
  )
  RuntimeHost::new(driver, config)
}

///|
test "load_static matches an empty JSON manifest through mount" {
  let config = HostConfig::new(
    contract_version="counter@2",
    contract_sha256="abc",
    platform="desktop",
  )
  let host = static_load_host(config~)
  let json_host = static_load_host(config~)
  let bundle = LoadProbe::new()
  let json_bundle = LoadProbe::new()
  let manifest =
    #|{"version":1,"contract_version":"counter@2","templates":[]}
  assert_eq(json_host.load(json_bundle, manifest), OK)
  assert_eq(host.load_static(bundle), OK)
  assert_eq(bundle.metadata, json_bundle.metadata)
  for (h, b) in [(host, bundle), (json_host, json_bundle)] {
    assert_eq(h.state(), Loaded)
    assert_eq(
      h.templates(),
      Some({ contract_version: config.contract_version, templates: [], }),
    )
    assert_true(h.keymaps.is_empty())
    assert_eq(b.metadata, [h.contract_meta_json()])
    assert_eq(h.mount(), OK)
    assert_true(b.mounted)
    assert_eq(h.state(), Mounted)
    assert_eq(h.close(), OK)
  }
}

///|
test "load_static normalizes bundle errors and rolls back for retry" {
  for
    (rc, expected) in [
      (ERR_CONTRACT_MISMATCH, ERR_CONTRACT_MISMATCH),
      (1, ERR_INVALID_ARG),
    ] {
    let host = static_load_host()
    let failing = LoadProbe::new(on_load=() => rc)
    assert_eq(host.load_static(failing), expected)
    assert_eq(host.state(), Created)
    assert_true(host.bundle is None)
    assert_true(host.templates() is None)
    assert_true(host.keymaps.is_empty())
    let retry = LoadProbe::new()
    assert_eq(host.load_static(retry), OK)
    assert_eq(host.state(), Loaded)
    assert_eq(host.mount(), OK)
    assert_true(retry.mounted)
    assert_eq(host.close(), OK)
  }
}

///|
test "load_static rejects loaded and closed hosts before calling the bundle" {
  let host = static_load_host()
  let other = LoadProbe::new()
  assert_eq(host.load_static(LoadProbe::new()), OK)
  assert_eq(host.load_static(other), ERR_INVALID_ARG)
  assert_eq(host.state(), Loaded)
  assert_eq(host.close(), OK)
  assert_eq(host.load_static(other), ERR_STALE_HANDLE)
  assert_eq(host.state(), Closed)
  assert_true(other.metadata.is_empty())
}

///|
test "load_static rejects re-entry during bundle load" {
  let host = static_load_host()
  let nested = LoadProbe::new()
  let mut nested_rc = OK
  let bundle = LoadProbe::new(on_load=() => {
    nested_rc = host.load_static(nested)
    OK
  })
  assert_eq(host.load_static(bundle), OK)
  assert_eq(nested_rc, ERR_REENTRANCY)
  assert_true(nested.metadata.is_empty())
  assert_eq(host.state(), Loaded)
  assert_eq(host.close(), OK)
}

///|
test "the contract metadata is valid JSON for any configured text" {
  for
    text in [
      "", "taskdesk@0.1.0", "a\"b\\c/d", "line\nbreak\ttab\u{1}\u{1f}", "计数器 🎛",
    ] {
    let config = HostConfig::new(
      contract_version=text,
      contract_sha256="abc",
      platform="desktop",
    )
    let meta = static_load_host(config~).contract_meta_json()
    let expected : Json = {
      "abi_version": ABI_VERSION.to_double(),
      "contract_version": text,
      "contract_sha256": "abc",
      "platform": "desktop",
    }
    assert_eq(@json.parse(meta), expected)
  }
  assert_eq(error_json(-1), "{\"error\":-1}")
}
