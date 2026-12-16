///|
priv struct SmokeForms {
  mut form : Int32
  mut title : String
  mut secret : @signal.SecretBuffer?
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn pointer_kind(_, op, pointer) {
  match (op, pointer) {
    ("tasks_update", "/title") => Readable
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
  0
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn read_field(self, _, _) {
  self.title
}

///|
impl @runtime_abi.FormPort for SmokeForms with fn write_field(self, _, _, value) {
  self.title = value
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
    secret_has_value: self.secret is Some(buffer) && buffer.has_value(),
  }
}

///|
/// A v5 packet from the fixture until signal's AX encoder is linked downstream.
fn encode_ax(driver : @signal.SceneDriver) -> FixedArray[Byte]? {
  let scene = driver.scene()
  let children = scene.children_ids(scene.root_id())
  guard children is [_, title, secret, ..] else { return None }
  guard (scene.presented_rect(title), scene.presented_rect(secret))
    is (Some(title_rect), Some(secret_rect)) else {
    return None
  }
  let title_node : @element.AxSnapshotNode = {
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
  let packet = @element.encode_nbax_v5(
    {
      frame_id: frame,
      focused_idx: -1,
      nodes: [
        title_node,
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
      ],
      tree_truncated: false,
    },
    frame,
    {},
    is_invalid=key => key == 1UL,
  )
  Some(packet.bytes)
}
