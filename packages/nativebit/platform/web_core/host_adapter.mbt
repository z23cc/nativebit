///|
fn host_sync_ime_model(
  active : Int32,
  session : UInt32,
  seq : Int32,
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  id_lo : Int32,
  id_hi : Int32,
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
/// `html` is the same text with its formatting, "" for none.
pub fn host_clipboard_write(text : String, html : String) -> Unit = "host" "clipboard_write"

///|
fn host_submit_frame(
  base : String,
  base_len : Int32,
  ext : String,
  ext_len : Int32,
) -> Int32 = "host" "submit_frame_ext"

///|
struct WebHostOutbound {
  mut discard_count : Int32
  mut marked : Bool
  mut field : UInt64
}

///|
pub fn WebHostOutbound::new() -> WebHostOutbound {
  { discard_count: 0, marked: false, field: 0UL, }
}

///|
/// Names the AX node of the field the next `sync_ime_model` describes, 0 for none.
pub fn WebHostOutbound::set_field(
  self : WebHostOutbound,
  packed_id : UInt64,
) -> Unit {
  self.field = packed_id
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
pub impl @host.HostOutboundPort for WebHostOutbound with fn sync_ime_model(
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
    self.field.to_uint().reinterpret_as_int(),
    (self.field >> 32).to_uint().reinterpret_as_int(),
  )
}

///|
pub impl @host.HostOutboundPort for WebHostOutbound with fn sync_ime_geometry(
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
pub impl @host.HostOutboundPort for WebHostOutbound with fn discard_ime(
  self,
  session,
) {
  self.discard_count = self.discard_count + 1
  self.marked = false
  host_discard_ime(session)
}

///|
pub impl @host.HostOutboundPort for WebHostOutbound with fn set_cursor(_, kind) {
  host_set_cursor(kind.code())
}

///|
pub impl @host.HostOutboundPort for WebHostOutbound with fn set_drag_rects(
  _,
  _,
  _ : Array[@nb.Rect],
) {
  ()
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
