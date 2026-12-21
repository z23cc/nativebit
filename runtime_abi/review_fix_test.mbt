///|
/// A backend whose values, draft state and secret flag the test sets.
struct ScriptedForms {
  backend : Map[String, String]
  mut report : @runtime_abi.FormStatus
  mut submits : Int32
  mut secret : @signal.SecretBuffer?
}

///|
fn ScriptedForms::new() -> ScriptedForms {
  {
    backend: { "/title": "seed", "/done": "false" },
    report: @runtime_abi.FormStatus::idle(),
    submits: 0,
    secret: None,
  }
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn pointer_kind(_, _, pointer) {
  match pointer {
    "/audit_note" => WriteOnly
    "/title" | "/done" => Readable
    _ => Unknown
  }
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn open_form(_, _, _, _) {
  1
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn close_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn read_field(
  self,
  _,
  pointer,
) {
  self.backend.get(pointer).unwrap_or("")
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn write_field(
  self,
  _,
  pointer,
  value,
) {
  self.backend[pointer] = value
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn write_secret(
  self,
  _,
  _,
  buffer,
) {
  self.secret = Some(buffer)
  self.report = { ..self.report, secret_has_value: buffer.has_value(), }
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn submit_form(self, _) {
  self.submits = self.submits + 1
  // A successful submit discards the draft and its secret.
  self.report = { ..self.report, secret_has_value: false, dirty: false, }
  0
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for ScriptedForms with fn status(self, _) {
  self.report
}

///|
fn status_obj(
  host : @runtime_abi.RuntimeHost,
  form : Int32,
) -> Map[String, Json] raise {
  guard @json.parse(host.nb_rt_form_status_json(form)) is Object(obj) else {
    fail("status is not an object")
  }
  obj
}

///|
/// Clicks the `index`th child of the root.
fn click_child(host : @runtime_abi.RuntimeHost, index : Int32) -> Unit {
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.children_ids(scene.root_id())[index]).unwrap()
  click_at(host.driver(), r.x + 1.0, r.y + 1.0)
}

///|
/// P0-1: the backend's `secret_has_value` is the truth, and the widget
/// follows it.
test "a backend that dropped the secret clears the widget and reports false" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  let field = host.nb_rt_bind_secret_field(
    host.root_scope(),
    host.root_node(),
    form,
    "/audit_note",
  )
  assert_true(field > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  click_child(host, 0)
  assert_eq(driver.push_key(@signal.KeyInput::text("pw")), L1)
  assert_true(host.dispatch_pending() >= 0)
  assert_true(forms.secret.unwrap().has_value())
  assert_true(status_obj(host, form).get("secret_has_value") is Some(True))
  assert_eq(host.nb_rt_submit_form(form), 0)
  assert_eq(forms.submits, 1)
  assert_false(forms.secret.unwrap().has_value())
  assert_true(status_obj(host, form).get("secret_has_value") is Some(False))
  // The status channel alone does it too, for a backend that dropped the
  // secret on its own.
  assert_eq(driver.push_key(@signal.KeyInput::text("again")), L1)
  host.dispatch_pending() |> ignore
  assert_true(forms.secret.unwrap().has_value())
  forms.report = { ..forms.report, secret_has_value: false, }
  assert_true(status_obj(host, form).get("secret_has_value") is Some(False))
  assert_false(forms.secret.unwrap().has_value())
}

///|
test "status JSON follows every combination of backend flags on one form" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  for flags in 0..<16 {
    let dirty = (flags & 1) != 0
    let in_flight = (flags & 2) != 0
    let has_conflict = (flags & 4) != 0
    let secret_has_value = (flags & 8) != 0
    forms.report = {
      ..forms.report,
      dirty,
      in_flight,
      has_conflict,
      secret_has_value,
    }
    let expected : Json = {
      "dirty": dirty,
      "in_flight": in_flight,
      "has_conflict": has_conflict,
      "has_frozen": false,
      "frozen_intent_h": 0,
      "frozen_key_masked": "",
      "field_errors": [],
      "secret_has_value": secret_has_value,
      "reconcile_revision": null,
      "reconcile_error": null,
    }
    let status = host.nb_rt_form_status_json(form)
    assert_eq(@json.parse(status), expected)
    assert_eq(host.nb_rt_form_status_json(form), status)
  }
}

///|
test "status JSON follows backend details appearing and clearing independently" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  let idle = forms.report
  let plain = host.nb_rt_form_status_json(form)
  forms.report = { ..idle, reconcile_revision: Some("rev-2"), }
  assert_true(
    status_obj(host, form).get("reconcile_revision") is Some(String("rev-2")),
  )
  forms.report = { ..forms.report, reconcile_error: Some("stale_revision"), }
  let st = status_obj(host, form)
  assert_true(st.get("reconcile_revision") is Some(String("rev-2")))
  assert_true(st.get("reconcile_error") is Some(String("stale_revision")))
  forms.report = { ..forms.report, reconcile_revision: None, }
  let failed = status_obj(host, form)
  assert_true(failed.get("reconcile_revision") is Some(Null))
  assert_true(failed.get("reconcile_error") is Some(String("stale_revision")))
  forms.report = { ..idle, frozen_key: test_frozen_key, }
  let keyed = status_obj(host, form)
  assert_true(keyed.get("reconcile_error") is Some(Null))
  assert_true(keyed.get("frozen_key_masked") is Some(String("****7259")))
  forms.report = { ..idle, frozen_intent: 42, }
  let frozen = status_obj(host, form)
  assert_true(frozen.get("frozen_key_masked") is Some(String("")))
  assert_true(frozen.get("has_frozen") is Some(True))
  assert_true(frozen.get("frozen_intent_h") is Some(Number(h, ..)) && h > 0)
  forms.report = idle
  assert_eq(host.nb_rt_form_status_json(form), plain)
  let errors = idle.field_errors
  errors.push(("/title", "required"))
  let required : Json = [{ "pointer": "/title", "code": "required" }]
  assert_eq(status_obj(host, form).get("field_errors"), Some(required))
  errors[0] = ("/done", "invalid")
  let invalid : Json = [{ "pointer": "/done", "code": "invalid" }]
  assert_eq(status_obj(host, form).get("field_errors"), Some(invalid))
  errors.clear()
  assert_eq(host.nb_rt_form_status_json(form), plain)
}

///|
test "identical status reads still reload a changed backend field" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(
    host.nb_rt_bind_field(
      host.root_scope(),
      host.root_node(),
      form,
      "/title",
      @runtime_abi.WIDGET_TEXT,
    ) >
    0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = host.driver().scene()
  let title = scene.children_ids(scene.root_id())[0]
  assert_eq(scene.text_of(title).unwrap().0, "seed")
  let plain = host.nb_rt_form_status_json(form)
  forms.backend["/title"] = "refreshed"
  assert_eq(host.nb_rt_form_status_json(form), plain)
  // Prevent flush's own sync from reloading the field and hiding a missed read.
  forms.report = { ..forms.report, dirty: true, }
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(title).unwrap().0, "refreshed")
}

///|
/// P0-1: a clean draft follows the backend; an unforwarded edit is kept.
test "a clean draft reloads text and check fields from the backend" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(
    host.nb_rt_bind_field(scope, root, form, "/title", @runtime_abi.WIDGET_TEXT) >
    0,
  )
  assert_true(
    host.nb_rt_bind_field(
      scope,
      root,
      form,
      "/done",
      @runtime_abi.WIDGET_CHECKBOX,
    ) >
    0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let title = scene.children_ids(scene.root_id())[0]
  let done = scene.children_ids(scene.root_id())[1]
  assert_eq(scene.text_of(title).unwrap().0, "seed")
  forms.backend["/title"] = "server"
  forms.backend["/done"] = "true"
  assert_eq(host.drain(0), 0)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(title).unwrap().0, "server")
  let checked = scene.text_of(done).unwrap().0
  // An edit typed but not yet forwarded is the user's: no reload over it.
  let r = scene.abs_rect(title).unwrap()
  click_at(driver, r.x + r.w - 1.0, r.y + 1.0)
  assert_eq(driver.push_key(@signal.KeyInput::text("!")), L1)
  forms.backend["/title"] = "other"
  forms.backend["/done"] = "false"
  host.sync_forms()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(title).unwrap().0, "server!")
  assert_true(scene.text_of(done).unwrap().0 != checked)
  // Once forwarded, the backend holds it.
  assert_true(host.dispatch_pending() >= 0)
  assert_eq(forms.backend.get("/title"), Some("server!"))
}

///|
test "reloading a composing field discards the composition and its session" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  assert_true(
    host.nb_rt_bind_field(
      host.root_scope(),
      host.root_node(),
      form,
      "/title",
      @runtime_abi.WIDGET_TEXT,
    ) >
    0,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  click_child(host, 0)
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session=s))
  forms.backend["/title"] = "server"
  host.sync_forms()
  assert_true(driver.ime_session() != s)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.take_platform_actions(), [DiscardIme(s)])
  assert_false(driver.push_ime_commit("你", session=s))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  assert_eq(
    scene.text_of(scene.children_ids(scene.root_id())[0]).unwrap().0,
    "server",
  )
}

///|
/// P1-5, P1-6: an action node takes focus and Space; hiding a focused
/// composing field releases it.
test "an action node is focusable and a hidden field drops focus input" {
  let forms = ScriptedForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let button = host.nb_rt_create_text(scope, root, 7, 0, "Save", 0)
  assert_true(host.nb_rt_register_action(scope, button, "save") > 0)
  let form = host.nb_rt_open_form("update", "rev", "{}")
  let field = host.nb_rt_bind_field(
    scope,
    root,
    form,
    "/title",
    @runtime_abi.WIDGET_TEXT,
  )
  assert_true(field > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let save = scene.find_by_key(7UL)
  let rs = scene.abs_rect(save).unwrap()
  click_at(driver, rs.x + 1.0, rs.y + 1.0)
  assert_eq(scene.focused_id(), save)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_space)), L2_5)
  assert_eq(host.dispatch_pending(), 1)
  assert_eq(bundle.dispatched.map(d => d.0), ["save", "save"])
  let title = scene.children_ids(scene.root_id())[1]
  let rt = scene.abs_rect(title).unwrap()
  click_at(driver, rt.x + 1.0, rt.y + 1.0)
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session=s))
  assert_eq(host.nb_rt_set_visible(field, 0), 0)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.take_platform_actions(), [DiscardIme(s)])
  assert_eq(driver.push_key(@signal.KeyInput::text("x")), Unhandled)
  assert_eq(forms.backend.get("/title"), Some("seed"))
}

///|
/// P1-7: while a Retry holds the frame nothing reaches the bundle, and a
/// failed dispatch is reported, not swallowed.
test "dispatch and drain wait for a held frame and report bundle errors" {
  let (host, bundle) = fixture()
  bundle.on_dispatch = (_, name, _) => if name == "bad" { -3 } else { 0 }
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let good = host.nb_rt_create_text(scope, root, 7, 0, "Good", 0)
  let bad = host.nb_rt_create_text(scope, root, 8, 0, "Bad", 0)
  assert_true(host.nb_rt_register_action(scope, good, "good") > 0)
  assert_true(host.nb_rt_register_action(scope, bad, "bad") > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let driver = host.driver()
  let scene = driver.scene()
  let rg = scene.abs_rect(scene.find_by_key(7UL)).unwrap()
  let rb = scene.abs_rect(scene.find_by_key(8UL)).unwrap()
  click_at(driver, rg.x + 1.0, rg.y + 1.0)
  assert_eq(host.nb_rt_set_text(good, "Good!"), 0)
  assert_true(host.flush(shaper, submit=_ => Retry) is Frame(_, Some(Retry)))
  let calls = host.bundle_calls()
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(host.drain(4), 0)
  assert_eq(host.bundle_calls(), calls)
  assert_true(host.needs_frame())
  assert_true(host.flush(shaper) is Frame(_, Some(Accepted)))
  assert_eq(host.dispatch_pending(), 1)
  click_at(driver, rb.x + 1.0, rb.y + 1.0)
  click_at(driver, rg.x + 1.0, rg.y + 1.0)
  assert_eq(host.dispatch_pending(), -3)
  assert_eq(bundle.dispatched.map(d => d.0), ["good", "bad", "good"])
  assert_eq(host.bundle_errors().0, 1)
}

///|
/// P1-8: a registration must not outlive its node.
test "an action registered from an outer scope on an inner node is refused" {
  let (host, bundle) = fixture()
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  let baseline = host.live_handles()
  let child = host.nb_rt_scope_child(scope)
  let inner = host.nb_rt_create_text(child, root, 30, 0, "x", 0)
  assert_eq(
    host.nb_rt_register_action(scope, inner, "go"),
    @runtime_abi.ERR_STALE_HANDLE,
  )
  assert_eq(host.nb_rt_scope_dispose(child), 0)
  assert_eq(host.live_handles(), baseline)
  let shaper = @engine.DeterministicMetricsShaper::new()
  for i in 0..<50 {
    let c = host.nb_rt_scope_child(scope)
    let n = host.nb_rt_create_text(c, root, 40 + i, 0, "row", 0)
    assert_true(host.nb_rt_register_action(c, n, "go") > 0)
    assert_true(host.flush(shaper) is Frame(_, Some(Accepted)))
    assert_eq(host.nb_rt_scope_dispose(c), 0)
  }
  assert_eq(host.live_handles(), baseline)
  assert_true(host.flush(shaper) is Frame(_, Some(Accepted)))
  assert_eq(host.driver().accepted_action_count(), 0)
}
