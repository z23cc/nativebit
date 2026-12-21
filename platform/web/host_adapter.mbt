///|
fn host_command_copy(
  id_lo : Int32,
  id_hi : Int32,
  text : String,
  generation : Int32,
) -> Int32 = "host" "command_copy"

///|
fn host_ax_stage_value(
  rev : UInt32,
  id_lo : UInt32,
  id_hi : UInt32,
  value : String,
) -> Unit = "host" "ax_stage_value"

///|
fn host_publish_ax_snapshot(packed : String, len : Int32) -> Unit = "host" "publish_ax_snapshot"

///|
pub struct WebClipboardPort {
  priv mut last_text : String
}

///|
pub fn WebClipboardPort::new() -> WebClipboardPort {
  { last_text: "", }
}

///|
pub fn WebClipboardPort::last_written(self : WebClipboardPort) -> String {
  self.last_text
}

///|
pub impl @element.ClipboardPort for WebClipboardPort with fn get_text(_) {
  ""
}

///|
pub impl @element.ClipboardPort for WebClipboardPort with fn set_text(
  self,
  text,
) {
  self.last_text = text
  @web_core.host_clipboard_write(text)
  true
}

///|
pub struct WebAxBridge {
  priv mut last_snapshot : @element.AxSnapshot?
  priv mut last_focusable : Array[UInt64]
  mut rev : UInt32
  mut node_count : Int32
  mut packet_bytes : Int32
  priv version : Int32
}

///|
/// Publishes NBAX packets at the highest opted-in version (`nbax_v4`, `nbax_v3`,
/// `nbax_v2`), else v1.
pub fn WebAxBridge::new(
  nbax_v2~ : Bool = false,
  nbax_v3~ : Bool = false,
  nbax_v4~ : Bool = false,
) -> WebAxBridge {
  let version = nbax_version(nbax_v2, nbax_v3, nbax_v4)
  {
    last_snapshot: None,
    last_focusable: [],
    rev: 0U,
    node_count: 0,
    packet_bytes: 0,
    version,
  }
}

///|
pub fn[State, Msg] WebAxBridge::publish_accepted(
  self : WebAxBridge,
  rt : @element.Runtime[State, Msg],
) -> Unit {
  guard rt.capture_ax_snapshot() is Some(snap) else { return }
  let focusable = if self.version == 1 {
    self.last_focusable
  } else {
    rt.ax_focusable_ids(snap)
  }
  if self.last_snapshot is Some(prev) &&
    prev.focused_idx == snap.focused_idx &&
    prev.tree_truncated == snap.tree_truncated &&
    self.last_focusable == focusable &&
    prev.nodes == snap.nodes {
    return
  }
  let pkt = rt.encode_next_ax_packet(
    snap,
    nbax_v2=self.version == 2,
    nbax_v3=self.version == 3,
    nbax_v4=self.version == 4,
  )
  for (packed_id, value) in pkt.external_values {
    host_ax_stage_value(
      pkt.rev,
      packed_id.to_uint(),
      (packed_id >> 32).to_uint(),
      value,
    )
  }
  host_publish_ax_snapshot(
    @web_core.pack_bytes_u16(pkt.bytes),
    pkt.bytes.length(),
  )
  rt.commit_ax_publish_success(pkt.next_published_values)
  self.last_snapshot = Some(snap)
  self.last_focusable = focusable
  self.rev = pkt.rev
  self.node_count = snap.nodes.length()
  self.packet_bytes = pkt.bytes.length()
}

///|
/// Keep the Elm driver's existing import path for callers of the shared ports.
pub using @web_core {
  type WebHostOutbound,
  type WebIconPort,
  type WebSurfacePort,
  type WebTextShaper,
  dpr_or_one,
  frame_time,
  host_clipboard_write,
  key_selector,
  pack_bytes_u16,
  pack_bytes_view_u16,
  protocol_version,
  submit_code,
  submit_frame,
  web_host_caps,
}
