///|
let test_frozen_key : String = "idempotency-private-7259"

///|
struct RecordingForms {
  mut opens : Int32
  mut closes : Int32
  mut seed : Json
  values : Array[(String, String)]
  mut secret : @signal.SecretBuffer?
  mut dirty : Bool
  mut done : String
  mut errors : Array[(String, String)]
}

///|
fn RecordingForms::new() -> RecordingForms {
  {
    opens: 0,
    closes: 0,
    seed: Json::object(Map([])),
    values: [],
    secret: None,
    dirty: true,
    done: "false",
    errors: [("/title", "required")],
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
impl @runtime_abi.FormPort for RecordingForms with fn read_field(
  self,
  _,
  pointer,
) {
  if pointer == "/title" {
    "seed"
  } else {
    self.done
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
    dirty: self.dirty,
    frozen_intent: 42,
    frozen_key: test_frozen_key,
    field_errors: self.errors,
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

///|
fn only_form_field_ax_flags(host : @runtime_abi.RuntimeHost) -> UInt32 raise {
  let packet = host.driver().encode_ax_packet_v5(1U).unwrap()
  assert_eq(packet[16], b'\x02')
  let flags = 32 + 72 + 56
  packet[flags].to_uint() | (packet[flags + 1].to_uint() << 8)
}

///|
test "form AX errors changed during Retry are applied and cleared after accept" {
  let forms = RecordingForms::new()
  forms.errors = []
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  let field = host.nb_rt_bind_field(
    host.root_scope(),
    host.root_node(),
    form,
    "/title",
    @runtime_abi.WIDGET_TEXT,
  )
  assert_true(field > 0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(
    host.flush(shaper, submit=_ => Retry) is Frame(Staged(_), Some(Retry)),
  )
  let driver = host.driver()
  let rev = driver.ax_revision()
  forms.errors = [("/title", "required"), ("/unknown", "ignored")]
  host.sync_forms()
  assert_eq(driver.ax_revision(), rev)
  assert_true(driver.encode_ax_packet_v5(1U) is None)
  assert_true(host.flush(shaper) is Frame(HeldForRetry, Some(Accepted)))
  host.sync_forms()
  assert_eq(driver.ax_revision(), rev + 1)
  assert_eq(only_form_field_ax_flags(host) & 2048U, 2048U)
  forms.errors = [("/unknown", "ignored")]
  host.sync_forms()
  assert_eq(only_form_field_ax_flags(host) & 2048U, 0U)
  assert_eq(driver.ax_revision(), rev + 2)
}

///|
test "form AX checkbox tracks backend refresh on the first accepted frame" {
  let forms = RecordingForms::new()
  forms.dirty = false
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  let field = host.nb_rt_bind_field(
    host.root_scope(),
    host.root_node(),
    form,
    "/done",
    @runtime_abi.WIDGET_CHECKBOX,
  )
  assert_true(field > 0)
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(only_form_field_ax_flags(host) & 64U, 0U)
  forms.done = "true"
  host.sync_forms()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let id = scene.children_ids(scene.root_id())[0]
  assert_eq(scene.text_of(id).unwrap().0, "[x]")
  assert_eq(only_form_field_ax_flags(host) & 64U, 64U)
}

///|
test "a multiline field keeps line breaks, moves between lines and takes a style" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  let style : @runtime_abi.StyleSpec = {
    ..@runtime_abi.StyleSpec::default(),
    text: { ..@engine.TextStyle::default(), font_size_pt: 14.0, wrap: true, },
  }
  assert_true(host.register_style(20, style))
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  let (scope, root) = (host.root_scope(), host.root_node())
  assert_eq(
    host.nb_rt_bind_field(scope, root, form, "/title", 6),
    @runtime_abi.ERR_INVALID_ARG,
  )
  let field = host.nb_rt_bind_field(
    scope,
    root,
    form,
    "/title",
    @runtime_abi.WIDGET_MULTILINE,
  )
  assert_true(field > 0)
  assert_eq(host.nb_rt_set_style(field, 99), @runtime_abi.ERR_INVALID_ARG)
  assert_eq(host.nb_rt_set_style(field, 20), 0)
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let id = scene.children_ids(scene.root_id())[0]
  assert_eq(scene.text_of(id).unwrap(), ("seed", style.text))
  let r = scene.abs_rect(id).unwrap()
  click_at(driver, r.x + r.w - 1.0, r.y + 1.0)
  assert_eq(scene.focused_id(), id)
  let key = (sel : UInt32) => @signal.KeyInput::selector(sel)
  assert_eq(driver.push_key(@signal.KeyInput::text("one")), L1)
  assert_eq(driver.push_key(key(@engine.sel_insert_newline)), L1)
  assert_eq(driver.push_key(@signal.KeyInput::text("two")), L1)
  let caret = () => driver.ime_model().unwrap().sel_start
  assert_eq(caret(), 11)
  // The field claims vertical moves and keeps the column: from the end of
  // "two" up to after "see", then back.
  assert_eq(driver.push_key(key(@engine.sel_move_up)), L1)
  assert_eq(caret(), 3)
  assert_eq(driver.push_key(key(@engine.sel_move_down)), L1)
  assert_eq(caret(), 11)
  assert_eq(host.dispatch_pending(), 0)
  assert_eq(forms.values.last(), Some(("/title", "seedone\ntwo")))
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  assert_eq(scene.text_of(id).unwrap(), ("seedone\ntwo", style.text))
}

///|
test "a text field keeps one line and, unbound, moves its caret on Up" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  let field = host.nb_rt_bind_field(
    host.root_scope(),
    host.root_node(),
    form,
    "/title",
    @runtime_abi.WIDGET_TEXT,
  )
  assert_true(field > 0)
  let driver = host.driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let id = scene.children_ids(scene.root_id())[0]
  let r = scene.abs_rect(id).unwrap()
  click_at(driver, r.x + 1.0, r.y + 1.0)
  assert_eq(scene.focused_id(), id)
  ignore(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_insert_newline)),
  )
  assert_eq(driver.ime_model().unwrap().text, "seed")
  // No keymap binds Up here, so the field keeps it.
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_up)),
    L1,
  )
  let ime = driver.ime_model().unwrap()
  assert_eq((ime.text, ime.sel_start, ime.sel_len), ("seed", 0, 0))
}

///|
test "style 0 applies to a field that asks for it and leaves the others alone" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  let style : @runtime_abi.StyleSpec = {
    ..@runtime_abi.StyleSpec::default(),
    text: { ..@engine.TextStyle::default(), font_size_pt: 19.0, },
  }
  assert_true(host.register_style(0, style))
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let form = host.nb_rt_open_form("update", "rev", "")
  let bind = () => {
    host.nb_rt_bind_field(
      host.root_scope(),
      host.root_node(),
      form,
      "/title",
      @runtime_abi.WIDGET_TEXT,
    )
  }
  assert_true(bind() > 0)
  let styled = bind()
  assert_eq(host.nb_rt_set_style(styled, 0), 0)
  let scene = host.driver().scene()
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(_), Some(Accepted)),
  )
  let font = (i : Int32) => {
    let id = scene.children_ids(scene.root_id())[i]
    scene.text_of(id).unwrap().1.font_size_pt
  }
  assert_eq(font(0), @engine.TextStyle::default().font_size_pt)
  assert_eq(font(1), 19.0)
}

///|
test "composition belongs to the backend form of the live focused field" {
  let forms = RecordingForms::new()
  let (host, bundle) = fixture(forms~)
  defer host.close() |> ignore
  assert_eq(host.load(bundle, task_templates), 0)
  assert_eq(host.mount(), 0)
  let scope = host.root_scope()
  let first = host.nb_rt_open_form("update", "rev", "{}")
  let second = host.nb_rt_open_form("update", "rev", "{}")
  let second_scope = host.nb_rt_scope_child(scope)
  assert_true(
    host.nb_rt_bind_field(scope, host.root_node(), first, "/title", 1) > 0,
  )
  assert_true(
    host.nb_rt_bind_field(second_scope, host.root_node(), second, "/title", 1) >
    0,
  )
  let driver = host.driver()
  let root = driver.root().unwrap()
  let search_buffer = @signal.TextBuffer::new(root.scope(), initial="search")
  let search = driver
    .mount_text_field(root.scope(), root, 17UL, search_buffer)
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(_), Some(Accepted)))
  let scene = driver.scene()
  let children = scene.children_ids(root.id())
  let focus = node => {
    let r = scene.abs_rect(node).unwrap()
    click_at(driver, r.x + 1.0, r.y + 1.0)
    assert_eq(scene.focused_id(), node)
  }
  assert_eq(host.composing_form(), None)
  focus(children[0])
  assert_true(driver.push_ime_marked("ni", session=driver.ime_session()))
  assert_eq(host.composing_form(), Some(1))
  focus(children[1])
  assert_eq(host.composing_form(), None)
  assert_true(driver.push_ime_marked("hao", session=driver.ime_session()))
  assert_eq(host.composing_form(), Some(2))
  assert_true(driver.push_ime_commit("好", session=driver.ime_session()))
  assert_eq(host.composing_form(), None)
  focus(search.id())
  assert_true(driver.push_ime_marked("q", session=driver.ime_session()))
  assert_eq(host.composing_form(), None)
  focus(children[0])
  assert_true(driver.push_ime_marked("ni", session=driver.ime_session()))
  assert_true(driver.push_ime_unmark(session=driver.ime_session()))
  assert_eq(host.composing_form(), None)
  focus(children[1])
  assert_true(driver.push_ime_marked("hao", session=driver.ime_session()))
  assert_eq(host.nb_rt_scope_dispose(second_scope), 0)
  assert_eq(host.composing_form(), None)
}

///|
fn error_message_nodes(
  runtime : @runtime_abi.RuntimeHost,
) -> Array[(UInt32, UInt32, UInt32)] raise {
  runtime.flush(@engine.DeterministicMetricsShaper::new()) |> ignore
  let bytes = runtime.driver().encode_ax_packet_v5(1U).unwrap()
  let word = offset => {
    bytes[offset].to_uint() |
    (bytes[offset + 1].to_uint() << 8) |
    (bytes[offset + 2].to_uint() << 16) |
    (bytes[offset + 3].to_uint() << 24)
  }
  assert_eq(word(4) & 0xFFFFU, 5U)
  let records : Array[(UInt32, UInt32, UInt32)] = []
  for i in 0..<word(16).reinterpret_as_int() {
    let at = 32 + 72 * i
    // NBAX v5 node record: role, flags, and ErrorMessage's owner index.
    records.push((word(at + 12), word(at + 56), word(at + 60)))
  }
  records
}

///|
test "host error text is related to its invalid field and detaches on clear or unmount" {
  let (runtime, bundle) = fixture(forms=RecordingForms::new())
  assert_eq(runtime.load(bundle, task_templates), 0)
  assert_eq(runtime.mount(), 0)
  let root = runtime.root_node()
  let scope = runtime.root_scope()
  let form = runtime.nb_rt_open_form("update", "1", "{}")
  assert_true(
    runtime.nb_rt_bind_field(
      scope,
      root,
      form,
      "/title",
      @runtime_abi.WIDGET_TEXT,
    ) >
    0,
  )
  let message_scope = runtime.nb_rt_scope_child(scope)
  let label = runtime.nb_rt_create_text(
    message_scope, root, 877, 0, "Required title", 0,
  )
  runtime.sync_forms()
  assert_eq(
    runtime.bind_field_error_message(root, Some(1), "/title"),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_eq(
    runtime.bind_field_error_message(label, Some(99), "/title"),
    @runtime_abi.ERR_STALE_HANDLE,
  )
  assert_eq(
    runtime.bind_field_error_message(label, Some(1), "/unknown"),
    @runtime_abi.ERR_INVALID_ARG,
  )
  assert_eq(runtime.bind_field_error_message(label, Some(1), "/title"), 0)
  let nodes = error_message_nodes(runtime)
  guard nodes.iter().find_first(node => node.0 == 24U) is Some(error) else {
    fail("no ErrorMessage in the packet")
  }
  assert_true(error.2 < nodes.length().reinterpret_as_uint())
  assert_true((nodes[error.2.reinterpret_as_int()].1 & 2048U) != 0U)
  assert_eq(runtime.bind_field_error_message(label, None, ""), 0)
  let cleared = error_message_nodes(runtime)
  assert_eq(cleared.length(), nodes.length())
  assert_true(cleared.iter().any(node => node.0 == 5U))
  assert_false(cleared.iter().any(node => node.0 == 24U))
  assert_eq(runtime.bind_field_error_message(label, Some(1), "/title"), 0)
  assert_eq(runtime.nb_rt_scope_dispose(message_scope), 0)
  let unmounted = error_message_nodes(runtime)
  assert_eq(unmounted.length(), nodes.length() - 1)
  assert_false(unmounted.iter().any(node => node.0 == 24U))
  assert_true(unmounted.iter().any(node => (node.1 & 2048U) != 0U))
  assert_eq(
    runtime.bind_field_error_message(label, Some(1), "/title"),
    @runtime_abi.ERR_STALE_HANDLE,
  )
}
