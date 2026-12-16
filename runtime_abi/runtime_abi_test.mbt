///|
let contract_v : String = "taskdesk@0.1.0"

///|
let task_templates : String =
  #|{"version":1,"contract_version":"taskdesk@0.1.0","templates":[
  #| {"id":"task_row","row_height_pt":44.0,"style_id":0,"selected_style_id":0,
  #|  "on_click_action":"select_task","slots":[
  #|   {"slot_id":"primary","kind":"text","field":"title","fallback":"","style_id":0},
  #|   {"slot_id":"priority","kind":"badge","field":"priority","prefix":"P","fallback":""},
  #|   {"slot_id":"reviewBadge","kind":"bool_badge","field":"needs_review","true_label":"REVIEW","false_label":""}
  #|  ]}]}

///|
/// A scripted bundle: `on_mount` plays the part of the compiled component.
struct MockBundle {
  mut host : @runtime_abi.RuntimeHost?
  mut on_mount : (@runtime_abi.RuntimeHost, Int32, Int32) -> Int32
  mut on_dispatch : (@runtime_abi.RuntimeHost, String, String) -> Int32
  calls : Array[String]
  dispatched : Array[(String, String, Int32)]
}

///|
fn MockBundle::new() -> MockBundle {
  {
    host: None,
    on_mount: (_, _, _) => 0,
    on_dispatch: (_, _, _) => 0,
    calls: [],
    dispatched: [],
  }
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn load(self, meta) {
  self.calls.push("load")
  @runtime_abi.validate_contract_meta(meta, contract_version=contract_v)
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn mount(self, scope, node) {
  self.calls.push("mount")
  (self.on_mount)(self.host.unwrap(), scope, node)
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn dispatch(
  self,
  name,
  payload,
  gen,
) {
  self.calls.push("dispatch")
  self.dispatched.push((name, payload, gen))
  (self.on_dispatch)(self.host.unwrap(), name, payload)
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn flush(self) {
  self.calls.push("flush")
  0
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn drain(self, _) {
  self.calls.push("drain")
  0
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn dispose(self, _) {
  self.calls.push("dispose")
  0
}

///|
impl @runtime_abi.BundlePort for MockBundle with fn close(self) {
  self.calls.push("close")
  0
}

///|
fn fixture() -> (@runtime_abi.RuntimeHost, MockBundle) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=600.0,
  )
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version=contract_v),
  )
  let bundle = MockBundle::new()
  bundle.host = Some(host)
  (host, bundle)
}

///|
test "load, mount, 100k-row scroll calls no script, and a row click dispatches its key" {
  let (host, bundle) = fixture()
  let mut list_h = 0
  let mut button_h = 0
  bundle.on_mount = (h, scope, root) => {
    button_h = h.nb_rt_create_text(scope, root, 7, 0, "Save", 0)
    h.nb_rt_register_action(scope, button_h, "submit_edit") |> ignore
    list_h = h.nb_rt_mount_vlist(scope, root, 9, 0, "task_row", 440.0)
    h.nb_rt_vlist_set_synthetic_count(list_h, 100_000)
  }
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  assert_true(button_h > 0 && list_h > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let calls_before = host.bundle_calls()
  // Wheel down far enough to cross many buckets.
  let list_id = scene.find_by_key(9UL)
  let r = scene.abs_rect(list_id).unwrap()
  let (cx, cy) = (r.x + r.w / 2.0, r.y + 10.0)
  for _ in 0..<200 {
    driver.push_scroll(cx, cy, 0.0, 300.0) |> ignore
    driver.frame(shaper) |> ignore
  }
  assert_true(driver.scroll_converges() > 0)
  assert_eq(host.bundle_calls(), calls_before)
  assert_eq(driver.take_actions().length(), 0)
  // Click the row under the pointer: the key comes off the accepted snapshot.
  let (_, sy) = scene.scroll_offset_d(list_id).unwrap()
  let row = ((sy + 10.0) / 44.0).floor().to_int()
  driver.push_pointer(cx, cy, Down)
  driver.push_pointer(cx, cy, Up)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched, [
    ("select_task", "syn-\{row}", host.generation()),
  ])
}

///|
test "re-entry from dispatch into flush is refused" {
  let (host, bundle) = fixture()
  let mut seen = 0
  let mut btn = 0
  bundle.on_mount = (h, scope, root) => {
    btn = h.nb_rt_create_text(scope, root, 7, 0, "Go", 0)
    h.nb_rt_register_action(scope, btn, "go") |> ignore
    0
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  bundle.on_dispatch = (h, _, _) => {
    seen = match h.flush(shaper) {
      Refused(code) => code
      _ => 1
    }
    0
  }
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), _))
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.find_by_key(7UL)).unwrap()
  host.driver().push_pointer(r.x + 1.0, r.y + 1.0, Down)
  host.driver().push_pointer(r.x + 1.0, r.y + 1.0, Up)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(seen, @runtime_abi.ERR_REENTRANCY)
}

///|
test "1,000 mount/dispose cycles return every handle, scope and node" {
  let (host, bundle) = fixture()
  bundle.on_mount = (h, scope, root) => {
    let child = h.nb_rt_scope_child(scope)
    let b = h.nb_rt_create_box(child, root, 3, 0, 0)
    let t = h.nb_rt_create_text(child, b, 4, 0, "hi", 0)
    h.nb_rt_register_action(child, t, "tap") |> ignore
    let l = h.nb_rt_mount_vlist(scope, root, 5, 0, "task_row", 200.0)
    h.nb_rt_vlist_set_synthetic_count(l, 1000)
  }
  assert_eq(host.load(bundle, task_templates), 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let graph = host.driver().graph()
  let scopes0 = graph.live_scopes()
  let subs0 = graph.live_subscriptions()
  let nodes0 = host.driver().scene().live_node_count()
  for _ in 0..<1000 {
    assert_eq(host.mount(), 0)
    assert_true(host.flush(shaper) is Frame(Staged(_), _))
    let root = host.root_scope()
    assert_eq(host.dispose(root), 0)
    // A late call with the dead root handle is stale.
    assert_eq(host.nb_rt_scope_child(root), @runtime_abi.ERR_STALE_HANDLE)
  }
  assert_eq(host.live_handles(), 0)
  assert_eq(graph.live_scopes(), scopes0)
  assert_eq(graph.live_subscriptions(), subs0)
  assert_eq(host.driver().scene().live_node_count(), nodes0)
  assert_eq(host.driver().live_action_count(), 0)
  assert_eq(host.close(), 0)
}

///|
fn tpl(doc : String, wo : Array[String]) -> @runtime_abi.TemplateError? {
  let _ = @runtime_abi.load_templates(
    doc,
    contract_version=contract_v,
    write_only_fields=wo,
  ) catch {
    e => return Some(e)
  }
  None
}

///|
test "RowTemplateIR rejects malformed documents" {
  let bad = [
    "{}", "[]", "not json", "{\"version\":2,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[]}",
    "{\"version\":1,\"contract_version\":\"other@1\",\"templates\":[]}", "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[],\"x\":1}",
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a b\",\"row_height_pt\":1,\"slots\":[]}]}",
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a\",\"row_height_pt\":0,\"slots\":[]}]}",
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a\",\"row_height_pt\":1,\"slots\":[{\"slot_id\":\"s\",\"kind\":\"html\",\"field\":\"t\"}]}]}",
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a\",\"row_height_pt\":1,\"slots\":[{\"slot_id\":\"s\",\"kind\":\"text\",\"field\":\"a.b\"}]}]}",
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a\",\"row_height_pt\":1,\"slots\":[]},{\"id\":\"a\",\"row_height_pt\":1,\"slots\":[]}]}",
  ]
  for doc in bad {
    assert_true(tpl(doc, []) is Some(_))
  }
  let wo = tpl(
    "{\"version\":1,\"contract_version\":\"taskdesk@0.1.0\",\"templates\":[{\"id\":\"a\",\"row_height_pt\":1,\"slots\":[{\"slot_id\":\"s\",\"kind\":\"text\",\"field\":\"audit_note\"}]}]}",
    ["audit_note"],
  )
  assert_true(
    wo is Some(@runtime_abi.TemplateError::WriteOnlyField("audit_note")),
  )
  let ok = @runtime_abi.load_templates(
    task_templates,
    contract_version=contract_v,
  )
  assert_eq(ok.templates.length(), 1)
}
