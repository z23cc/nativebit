///|
let test_frozen_key : String = "idempotency-private-7259"

///|
struct RecordingForms {
  mut opens : Int32
  mut closes : Int32
  mut seed : Json
  values : Array[(String, String)]
  mut secret : @signal.SecretBuffer?
}

///|
fn RecordingForms::new() -> RecordingForms {
  {
    opens: 0,
    closes: 0,
    seed: Json::object(Map([])),
    values: [],
    secret: None,
  }
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn pointer_kind(
  _,
  _,
  pointer,
) {
  match pointer {
    "/audit_note"
    | "/a~1b~0c"
    | "/nested/audit_note"
    | "/rows/0/audit_note"
    | "/rows/1" => WriteOnly
    "/title" | "/done" => Readable
    _ => Unknown
  }
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn open_form(
  self,
  _,
  _,
  seed,
) {
  self.opens = self.opens + 1
  self.seed = seed
  self.opens
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn close_form(self, _) {
  self.closes = self.closes + 1
  0
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn read_field(_, _, pointer) {
  if pointer == "/title" {
    "seed"
  } else {
    "false"
  }
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn write_field(
  self,
  _,
  pointer,
  value,
) {
  self.values.push((pointer, value))
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn write_secret(
  self,
  _,
  _,
  buffer,
) {
  self.secret = Some(buffer)
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn resolve_conflict(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn resolve_frozen(_, _, _) {
  0
}

///|
impl @runtime_abi.FormPort for RecordingForms with fn status(self, _) {
  {
    ..@runtime_abi.FormStatus::idle(),
    dirty: true,
    frozen_intent: 42,
    frozen_key: test_frozen_key,
    field_errors: [("/title", "required")],
    secret_has_value: self.secret is Some(b) && b.has_value(),
  }
}

///|
test "write-only form input stays behind the secret boundary" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let root = host.root_node()
  // A writeOnly member anywhere in the seed refuses the whole form before the
  // backend sees it: top level, an escaped name, nested, inside an array
  // object, as an array element, or by contract field name alone.
  for
    seed in [
      "{\"title\":\"keep\",\"audit_note\":\"x\"}", "{\"a/b~c\":\"x\"}", "{\"nested\":{\"title\":\"t\",\"audit_note\":\"x\"}}",
      "{\"rows\":[{\"id\":\"a\",\"audit_note\":\"x\"}]}", "{\"rows\":[{\"id\":\"a\"},\"x\"]}",
      "{\"deep\":[{\"audit_note\":\"x\"}]}",
    ] {
    assert_eq(host.nb_rt_open_form("update", "rev", seed), -4)
  }
  assert_eq(forms.opens, 0)
  let seed =
    #|{"title":"keep","nested":{"title":"nested"},
    #| "rows":[{"id":"a"}]}
  let form = host.nb_rt_open_form("update", "rev", seed)
  assert_true(form > 0)
  assert_eq(forms.seed, @json.parse(seed))
  for pointer in ["/audit_note", "/nested/audit_note"] {
    assert_eq(host.nb_rt_bind_field(scope, root, form, pointer, 1), -4)
  }
  for pointer in ["/title", "/missing"] {
    assert_eq(host.nb_rt_bind_secret_field(scope, root, form, pointer), -4)
  }
  let field = host.nb_rt_bind_secret_field(scope, root, form, "/audit_note")
  assert_true(field > 0)
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let id = scene.children_ids(scene.root_id())[0]
  let r = scene.abs_rect(id).unwrap()
  click_at(driver, r.x + 1.0, r.y + 1.0)
  assert_eq(scene.focused_id(), id)
  let plaintext = "s3cret!"
  assert_eq(driver.push_key(@signal.KeyInput::text(plaintext)), L1)
  assert_eq(
    driver.push_key(
      @signal.KeyInput::selector(@engine.sel_move_left_and_modify_selection),
    ),
    L1,
  )
  for key in ['c', 'x'] {
    assert_eq(
      driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, key)),
      L2,
    )
  }
  assert_eq(host.dispatch_pending(), 0)
  assert_false(
    host
    .take_platform_actions()
    .iter()
    .any(action => action is ClipboardWrite(_)),
  )
  assert_eq(forms.values, [])
  assert_eq(forms.secret.unwrap().with_plaintext(value => value), plaintext)
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(id).unwrap().0, "•••••••")
  let ime = driver.ime_model().unwrap()
  assert_false(ime.active)
  assert_eq(ime.text, "•••••••")
  let status = host.nb_rt_form_status_json(form)
  assert_false(status.contains(plaintext))
  assert_false(status.contains(test_frozen_key))
  assert_true(status.contains("****7259"))
  assert_true(
    @json.parse(status) is Object(obj) &&
    obj.get("secret_has_value") is Some(True),
  )
}
