///|
priv struct SmokeForms {
  mut form : Int32
  mut title : String
  mut secret : @signal.SecretBuffer?
  mut checked : Bool
  mut frozen : Bool
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn pointer_kind(_, op, pointer) {
  match (op, pointer) {
    ("tasks_update", "/title" | "/needs_review") => Readable
    ("tasks_update", "/audit_note") => WriteOnly
    _ => Unknown
  }
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn open_form(
  self,
  op,
  _,
  seed : @json.Json,
) {
  guard op == "tasks_update" else { return -3 }
  self.form += 1
  self.title = match seed {
    { "title": String(value), .. } => value
    _ => "draft"
  }
  self.form
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn close_form(self, _) {
  self.title = ""
  self.secret = None
  self.checked = false
  self.frozen = false
  0
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn read_field(self, _, pointer) {
  if pointer == "/needs_review" {
    if self.checked {
      "true"
    } else {
      "false"
    }
  } else {
    self.title
  }
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn write_field(
  self,
  _,
  pointer,
  value,
) {
  if pointer == "/needs_review" {
    self.checked = value == "true"
  } else {
    self.title = value
  }
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn write_secret(
  self,
  _,
  _,
  value,
) {
  self.secret = Some(value)
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn submit_form(_, _) {
  0
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn resolve_conflict(_, _, _) {
  -3
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn resolve_frozen(_, _, _) {
  -3
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn status(self, _) {
  {
    ..@runtime_abi.FormStatus::idle(),
    has_conflict: self.checked,
    frozen_intent: if self.frozen {
      1
    } else {
      -1
    },
    secret_has_value: self.secret is Some(buffer) && buffer.has_value(),
  }
}

///|
let external_title : String = "x".repeat(33_000)

///|
/// The fixture encodes external values and error relations for the browser AX smoke test.
fn encode_ax(driver : @signal.SceneDriver) -> @host.AxEncodedPacket? {
  let scene = driver.scene()
  guard driver.root() is Some(main) else { return None }
  let children = scene.children_ids(main.id())
  guard children is [_, title, secret, checkbox, ..] else { return None }
  guard (scene.presented_rect(title), scene.presented_rect(secret))
    is (Some(title_rect), Some(secret_rect)) else {
    return None
  }
  guard scene.presented_rect(checkbox) is Some(checkbox_rect) else {
    return None
  }
  let title_node : @host.AxSnapshotNode = {
    packed_id: 1UL,
    parent_idx: -1,
    role: TextField,
    rect: title_rect,
    label: "Title",
    value: "",
    sel_start: 0,
    sel_len: 0,
    enabled: true,
    focused: false,
    pressable: false,
    settable: false,
    row_index: -1,
    row_count: 0,
  }
  let frame = scene.accepted_frame_id()
  let packet = @host.encode_nbax_v7(
    {
      frame_id: frame,
      focused_idx: -1,
      nodes: [
        { ..title_node, value: external_title, },
        {
          ..title_node,
          packed_id: 2UL,
          rect: secret_rect,
          label: "Audit note",
        },
        {
          ..title_node,
          packed_id: 3UL,
          role: ErrorMessage,
          label: "Enter a title",
          row_index: 0,
        },
        {
          ..title_node,
          packed_id: 4UL,
          role: CheckBox(false),
          rect: checkbox_rect,
          label: "Needs review",
        },
      ],
      tree_truncated: false,
    },
    frame,
    {},
    is_invalid=key => key == 1UL,
  )
  Some(packet)
}
