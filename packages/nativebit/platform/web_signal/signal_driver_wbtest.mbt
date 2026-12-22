///|
test "a loaded font owes a step until its epoch moves" {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="web"),
  )
  let web = SignalWebDriver::new(host)
  assert_false(web.needs_frame())
  web.font_ready()
  assert_true(web.needs_frame())
  assert_eq(web.stat(1), 1)
  // `step` applies the bump; it needs the page's submit import, so the bump
  // is applied here the same way.
  assert_true(web.shaper.apply_pending_font_bump(web.marked()))
  assert_eq(web.stat(1), 2)
  assert_false(web.needs_frame())
}

///|
priv struct NoBundle {}

///|
impl @runtime_abi.BundlePort for NoBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn mount(_, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for NoBundle with fn close(_) {
  0
}

///|
test "a compositionend that trails a pointerdown into another field is dropped" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="web"),
  )
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(NoBundle::{ }, templates), 0)
  assert_eq(host.mount(), 0)
  let owner = driver.root().unwrap()
  let scope = owner.scope()
  let layout = @engine.LayoutStyle::default().with_h(Pt(24.0))
  let a = @signal.TextBuffer::new(scope)
  let b = @signal.TextBuffer::new(scope)
  let first = driver.mount_text_field(scope, owner, 41UL, a, layout~).unwrap()
  let second = driver.mount_text_field(scope, owner, 42UL, b, layout~).unwrap()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let web = SignalWebDriver::new(host)
  let click = (node : @signal.NodeHandle) => {
    let r = driver.scene().abs_rect(node.id()).unwrap()
    web.push_pointer(r.x + 2.0, r.y + 2.0, 0, 0)
    web.push_pointer(r.x + 2.0, r.y + 2.0, 2, 0)
  }
  click(first)
  // What `step` publishes to the page.
  web.last_ime = driver.ime_model()
  web.push_ime_marked("ni", -1, 0, -1, 0, 0)
  assert_eq(a.marked(), "ni")
  click(second)
  web.push_ime_commit("你")
  web.push_ime_unmark()
  // Focus handoff committed the mark once. The late commit must not replace it.
  assert_eq(a.text(), "ni")
  assert_eq(a.commits(), 1)
  assert_eq(b.text(), "")
  assert_eq(web.stat(9), 2)
  web.last_ime = driver.ime_model()
  web.push_ime_commit("好")
  assert_eq(b.text(), "好")
}

///|
test "browser clipboard completion is generation guarded and preserves the verdict" {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="web"),
  )
  let templates =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,"slots":[]}]}
  assert_eq(host.load(NoBundle::{ }, templates), 0)
  assert_eq(host.mount(), 0)
  let web = SignalWebDriver::new(host)
  let seen : Array[(Int32, @signal.ClipboardResult)] = []
  for id in [1, 2, 3] {
    web.copies[id] = status => seen.push((id, status))
  }
  let generation = host.generation()
  web.finish_copy(1, 0, generation + 1)
  web.finish_copy(3, 2, generation)
  web.finish_copy(2, 1, generation)
  web.finish_copy(2, 0, generation)
  web.finish_copy(1, 0, generation)
  assert_eq(seen, [(3, Unavailable), (2, Denied), (1, Done)])
  web.copies[4] = status => seen.push((4, status))
  assert_eq(host.close(), 0)
  web.finish_copy(4, 0, generation)
  assert_eq(seen.length(), 3)
}
