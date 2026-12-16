///|
fn host_sync_ime_model(
  active : Int32,
  session : UInt32,
  seq : Int32,
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  marked_start : Int32,
  marked_len : Int32,
) -> Unit = "host" "sync_ime_model"

///|
fn host_sync_ime_geometry(
  session : UInt32,
  caret : Int32,
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  visible : Int32,
) -> Unit = "host" "sync_ime_geometry"

///|
fn host_discard_ime(session : UInt32) -> Unit = "host" "discard_ime"

///|
fn host_set_cursor(kind : Int32) -> Unit = "host" "set_cursor"

///|
pub fn host_clipboard_write(text : String) -> Unit = "host" "clipboard_write"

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
fn host_submit_frame(
  base : String,
  base_len : Int32,
  ext : String,
  ext_len : Int32,
) -> Int32 = "host" "submit_frame_ext"

///|
pub struct WebHostOutbound {
  priv mut discard_count : Int32
  priv mut marked : Bool
}

///|
pub fn WebHostOutbound::new() -> WebHostOutbound {
  { discard_count: 0, marked: false, }
}

///|
pub fn WebHostOutbound::has_marked(self : WebHostOutbound) -> Bool {
  self.marked
}

///|
pub fn WebHostOutbound::discard_ime_count(self : WebHostOutbound) -> Int32 {
  self.discard_count
}

///|
pub impl @element.HostOutboundPort for WebHostOutbound with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.marked = active && marked_start >= 0 && marked_len > 0
  host_sync_ime_model(
    active.to_int(),
    session,
    seq.to_uint().reinterpret_as_int(),
    text,
    sel_start,
    sel_len,
    marked_start,
    marked_len,
  )
}

///|
pub impl @element.HostOutboundPort for WebHostOutbound with fn sync_ime_geometry(
  _,
  session,
  caret,
  rect,
  visible,
) {
  host_sync_ime_geometry(
    session,
    caret,
    rect.x,
    rect.y,
    rect.w,
    rect.h,
    visible.to_int(),
  )
}

///|
pub impl @element.HostOutboundPort for WebHostOutbound with fn discard_ime(
  self,
  session,
) {
  self.discard_count = self.discard_count + 1
  self.marked = false
  host_discard_ime(session)
}

///|
pub impl @element.HostOutboundPort for WebHostOutbound with fn set_cursor(
  _,
  kind,
) {
  host_set_cursor(
    match kind {
      Arrow => 0
      IBeam => 1
      PointingHand => 2
    },
  )
}

///|
pub impl @element.HostOutboundPort for WebHostOutbound with fn set_drag_rects(
  _,
  _,
  _ : Array[@nb.Rect],
) {
  ()
}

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
  host_clipboard_write(text)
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
  host_publish_ax_snapshot(pack_bytes_u16(pkt.bytes), pkt.bytes.length())
  rt.commit_ax_publish_success(pkt.next_published_values)
  self.last_snapshot = Some(snap)
  self.last_focusable = focusable
  self.rev = pkt.rev
  self.node_count = snap.nodes.length()
  self.packet_bytes = pkt.bytes.length()
}

///|
pub fn submit_frame(
  base : FixedArray[Byte],
  ext : FixedArray[Byte],
) -> @engine.SubmitResult {
  match
    host_submit_frame(
      pack_bytes_u16(base),
      base.length(),
      pack_bytes_u16(ext),
      ext.length(),
    ) {
    0 => Accepted
    2 => NeedFull
    3 => NeedReshape
    4 => UnsupportedFeature
    5 => NeedIconRefresh
    _ => Retry
  }
}
