///|
/// A cursor by what it means. A host without one of them shows its closest: Windows has no hands
/// that grab and shows the four arrows of a move, and macOS before 15 has no diagonal resize and
/// shows the arrow.
#derive(Eq, Debug)
pub(all) enum CursorKind {
  Arrow
  IBeam
  PointingHand
  Crosshair
  /// Something here can be grabbed, and is being held.
  OpenHand
  ClosedHand
  /// An edge or a corner of a box can be moved.
  ResizeLeftRight
  ResizeUpDown
  ResizeTopLeftBottomRight
  ResizeTopRightBottomLeft
  /// A divider between columns, or between rows, can be moved.
  ResizeColumn
  ResizeRow
  NotAllowed
  DragCopy
  DragLink
  ContextMenu
}

///|
/// The number of the kind in every host's `set_cursor` (`nb_host_core.h`, `WEB_ABI.md`).
pub fn CursorKind::code(self : CursorKind) -> Int32 {
  match self {
    Arrow => 0
    IBeam => 1
    PointingHand => 2
    Crosshair => 3
    OpenHand => 4
    ClosedHand => 5
    ResizeLeftRight => 6
    ResizeUpDown => 7
    ResizeTopLeftBottomRight => 8
    ResizeTopRightBottomLeft => 9
    ResizeColumn => 10
    ResizeRow => 11
    NotAllowed => 12
    DragCopy => 13
    DragLink => 14
    ContextMenu => 15
  }
}

///|
/// Narrow outbound host synchronization port (`docs/phase2-spec.md` §5).
/// Kept strictly in `element` (never stored in `engine::Scene`, upholding R1/R2/R3).
pub(open) trait HostOutboundPort {
  fn sync_ime_model(
    Self,
    Bool,
    UInt32,
    UInt64,
    String,
    Int32,
    Int32,
    Int32,
    Int32,
  ) -> Unit
  fn sync_ime_geometry(Self, UInt32, Int32, @nb.Rect, Bool) -> Unit
  fn discard_ime(Self, UInt32) -> Unit
  fn set_cursor(Self, CursorKind) -> Unit
  fn set_drag_rects(Self, UInt32, Array[@nb.Rect]) -> Unit
}

///|
/// Narrow bidirectional clipboard port separated from outbound host sync so 4-target
/// headless tests can inject `MemoryClipboard` without native FFI.
pub(open) trait ClipboardPort {
  fn get_text(Self) -> String
  fn set_text(Self, String) -> Bool
}

///|
pub struct NoopHostOutbound {}

///|
pub fn NoopHostOutbound::new() -> NoopHostOutbound {
  NoopHostOutbound::{ }
}

///|
pub impl HostOutboundPort for NoopHostOutbound with fn sync_ime_model(
  _self,
  _active,
  _session_id,
  _confirmed_seq,
  _text,
  _sel_start,
  _sel_len,
  _marked_start,
  _marked_len,
) {
  ()
}

///|
pub impl HostOutboundPort for NoopHostOutbound with fn sync_ime_geometry(
  _self,
  _session_id,
  _caret_utf16,
  _rect,
  _invalidate_coords,
) {
  ()
}

///|
pub impl HostOutboundPort for NoopHostOutbound with fn discard_ime(
  _self,
  _session_id,
) {
  ()
}

///|
pub impl HostOutboundPort for NoopHostOutbound with fn set_cursor(
  _self,
  _cursor,
) {
  ()
}

///|
pub impl HostOutboundPort for NoopHostOutbound with fn set_drag_rects(
  _self,
  _metrics_gen,
  _rects,
) {
  ()
}

///|
pub struct NoopClipboard {}

///|
pub fn NoopClipboard::new() -> NoopClipboard {
  NoopClipboard::{ }
}

///|
pub impl ClipboardPort for NoopClipboard with fn get_text(_self) {
  ""
}

///|
pub impl ClipboardPort for NoopClipboard with fn set_text(_self, _text) {
  false
}

///|
/// Pure MoonBit in-memory clipboard for 4-target `core-check` tests & `--script` replay.
pub(all) struct MemoryClipboard {
  mut text : String
}

///|
pub fn MemoryClipboard::new(initial~ : String = "") -> MemoryClipboard {
  { text: initial, }
}

///|
pub impl ClipboardPort for MemoryClipboard with fn get_text(self) {
  self.text
}

///|
pub impl ClipboardPort for MemoryClipboard with fn set_text(self, text) {
  self.text = text
  true
}

///|
#derive(Eq, Debug)
pub(all) enum OutboundCall {
  SyncImeModel(Bool, UInt32, UInt64, String, Int32, Int32, Int32, Int32)
  SyncImeGeometry(UInt32, Int32, @nb.Rect, Bool)
  DiscardIme(UInt32)
  SetCursor(CursorKind)
  SetDragRects(UInt32, Array[@nb.Rect])
}

///|
/// Recording implementation of `HostOutboundPort` for 4-target deterministic assertions
/// (e.g. verifying `discard_ime_count == 0` during composition scroll and exact caret tracking).
pub struct RecordingHostOutbound {
  calls : Array[OutboundCall]
  mut model_sync_count : Int32
  mut geometry_sync_count : Int32
  mut discard_ime_count : Int32
  mut cursor_change_count : Int32
  mut last_cursor : CursorKind
  mut last_geom : (UInt32, Int32, @nb.Rect, Bool)?
}

///|
pub fn RecordingHostOutbound::new() -> RecordingHostOutbound {
  {
    calls: [],
    model_sync_count: 0,
    geometry_sync_count: 0,
    discard_ime_count: 0,
    cursor_change_count: 0,
    last_cursor: Arrow,
    last_geom: None,
  }
}

///|
pub fn RecordingHostOutbound::clear(self : RecordingHostOutbound) -> Unit {
  self.calls.clear()
  self.model_sync_count = 0
  self.geometry_sync_count = 0
  self.discard_ime_count = 0
  self.cursor_change_count = 0
}

///|
pub impl HostOutboundPort for RecordingHostOutbound with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.model_sync_count = self.model_sync_count + 1
  self.calls.push(
    SyncImeModel(
      active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start,
      marked_len,
    ),
  )
}

///|
pub impl HostOutboundPort for RecordingHostOutbound with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.geometry_sync_count = self.geometry_sync_count + 1
  self.last_geom = Some((session_id, caret_utf16, rect, invalidate_coords))
  self.calls.push(
    SyncImeGeometry(session_id, caret_utf16, rect, invalidate_coords),
  )
}

///|
pub impl HostOutboundPort for RecordingHostOutbound with fn discard_ime(
  self,
  session_id,
) {
  self.discard_ime_count = self.discard_ime_count + 1
  self.calls.push(DiscardIme(session_id))
}

///|
pub impl HostOutboundPort for RecordingHostOutbound with fn set_cursor(
  self,
  cursor,
) {
  self.cursor_change_count = self.cursor_change_count + 1
  self.last_cursor = cursor
  self.calls.push(SetCursor(cursor))
}

///|
pub impl HostOutboundPort for RecordingHostOutbound with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.calls.push(SetDragRects(metrics_gen, rects))
}
