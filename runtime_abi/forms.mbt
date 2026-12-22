///|
/// Managed forms and write safety (contract §3).
///
/// Field values live in MoonBit buffers: a readable field in a `TextBuffer`,
/// a `writeOnly` one in an isolated `SecretBuffer`. Edits go straight to the
/// `FormPort` without passing through script, and nothing in this file hands
/// script a secret: the status JSON is rendered here from typed data, reports
/// only `secret_has_value`, and masks the frozen idempotency key.

///|
/// `widget_kind` values of `nb_rt_bind_field`.
pub const WIDGET_TEXT : Int32 = 1

///|
pub const WIDGET_ENUM : Int32 = 2

///|
pub const WIDGET_STEPPER_INT : Int32 = 3

///|
pub const WIDGET_CHECKBOX : Int32 = 4

///|
/// A text field whose buffer keeps line breaks and moves the caret between
/// lines.
pub const WIDGET_MULTILINE : Int32 = 5

///|
/// A syntactically valid RFC 6901 pointer to a member: `/` followed by
/// tokens in which `~` appears only as `~0` or `~1`.
pub fn is_json_pointer(p : String) -> Bool {
  if p.length() < 2 ||
    p.length() > 512 ||
    p.code_unit_at(0) != '/'.to_int().to_uint16() {
    return false
  }
  let n = p.length()
  let mut i = 0
  while i < n {
    let c = p.code_unit_at(i).to_int()
    if c < 0x20 {
      return false
    }
    if c == 0x7E {
      if i + 1 >= n {
        return false
      }
      let d = p.code_unit_at(i + 1).to_int()
      if d != 0x30 && d != 0x31 {
        return false
      }
      i = i + 2
      continue
    }
    i = i + 1
  }
  true
}

///|
/// Escapes one member name as an RFC 6901 token.
fn pointer_token(name : String) -> String {
  let sb = StringBuilder()
  for ch in name {
    match ch {
      '~' => sb.write_string("~0")
      '/' => sb.write_string("~1")
      c => sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
/// Shows only the last four characters of an idempotency key.
fn mask_key(key : String) -> String {
  if key.is_empty() {
    return ""
  }
  let chars = key.to_array()
  if chars.length() <= 4 {
    return "****"
  }
  let sb = StringBuilder()
  sb.write_string("****")
  for i in (chars.length() - 4)..<chars.length() {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
fn RuntimeHost::form_guard(self : RuntimeHost) -> Int32 {
  if self.state is Closed {
    ERR_STALE_HANDLE
  } else if self.in_frame {
    ERR_REENTRANCY
  } else {
    OK
  }
}

///|
/// Whether `value`, found at `pointer`, is or holds a `writeOnly` member at
/// any depth, objects inside arrays included. A member is `writeOnly` when
/// the backend classifies its pointer so, or when its name is one of the
/// contract's `writeOnly` fields.
fn RuntimeHost::holds_secret(
  self : RuntimeHost,
  op_name : String,
  pointer : String,
  name : String?,
  value : Json,
) -> Bool {
  if self.forms.pointer_kind(op_name, pointer) is WriteOnly {
    return true
  }
  if name is Some(n) && self.config.write_only_fields.contains(n) {
    return true
  }
  match value {
    Object(obj) => {
      for k, v in obj {
        if self.holds_secret(
            op_name,
            pointer + "/" + pointer_token(k),
            Some(k),
            v,
          ) {
          return true
        }
      }
      false
    }
    Array(items) => {
      for i, v in items {
        if self.holds_secret(op_name, pointer + "/" + i.to_string(), None, v) {
          return true
        }
      }
      false
    }
    _ => false
  }
}

///|
/// Opens a managed form. A `seed_json` with a `writeOnly` member anywhere is
/// refused with `ERR_SECRET_BOUNDARY`: a secret is never seeded from script.
/// The seed reaches the backend unchanged, which checks it again.
pub fn RuntimeHost::nb_rt_open_form(
  self : RuntimeHost,
  op_name : String,
  base_revision : String,
  seed_json : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard is_action_name(op_name) && base_revision.length() <= 256 else {
    return ERR_INVALID_ARG
  }
  let seed = if seed_json.is_empty() {
    Json::object(Map([]))
  } else {
    let parsed = @json.parse(seed_json, reject_duplicate_keys=true) catch {
      _ => return ERR_INVALID_ARG
    }
    guard parsed is Object(_) else { return ERR_INVALID_ARG }
    parsed
  }
  if self.holds_secret(op_name, "", None, seed) {
    return ERR_SECRET_BOUNDARY
  }
  let id = self.forms.open_form(op_name, base_revision, seed)
  if id < 0 {
    return id
  }
  let h = self.table.alloc(
    FormObj({
      port_id: id,
      op_name,
      secrets: [],
      intents: Map([]),
      plain_status: None,
    }),
    0,
  )
  if h <= 0 {
    self.forms.close_form(id) |> ignore
    return h
  }
  self.open_forms.push(h)
  h
}

///|
fn RuntimeHost::close_form_handle(self : RuntimeHost, form_h : Int32) -> Unit {
  guard self.form_rec(form_h) is Some(rec) else { return }
  for _, ih in rec.intents {
    self.release_handle(ih)
  }
  rec.intents.clear()
  // A closed form keeps no secret, and its fields no backend verdict.
  for b in rec.secrets {
    b.clear()
    b.mark_clean()
  }
  rec.secrets.clear()
  for _, node_h in self.field_by_key {
    if self.table.get(node_h) is Some(NodeObj({ field: Some(f), node, .. })) &&
      f.form == form_h {
      self.driver.set_ax_invalid(node, false) |> ignore
    }
  }
  self.forms.close_form(rec.port_id) |> ignore
  self.release_handle(form_h)
  if self.open_forms.search(form_h) is Some(i) {
    self.open_forms.remove(i) |> ignore
  }
}

///|
pub fn RuntimeHost::nb_rt_close_form(
  self : RuntimeHost,
  form_h : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.form_rec(form_h) is Some(_) else { return ERR_STALE_HANDLE }
  self.close_form_handle(form_h)
  OK
}

///|
fn widget_filter(kind : Int32) -> @signal.InputFilterSpec {
  if kind == WIDGET_STEPPER_INT {
    { max_utf16_len: 12, allow: AsciiInteger, drop_rejected: true, }
  } else {
    @signal.InputFilterSpec::default()
  }
}

///|
fn RuntimeHost::next_field_node_key(self : RuntimeHost) -> UInt64 {
  self.next_field_key = self.next_field_key + 1
  @signal.virtual_list_row_key(0x6E625F6669656C64UL, self.next_field_key)
}

///|
/// Binds a readable form field as a managed widget under `parent_node`.
/// A `writeOnly` pointer is refused with `ERR_SECRET_BOUNDARY`.
pub fn RuntimeHost::nb_rt_bind_field(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  form_h : Int32,
  pointer : String,
  widget_kind : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  guard self.form_rec(form_h) is Some(form) else { return ERR_STALE_HANDLE }
  guard is_json_pointer(pointer) else { return ERR_INVALID_ARG }
  match self.forms.pointer_kind(form.op_name, pointer) {
    WriteOnly => return ERR_SECRET_BOUNDARY
    Unknown => return ERR_INVALID_ARG
    Readable => ()
  }
  guard widget_kind >= WIDGET_TEXT && widget_kind <= WIDGET_MULTILINE else {
    return ERR_INVALID_ARG
  }
  let initial = self.forms.read_field(form.port_id, pointer)
  let key = self.next_field_node_key()
  let driver = self.driver
  if widget_kind == WIDGET_CHECKBOX {
    let checked = sr.scope.signal(initial == "true")
    let node = @signal.NodeHandle::text(
      sr.scope,
      pr.node.scene(),
      key,
      if checked.peek() {
        "[x]"
      } else {
        "[ ]"
      },
    )
    node.bind_text(() => if checked.get() { "[x]" } else { "[ ]" })
    pr.node.append(node) |> ignore
    pr.node.scene().set_control_flags(node.id(), @engine.ctrl_focusable)
    |> ignore
    let h = self.adopt(
      sr,
      scope,
      NodeObj({
        node,
        is_text: true,
        text: "",
        style_id: node.scope().signal(no_style),
        visible: true,
        field: Some({
          form: form_h,
          pointer,
          value: CheckField(checked),
          synced: initial,
          shown: bool_text(checked.peek()),
        }),
        action_h: 0,
      }),
    )
    if h <= 0 {
      return h
    }
    let action_id = self.alloc_action_id()
    driver.register_action(node, action_id) |> ignore
    driver.set_ax_role(node, Some(CheckBox(checked.peek()))) |> ignore
    self.targets[action_id] = Toggle(h)
    self.field_by_key[key] = h
    return h
  }
  let buffer = @signal.TextBuffer::new(
    sr.scope,
    initial~,
    filter=widget_filter(widget_kind),
    multiline=widget_kind == WIDGET_MULTILINE,
  )
  guard driver.mount_text_field(sr.scope, pr.node, key, buffer) is Some(node) else {
    return ERR_INVALID_ARG
  }
  let h = self.adopt(
    sr,
    scope,
    NodeObj({
      node,
      is_text: true,
      text: "",
      style_id: node.scope().signal(no_style),
      visible: true,
      field: Some({
        form: form_h,
        pointer,
        value: PlainField(buffer),
        synced: initial,
        shown: buffer.text(),
      }),
      action_h: 0,
    }),
  )
  if h > 0 {
    self.field_by_key[key] = h
  }
  h
}

///|
/// Binds a `writeOnly` form field. Only pointers the contract declares
/// `writeOnly` are accepted; the value lives in an isolated `SecretBuffer`
/// and the scene, AX tree and IME model only ever see its mask.
pub fn RuntimeHost::nb_rt_bind_secret_field(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  form_h : Int32,
  pointer : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  guard self.form_rec(form_h) is Some(form) else { return ERR_STALE_HANDLE }
  guard is_json_pointer(pointer) else { return ERR_INVALID_ARG }
  guard self.forms.pointer_kind(form.op_name, pointer) is WriteOnly else {
    return ERR_SECRET_BOUNDARY
  }
  let buffer = @signal.SecretBuffer::new(sr.scope)
  let key = self.next_field_node_key()
  guard self.driver.mount_secret_field(sr.scope, pr.node, key, buffer)
    is Some(node) else {
    return ERR_INVALID_ARG
  }
  form.secrets.push(buffer)
  // The buffer leaves the form's list with its field, and is wiped.
  node
  .scope()
  .on_cleanup(() => {
    if form.secrets.search_by(b => physical_equal(b, buffer)) is Some(i) {
      form.secrets.remove(i) |> ignore
    }
    buffer.clear()
  })
  let h = self.adopt(
    sr,
    scope,
    NodeObj({
      node,
      is_text: true,
      text: "",
      style_id: node.scope().signal(no_style),
      visible: true,
      field: Some({
        form: form_h,
        pointer,
        value: SecretField(buffer),
        synced: "",
        shown: "",
      }),
      action_h: 0,
    }),
  )
  if h > 0 {
    self.field_by_key[key] = h
  }
  h
}

///|
/// Routes a field edit to the form backend.
fn RuntimeHost::forward_edit(self : RuntimeHost, key : UInt64) -> Unit {
  guard self.field_by_key.get(key) is Some(node_h) else { return }
  guard self.table.get(node_h) is Some(NodeObj({ field: Some(f), .. })) else {
    return
  }
  guard self.form_rec(f.form) is Some(form) else { return }
  let value = match f.value {
    SecretField(s) => return self.forms.write_secret(form.port_id, f.pointer, s)
    PlainField(b) => b.text()
    CheckField(c) => bool_text(c.peek())
  }
  self.forms.write_field(form.port_id, f.pointer, value)
  f.synced = value
  f.shown = value
}

///|
fn bool_text(b : Bool) -> String {
  if b {
    "true"
  } else {
    "false"
  }
}

///|
/// Only replace a widget that still shows the last synchronized value.
/// Keep the backend value separate from the widget's normalized display.
fn RuntimeHost::reload_clean_field(
  self : RuntimeHost,
  port_id : Int32,
  field : FieldRec,
) -> Unit {
  match field.value {
    SecretField(_) => return
    PlainField(buffer) => {
      let value = self.forms.read_field(port_id, field.pointer)
      guard value != field.synced && buffer.text() == field.shown else {
        return
      }
      self.driver.reload_text(buffer, value) |> ignore
      field.synced = value
      field.shown = buffer.text()
    }
    CheckField(checked) => {
      let value = self.forms.read_field(port_id, field.pointer)
      guard value != field.synced && bool_text(checked.peek()) == field.shown else {
        return
      }
      checked.set(value == "true")
      field.synced = value
      field.shown = bool_text(checked.peek())
    }
  }
}

///|
/// Brings one form's widgets in line with its backend, the single source of
/// truth. Returns the status it acted on.
///
/// - No secret left on the backend (sent, abandoned, reloaded): every secret
///   buffer of the form is wiped.
/// - A clean draft (after a reload, a reconciliation or a background
///   refresh): every bound readable widget shows the backend value again,
///   unless it holds an edit not yet forwarded. A composition over a
///   reloaded field is discarded on the host.
///
/// Nothing is written while a frame is in flight; the next sync catches up.
fn RuntimeHost::sync_form(
  self : RuntimeHost,
  form_h : Int32,
  form : FormRec,
) -> FormStatus {
  let st = self.forms.status(form.port_id)
  if self.driver.graph().is_write_gate_closed() {
    return st
  }
  if !st.secret_has_value {
    for b in form.secrets {
      if b.has_value() {
        b.clear()
        b.mark_clean()
      }
    }
  }
  for _, node_h in self.field_by_key {
    guard self.table.get(node_h) is Some(NodeObj({ field: Some(f), node, .. })) &&
      f.form == form_h else {
      continue
    }
    if !st.dirty {
      self.reload_clean_field(form.port_id, f)
    }
    // Publish the checked state after any reload in this same pass.
    let invalid = !st.field_errors.is_empty() &&
      st.field_errors.iter().any(e => e.0 == f.pointer)
    self.driver.set_ax_invalid(node, invalid) |> ignore
    if f.value is CheckField(c) {
      self.driver.set_ax_role(node, Some(CheckBox(c.peek()))) |> ignore
    }
  }
  st
}

///|
/// The backend form ID that owns the current marked input, if the focused
/// field is still bound to an open form.
pub fn RuntimeHost::composing_form(self : RuntimeHost) -> Int32? {
  guard self.driver.ime_model() is Some({ marked_start, .. }) &&
    marked_start >= 0 else {
    return None
  }
  let focused = self.driver.scene().focused_id()
  for _, node_h in self.field_by_key {
    if self.node_rec(node_h) is Some({ node, field: Some(field), .. }) &&
      node.id() == focused {
      return self.form_rec(field.form).map(form => form.port_id)
    }
  }
  None
}

///|
/// Brings every open form in line with its backend (see `sync_form`). The
/// host runs it after each dispatch batch, each drain, and each submit or
/// resolution; a platform may call it after any backend event of its own.
pub fn RuntimeHost::sync_forms(self : RuntimeHost) -> Unit {
  if self.state is Closed {
    return
  }
  // Snapshot the handles before calling the backend. A single handle
  // needs no array copy.
  fn sync(h : Int32) -> Unit {
    if self.form_rec(h) is Some(form) {
      self.sync_form(h, form) |> ignore
    }
  }
  match self.open_forms {
    [] => ()
    [h] => sync(h)
    _ =>
      for h in self.open_forms.copy() {
        sync(h)
      }
  }
}

///|
fn RuntimeHost::toggle_check(self : RuntimeHost, node_h : Int32) -> Unit {
  guard self.table.get(node_h)
    is Some(NodeObj({ field: Some({ value: CheckField(c), .. }), node, .. })) else {
    self.stale_drops = self.stale_drops + 1
    return
  }
  c.set(!c.peek())
  // Also for a field whose form is closed, which no sync reaches any more.
  self.driver.set_ax_role(node, Some(CheckBox(c.peek()))) |> ignore
  self.forward_edit(node.key())
}

///|
/// Submits a form. Refused with `ERR_WRITE_GATE_CLOSED` while the bundle is
/// mounting: setup must not start writes.
pub fn RuntimeHost::nb_rt_submit_form(
  self : RuntimeHost,
  form_h : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.form_rec(form_h) is Some(form) else { return ERR_STALE_HANDLE }
  if self.mounting {
    return ERR_WRITE_GATE_CLOSED
  }
  let rc = normalize_rc(self.forms.submit_form(form.port_id))
  self.sync_form(form_h, form) |> ignore
  rc
}

///|
/// `1` reload, `2` rebase and keep, `3` cancel.
pub fn RuntimeHost::nb_rt_resolve_conflict(
  self : RuntimeHost,
  form_h : Int32,
  action_code : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.form_rec(form_h) is Some(form) else { return ERR_STALE_HANDLE }
  guard action_code >= 1 && action_code <= 3 else { return ERR_INVALID_ARG }
  if self.mounting {
    return ERR_WRITE_GATE_CLOSED
  }
  let rc = normalize_rc(self.forms.resolve_conflict(form.port_id, action_code))
  self.sync_form(form_h, form) |> ignore
  rc
}

///|
/// `1` replay with the same key, `2` reconcile by reading, `3` mark
/// reconciled, `4` abandon.
pub fn RuntimeHost::nb_rt_resolve_frozen(
  self : RuntimeHost,
  intent_h : Int32,
  action_code : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.table.get(intent_h) is Some(IntentObj(intent)) else {
    return ERR_STALE_HANDLE
  }
  guard action_code >= 1 && action_code <= 4 else { return ERR_INVALID_ARG }
  if self.mounting {
    return ERR_WRITE_GATE_CLOSED
  }
  let rc = normalize_rc(
    self.forms.resolve_frozen(intent.port_intent, action_code),
  )
  // The intent belongs to one of the open forms; a resolution can clear its
  // secret or its draft, so every form is brought back in line.
  self.sync_forms()
  rc
}

///|
fn error_json(code : Int32) -> String {
  let m : Map[String, Json] = Map([])
  m["error"] = Json::number(code.to_double())
  Json::object(m).stringify()
}

///|
/// Non-secret status of a form, rendered here from typed data. A stale handle
/// yields `{"error":-1}`.
pub fn RuntimeHost::nb_rt_form_status_json(
  self : RuntimeHost,
  form_h : Int32,
) -> String {
  if self.form_guard() is g && g != OK {
    return error_json(g)
  }
  guard self.form_rec(form_h) is Some(form) else {
    return error_json(ERR_STALE_HANDLE)
  }
  let st = self.sync_form(form_h, form)
  // Always sync widgets. Only reuse the encoding when the four flags are
  // the entire payload. Never retain a backend key or a mutable error list.
  let plain = st.frozen_intent < 0 &&
    st.frozen_key.is_empty() &&
    st.field_errors.is_empty() &&
    st.reconcile_revision is None &&
    st.reconcile_error is None
  let flags = (st.dirty, st.in_flight, st.has_conflict, st.secret_has_value)
  if plain &&
    form.plain_status is Some((previous, encoded)) &&
    previous == flags {
    return encoded
  }
  let frozen_h = if st.frozen_intent < 0 {
    0
  } else {
    match form.intents.get(st.frozen_intent) {
      Some(h) if self.table.is_live(h) => h
      _ => {
        let h = self.table.alloc(
          IntentObj({ port_intent: st.frozen_intent, }),
          0,
        )
        if h > 0 {
          form.intents[st.frozen_intent] = h
          h
        } else {
          0
        }
      }
    }
  }
  let errors : Array[Json] = []
  for e in st.field_errors {
    if is_json_pointer(e.0) && is_action_name(e.1) {
      let m : Map[String, Json] = Map([])
      m["pointer"] = Json::string(e.0)
      m["code"] = Json::string(e.1)
      errors.push(Json::object(m))
    }
  }
  let m : Map[String, Json] = Map([])
  m["dirty"] = Json::boolean(st.dirty)
  m["in_flight"] = Json::boolean(st.in_flight)
  m["has_conflict"] = Json::boolean(st.has_conflict)
  m["has_frozen"] = Json::boolean(st.frozen_intent >= 0)
  m["frozen_intent_h"] = Json::number(frozen_h.to_double())
  m["frozen_key_masked"] = Json::string(mask_key(st.frozen_key))
  m["field_errors"] = Json::array(errors)
  // The backend is the authority: a buffer it has already cleared must not
  // make the form look as if it still held a secret.
  m["secret_has_value"] = Json::boolean(st.secret_has_value)
  m["reconcile_revision"] = match st.reconcile_revision {
    Some(r) if r.length() <= 256 => Json::string(r)
    _ => Json::null()
  }
  m["reconcile_error"] = match st.reconcile_error {
    Some(e) if is_action_name(e) => Json::string(e)
    _ => Json::null()
  }
  let encoded = Json::object(m).stringify()
  if plain {
    form.plain_status = Some((flags, encoded))
  }
  encoded
}

///|
/// Relates a mounted text node to a bound widget in a backend form. Passing
/// `None` clears the annotation. Signal removes it with the text node's scope.
pub fn RuntimeHost::bind_field_error_message(
  self : RuntimeHost,
  text_handle : Int32,
  form_port_id : Int32?,
  pointer : String,
) -> Int32 {
  let rc = self.write_guard()
  guard rc == OK else { return rc }
  guard self.node_rec(text_handle) is Some(text) else {
    return ERR_STALE_HANDLE
  }
  guard text.is_text && text.field is None && text.action_h == 0 else {
    return ERR_INVALID_ARG
  }
  let owner = match form_port_id {
    None => None
    Some(id) => {
      guard self.open_forms
        .iter()
        .find_first(h => self.form_rec(h) is Some(form) && form.port_id == id)
        is Some(form_handle) else {
        return ERR_STALE_HANDLE
      }
      guard self.field_by_key
        .values()
        .find_first(node_handle => {
          self.node_rec(node_handle) is Some({ field: Some(field), .. }) &&
          field.form == form_handle &&
          field.pointer == pointer
        })
        is Some(node_handle) &&
        self.node_rec(node_handle) is Some({ node, .. }) else {
        return ERR_INVALID_ARG
      }
      Some(node)
    }
  }
  if self.driver.set_ax_error_message(text.node, owner) {
    OK
  } else {
    ERR_WRITE_GATE_CLOSED
  }
}
