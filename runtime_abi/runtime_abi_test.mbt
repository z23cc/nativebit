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
  mut on_flush : (@runtime_abi.RuntimeHost) -> Int32
  mut on_dispatch : (@runtime_abi.RuntimeHost, String, String) -> Int32
  calls : Array[String]
  dispatched : Array[(String, String, Int32)]
}

///|
fn MockBundle::new() -> MockBundle {
  {
    host: None,
    on_mount: (_, _, _) => 0,
    on_flush: _ => 0,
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
  (self.on_flush)(self.host.unwrap())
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
fn fixture(
  forms~ : &@runtime_abi.FormPort = @runtime_abi.NoForms::new(),
) -> (@runtime_abi.RuntimeHost, MockBundle) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=600.0,
  )
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version=contract_v, write_only_fields=[
      "audit_note",
    ]),
    forms~,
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
  let list_id = scene.find_by_key(9UL)
  let r = scene.abs_rect(list_id).unwrap()
  let (cx, cy) = (r.x + r.w / 2.0, r.y + 10.0)
  let mut previous_y = -1.0
  for batch in 0..<5 {
    let before_wheel = host.bundle_calls()
    for _ in 0..<(if batch == 0 { 0 } else { 50 }) {
      driver.push_scroll(cx, cy, 0.0, 300.0) |> ignore
      host.flush(shaper) |> ignore
    }
    let explicit_flushes = if batch == 0 { 0 } else { 50 }
    assert_eq(host.bundle_calls() - before_wheel, explicit_flushes)
    assert_eq(driver.take_actions(), [])
    let (_, sy) = scene.scroll_offset_d(list_id).unwrap()
    assert_true(sy > previous_y)
    previous_y = sy
    let row = ((sy + 10.0) / 44.0).floor().to_int()
    click_at(driver, cx, cy)
    assert_eq(host.dispatch_pending(), 1)
    assert_eq(
      bundle.dispatched[batch],
      ("select_task", "syn-\{row}", host.generation()),
    )
  }
  assert_true(driver.scroll_converges() > 5)
  assert_eq(host.bundle_calls() - calls_before, 205)
}

///|
test "host viewport resize keeps the virtual list mounted and exposes more rows" {
  let (host, bundle) = fixture()
  let mut list = 0
  bundle.on_mount = (host, scope, root) => {
    list = host.nb_rt_mount_vlist(scope, root, 9, 0, "task_row", 88.0)
    host.nb_rt_vlist_set_synthetic_count(list, 100)
  }
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = host.driver().scene()
  let node = scene.find_by_key(9UL)
  let bounds = scene.abs_rect(node).unwrap()
  assert_eq(bounds.h, 88.0)
  assert_eq(host.set_vlist_viewport_height(list, 352.0), @runtime_abi.OK)
  assert_eq(
    host.set_vlist_viewport_height(list, 0.0),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.find_by_key(9UL), node)
  assert_eq(scene.abs_rect(node).unwrap().h, 352.0)
  click_at(host.driver(), bounds.x + 10.0, bounds.y + 230.0)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched[0], ("select_task", "syn-5", host.generation()))
  assert_eq(host.dispose(host.root_scope()), @runtime_abi.OK)
  assert_eq(
    host.set_vlist_viewport_height(list, 100.0),
    @runtime_abi.ERR_STALE_HANDLE,
  )
}

///|
test "style replacement preserves a mounted field's draft and marked input" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  let light = @runtime_abi.StyleSpec::default()
  let dark : @runtime_abi.StyleSpec = {
    ..light,
    text: { ..light.text, font_size_pt: 18.0, },
  }
  assert_true(host.register_style(4, light))
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let scope = host.root_scope()
  let root = host.root_node()
  assert_true(host.nb_rt_create_text(scope, root, 3, 0, "Title", 4) > 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  let field = host.nb_rt_bind_field(
    scope,
    root,
    form,
    "/title",
    @runtime_abi.WIDGET_TEXT,
  )
  assert_eq(host.nb_rt_set_style(field, 4), @runtime_abi.OK)
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  let title = scene.find_by_key(3UL)
  let input = scene.children_ids(scene.root_id())[1]
  let bounds = scene.abs_rect(input).unwrap()
  click_at(driver, bounds.x + bounds.w - 1.0, bounds.y + 1.0)
  assert_eq(scene.focused_id(), input)
  assert_true(driver.push_key(@signal.KeyInput::text("draft")) is L1)
  assert_eq(host.dispatch_pending(), 0)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session~))
  let ime = driver.ime_model().unwrap()
  assert_true(ime.text.contains("draft") && ime.text.contains("ni"))
  assert_false(host.register_styles([(4, dark), (-1, light)]))
  assert_true(host.register_styles([(4, dark)]))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.children_ids(scene.root_id())[1], input)
  assert_eq(scene.focused_id(), input)
  assert_eq(driver.ime_session(), session)
  assert_eq(driver.ime_model().unwrap().text, ime.text)
  assert_eq(scene.text_of(title).unwrap().1, dark.text)
  assert_eq(scene.text_of(input).unwrap().1, dark.text)
  assert_eq(bundle.calls.iter().filter(name => name == "mount").count(), 1)
}

///|
test "one style update reaches all matching columns in one pass" {
  let (host, bundle) = fixture()
  defer host.close() |> ignore
  let templates =
    #|{"version":1,"contract_version":"taskdesk@0.1.0","templates":[
    #| {"id":"task_row","row_height_pt":44.0,"style_id":0,"selected_style_id":0,
    #|  "slots":[
    #|   {"slot_id":"first","kind":"text","field":"a","fallback":"","style_id":1},
    #|   {"slot_id":"middle","kind":"text","field":"b","fallback":"","style_id":0},
    #|   {"slot_id":"last","kind":"text","field":"c","fallback":"","style_id":1}
    #|  ]}]}
  let style = @runtime_abi.StyleSpec::default()
  assert_true(host.register_style(1, style))
  assert_eq(host.load(bundle, templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let list = host.nb_rt_mount_vlist(
    host.root_scope(),
    host.root_node(),
    9,
    0,
    "task_row",
    220.0,
  )
  assert_eq(host.nb_rt_vlist_set_synthetic_count(list, 2), @runtime_abi.OK)
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let before = driver.graph().total_effect_runs()
  let changed = { ..style.text, font_size_pt: 18.0, }
  assert_true(host.register_style(1, { ..style, text: changed, }))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  let rows = scene.children_ids(scene.find_by_key(9UL))
  assert_eq(rows.length(), 2)
  for row in rows {
    let slots = scene.children_ids(scene.children_ids(row)[0])
    assert_eq(slots.map(id => scene.text_of(id).unwrap().1), [
      changed,
      style.text,
      changed,
    ])
  }
  assert_eq(driver.graph().total_effect_runs() - before, 1)
}

///|
test "style replacement updates visible virtual rows and rows materialized during scroll" {
  let (host, bundle) = fixture()
  defer host.close() |> ignore
  bundle.on_mount = (host, scope, root) => {
    let list = host.nb_rt_mount_vlist(scope, root, 9, 0, "task_row", 220.0)
    host.nb_rt_vlist_set_synthetic_count(list, 1000)
  }
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  let list = scene.find_by_key(9UL)
  let row_slot = () => {
    let row = scene.children_ids(list)[0]
    let content = scene.children_ids(row)[0]
    scene.children_ids(content)[0]
  }
  let original_slot = row_slot()
  let style = @runtime_abi.StyleSpec::default()
  let updated : @runtime_abi.StyleSpec = {
    ..style,
    text: { ..style.text, font_size_pt: 18.0, },
  }
  assert_true(host.register_style(0, updated))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(row_slot(), original_slot)
  let (original_text, text_style) = scene.text_of(original_slot).unwrap()
  assert_eq(text_style, updated.text)
  let previous = scene.children_ids(list)
  let effects = driver.graph().total_effect_runs()
  let bounds = scene.abs_rect(list).unwrap()
  driver.push_scroll(bounds.x + 10.0, bounds.y + 10.0, 0.0, 900.0) |> ignore
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let (scrolled_text, scrolled_style) = scene.text_of(row_slot()).unwrap()
  assert_true(scrolled_text != original_text)
  assert_eq(scrolled_style, updated.text)
  // Only the click payload needs its own effect for each entering row.
  let entered = scene.children_ids(list).filter(id => !previous.contains(id))
  assert_eq(driver.graph().total_effect_runs() - effects, entered.length())
  assert_true(host.register_style(0, style))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(row_slot()).unwrap().1, style.text)
}

///|
test "list subscriptions update retained slots after shrink and regrowth" {
  let (host, bundle) = fixture()
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let list = host.nb_rt_mount_vlist(
    host.root_scope(),
    host.root_node(),
    9,
    0,
    "task_row",
    220.0,
  )
  assert_true(list > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = host.driver().scene()
  fn replace(json : String) -> Array[@engine.StableId] raise {
    assert_eq(host.nb_rt_vlist_set_rows_json(list, json), @runtime_abi.OK)
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    scene.children_ids(scene.find_by_key(9UL))
  }
  fn labels(row : @engine.StableId) -> Array[String] {
    let inner = scene.children_ids(row)[0]
    scene.children_ids(inner).map(id => scene.text_of(id).unwrap().0)
  }
  let both =
    #|[{"id":"a","title":"First","priority":3},{"id":"b","title":"Second","needs_review":true}]
  let single =
    #|[{"id":"b","title":"Moved","priority":1,"needs_review":true}]
  let original = replace(both)
  let before = scene.live_node_count()
  let removed_inner = scene.children_ids(original[1])[0]
  let removed_slots = scene.children_ids(removed_inner)
  assert_eq(labels(original[0]), ["First", "P3", ""])
  let shrunk = replace(single)
  assert_eq(shrunk, [original[0]])
  assert_false(scene.is_valid(original[1]))
  assert_false(scene.is_valid(removed_inner))
  for slot in removed_slots {
    assert_false(scene.is_valid(slot))
  }
  assert_eq(before - scene.live_node_count(), 2 + removed_slots.length())
  assert_eq(labels(shrunk[0]), ["Moved", "P1", "REVIEW"])
  let grown = replace(both)
  assert_eq(scene.live_node_count(), before)
  assert_eq(labels(grown[0]), ["First", "P3", ""])
  assert_eq(labels(grown[1]), ["Second", "", "REVIEW"])
  let swapped =
    #|[{"id":"b","title":"Second"},{"id":"a","title":"Changed","priority":2}]
  let retained = replace(swapped)
  assert_eq(retained, grown)
  assert_eq(labels(retained[1]), ["Changed", "P2", ""])
}

///|
test "mounted virtual rows follow selection, row keys and selected style changes" {
  let (host, bundle) = fixture()
  defer host.close() |> ignore
  let templates =
    #|{"version":1,"contract_version":"taskdesk@0.1.0","templates":[
    #| {"id":"task_row","row_height_pt":44,"style_id":1,"selected_style_id":2,
    #|  "slots":[{"slot_id":"primary","kind":"text","field":"title","fallback":""}]}]}
  fn style(bg : @nb.Color) -> @runtime_abi.StyleSpec {
    {
      ..@runtime_abi.StyleSpec::default(),
      paint: Some({ ..@engine.PaintStyle::default(), bg, }),
    }
  }
  let normal = @nb.Color::rgb(240, 240, 240)
  let selected = @nb.Color::rgb(30, 90, 180)
  let updated = @nb.Color::rgb(20, 120, 60)
  assert_true(host.register_styles([(1, style(normal)), (2, style(selected))]))
  assert_eq(host.load(bundle, templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let vl = host.nb_rt_mount_vlist(
    host.root_scope(),
    host.root_node(),
    9,
    0,
    "task_row",
    220.0,
  )
  assert_true(vl > 0)
  let initial =
    #|[{"id":"a","title":"One"},{"id":"b","title":"Two"}]
  let reordered =
    #|[{"id":"b","title":"Two"},{"id":"a","title":"One"}]
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = host.driver().scene()
  fn check_colors(first : @nb.Color, second : @nb.Color) -> Unit raise {
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    let rows = scene.children_ids(scene.find_by_key(9UL))
    assert_eq(scene.resolved_paint(rows[0]).unwrap().bg, first)
    assert_eq(scene.resolved_paint(rows[1]).unwrap().bg, second)
  }
  assert_eq(host.nb_rt_vlist_set_rows_json(vl, initial), @runtime_abi.OK)
  check_colors(normal, normal)
  assert_eq(host.nb_rt_vlist_set_selected(vl, "a"), @runtime_abi.OK)
  check_colors(selected, normal)
  assert_eq(host.nb_rt_vlist_set_selected(vl, "b"), @runtime_abi.OK)
  check_colors(normal, selected)
  assert_eq(host.nb_rt_vlist_set_rows_json(vl, reordered), @runtime_abi.OK)
  check_colors(selected, normal)
  assert_true(host.register_style(2, style(updated)))
  check_colors(updated, normal)
  assert_eq(host.nb_rt_vlist_set_selected(vl, ""), @runtime_abi.OK)
  check_colors(normal, normal)
}

///|
test "user activation dispatch selects the named action and keeps queued order" {
  let (host, bundle) = fixture()
  defer host.close() |> ignore
  let mut copy = 0
  bundle.on_mount = (host, scope, root) => {
    for (key, action) in [(7, "first"), (8, "copy")] {
      let button = host.nb_rt_create_text(scope, root, key, 0, action, 0)
      host.nb_rt_register_action(scope, button, action) |> ignore
      if action == "copy" {
        copy = button
      }
    }
    @runtime_abi.OK
  }
  assert_eq(host.load(bundle, task_templates), @runtime_abi.OK)
  assert_eq(host.mount(), @runtime_abi.OK)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let click = (key : UInt64) => {
    let bounds = scene.abs_rect(scene.find_by_key(key)).unwrap()
    click_at(driver, bounds.x + 1.0, bounds.y + 1.0)
  }
  click(7UL)
  assert_eq(host.dispatch_activation("copy"), 0)
  assert_eq(bundle.dispatched, [])
  click(8UL)
  assert_eq(host.dispatch_activation("copy"), 2)
  assert_eq(bundle.dispatched.map(action => action.0), ["first", "copy"])
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.set_action_enabled(copy, false), @runtime_abi.OK)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  click(8UL)
  assert_eq(host.dispatch_activation("copy"), 0)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(bundle.dispatched.length(), 2)
}

///|
fn click_at(driver : @signal.SceneDriver, x : Float, y : Float) -> Unit {
  driver.push_pointer(x, y, Down)
  driver.push_pointer(x, y, Up)
}

///|
test "all lifecycle primitives refuse re-entry from mount, flush and dispatch" {
  let (host, bundle) = fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen : Array[(String, Array[Int32])] = []
  let probe = (phase, h : @runtime_abi.RuntimeHost) => {
    let flush_rc = match h.flush(shaper) {
      Refused(code) => code
      _ => 1
    }
    seen.push(
      (
        phase,
        [
          flush_rc,
          h.dispatch_pending(),
          h.drain(1),
          h.dispose(h.root_scope()),
          h.close(),
          h.load(bundle, task_templates),
          h.mount(),
        ],
      ),
    )
    0
  }
  bundle.on_mount = (h, scope, root) => {
    let btn = h.nb_rt_create_text(scope, root, 7, 0, "Go", 0)
    h.nb_rt_register_action(scope, btn, "go") |> ignore
    probe("mount", h)
  }
  bundle.on_flush = h => probe("flush", h)
  bundle.on_dispatch = (h, _, _) => probe("dispatch", h)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.find_by_key(7UL)).unwrap()
  click_at(host.driver(), r.x + 1.0, r.y + 1.0)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(seen.map(entry => entry.0), ["mount", "flush", "dispatch"])
  for (phase, codes) in seen {
    assert_eq(codes, [-6, -6, -6, -6, -6, -6, -6], msg=phase)
  }
  assert_eq(bundle.calls, ["load", "mount", "flush", "dispatch"])
}

///|
test "1,000 mount/frame/dispose cycles with nested scopes, forms and lists release resources" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  let mut form = 0
  let mut mounted : Array[Int32] = []
  bundle.on_mount = (h, scope, root) => {
    let child = h.nb_rt_scope_child(scope)
    let nested = h.nb_rt_scope_child(child)
    let box = h.nb_rt_create_box(child, root, 3, 0, 0)
    let text = h.nb_rt_create_text(nested, box, 4, 0, "hi", 0)
    let act = h.nb_rt_register_action(nested, text, "tap")
    let list = h.nb_rt_mount_vlist(scope, root, 5, 0, "task_row", 200.0)
    form = h.nb_rt_open_form("update", "rev", "{}")
    let plain = h.nb_rt_bind_field(nested, box, form, "/title", 1)
    let check = h.nb_rt_bind_field(nested, box, form, "/done", 4)
    let secret = h.nb_rt_bind_secret_field(nested, box, form, "/audit_note")
    mounted = [child, nested, box, text, act, list, form, plain, check, secret]
    h.nb_rt_vlist_set_synthetic_count(list, 1000)
  }
  assert_eq(host.load(bundle, task_templates), 0)
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let graph = driver.graph()
  let scopes0 = graph.live_scopes()
  let subs0 = graph.live_subscriptions()
  let nodes0 = driver.scene().live_node_count()
  let actions0 = driver.live_action_count()
  for i in 0..<1000 {
    assert_eq(host.mount(), 0)
    assert_true(mounted.iter().all(h => h > 0))
    assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
    assert_true(graph.live_scopes() > scopes0)
    assert_true(graph.live_subscriptions() > subs0)
    assert_true(driver.scene().live_node_count() > nodes0)
    assert_true(driver.live_action_count() > actions0)
    let root = host.root_scope()
    assert_eq(host.dispose(root), 0)
    assert_eq(host.nb_rt_scope_child(root), -1)
    if i < 999 {
      assert_eq(host.nb_rt_close_form(form), 0)
      assert_eq(host.live_handles(), 0)
    }
    assert_eq(graph.live_scopes(), scopes0)
    assert_eq(graph.live_subscriptions(), subs0)
    assert_eq(driver.scene().live_node_count(), nodes0)
    assert_eq(driver.live_action_count(), actions0)
  }
  assert_eq(host.close(), 0)
  assert_eq(forms.opens, 1000)
  assert_eq(forms.closes, 1000)
  assert_eq(host.live_handles(), 0)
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

///|
test "real row IDs follow the accepted snapshot through a replacement and NeedFull" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let vl = host.nb_rt_mount_vlist(
    host.root_scope(),
    host.root_node(),
    9,
    0,
    "task_row",
    220.0,
  )
  assert_true(vl > 0)
  let initial =
    #|[{"id":"original","title":"One"},{"id":104,"title":"Two"}]
  let replacement =
    #|[{"id":"replacement","title":"One"},{"id":209,"title":"Two"}]
  assert_eq(host.nb_rt_vlist_set_rows_json(vl, initial), 0)
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  let r = scene.abs_rect(scene.find_by_key(9UL)).unwrap()
  let x = r.x + r.w / 2.0
  let y = r.y + 10.0
  click_at(driver, x, y + 44.0)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(host.nb_rt_vlist_set_rows_json(vl, replacement), 0)
  click_at(driver, x, y)
  assert_eq(host.dispatch_pending(), 1)
  assert_true(
    host.flush(shaper, submit=_ => NeedFull) is Frame(Staged(_), Some(NeedFull)),
  )
  click_at(driver, x, y)
  assert_eq(host.dispatch_pending(), 1)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  click_at(driver, x, y)
  click_at(driver, x, y + 44.0)
  assert_eq(host.dispatch_pending(), 2)
  let gen = host.generation()
  assert_eq(bundle.dispatched, [
    ("select_task", "104", gen),
    ("select_task", "original", gen),
    ("select_task", "original", gen),
    ("select_task", "replacement", gen),
    ("select_task", "209", gen),
  ])
}

///|
test "RuntimeHost retries the identical packet and replays ordered actions only on acceptance" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let child = host.nb_rt_scope_child(scope)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(child > 0 && form > 0)
  let intent = status_intent(host, form)
  assert_true(intent > 0)
  let a = host.nb_rt_create_text(scope, root, 17, 0, "A", 0)
  assert_true(host.nb_rt_register_action(scope, a, "first") > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let b = host.nb_rt_create_text(scope, root, 18, 0, "B", 0)
  assert_true(host.nb_rt_register_action(scope, b, "second") > 0)
  let vl = host.nb_rt_mount_vlist(scope, root, 19, 0, "task_row", 220.0)
  assert_true(vl > 0)
  let driver = host.driver()
  let mut packet : FixedArray[Byte]? = None
  let mut callback_write_rc = 0
  assert_true(
    host.flush(shaper, submit=bytes => {
      packet = Some(bytes.copy())
      callback_write_rc = host.nb_rt_set_text(a, "re-entered")
      Retry
    })
    is Frame(Staged(_), Some(Retry)),
  )
  assert_eq(callback_write_rc, -6)
  assert_true(driver.phase() is InFlight)
  assert_eq(driver.accepted_action_count(), 1)
  let pending_writes = [
    host.nb_rt_create_box(scope, root, 20, 0, 0),
    host.nb_rt_create_text(scope, root, 20, 0, "no", 0),
    host.nb_rt_set_text(a, "no"),
    host.nb_rt_set_style(a, 0),
    host.nb_rt_set_visible(a, 0),
    host.nb_rt_register_action(scope, a, "no"),
    host.nb_rt_mount_vlist(scope, root, 20, 0, "task_row", 220.0),
    host.nb_rt_vlist_set_rows_json(vl, "[]"),
    host.nb_rt_vlist_set_synthetic_count(vl, 1),
    host.nb_rt_vlist_set_selected(vl, "syn-0"),
    host.nb_rt_bind_field(scope, root, form, "/title", 1),
    host.nb_rt_bind_secret_field(scope, root, form, "/audit_note"),
    host.nb_rt_scope_child(scope),
    host.nb_rt_scope_dispose(child),
    host.nb_rt_open_form("update", "rev", "{}"),
    host.nb_rt_submit_form(form),
    host.nb_rt_resolve_conflict(form, 1),
    host.nb_rt_resolve_frozen(intent, 1),
    host.nb_rt_close_form(form),
  ]
  assert_eq(pending_writes, Array::make(pending_writes.length(), -2))
  assert_eq(status_intent(host, form), intent)
  assert_eq(forms.opens, 1)
  assert_eq(forms.closes, 0)
  let scene = driver.scene()
  let ra = scene.abs_rect(scene.find_by_key(17UL)).unwrap()
  let rb = scene.abs_rect(scene.find_by_key(18UL)).unwrap()
  for r in [rb, ra, rb] {
    click_at(driver, r.x + 1.0, r.y + 1.0)
  }
  assert_eq(driver.pending_input(), 6)
  assert_eq(host.dispatch_pending(), 0)
  let calls = host.bundle_calls()
  let mut resent : FixedArray[Byte]? = None
  assert_true(
    host.flush(shaper, submit=bytes => {
      resent = Some(bytes.copy())
      Accepted
    })
    is Frame(HeldForRetry, Some(Accepted)),
  )
  assert_eq(resent.unwrap(), packet.unwrap())
  assert_eq(host.bundle_calls(), calls)
  assert_true(driver.phase() is Idle)
  assert_eq(driver.pending_input(), 0)
  assert_eq(host.dispatch_pending(), 3)
  let gen = host.generation()
  assert_eq(bundle.dispatched, [
    ("second", "", gen),
    ("first", "", gen),
    ("second", "", gen),
  ])
  assert_eq(host.nb_rt_set_text(a, "open"), 0)
  assert_eq(host.nb_rt_scope_dispose(child), 0)
  assert_eq(host.nb_rt_submit_form(form), 0)
  assert_eq(host.nb_rt_close_form(form), 0)
}
