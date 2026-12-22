///|
/// The one cursor record of a tracked list (rule D). `raw` holds the last write as written; the
/// row it names is read through `normalize_list_cursor`, and nothing writes the normalized value
/// back. `reveal` asks for that row to be scrolled into view at the next reveal point.
priv struct CursorRec {
  list : VirtualListHandle
  mut raw : Signal[Int32]
  mut reveal : Bool
  /// The raw value the driver last wrote or saw, so the watch on a caller's signal only asks for
  /// a reveal on a write the driver did not make itself.
  mut seen : Int32
  /// The scope of the watch on a caller's `raw`; replaced, with its subscription, when the
  /// caller hands over another signal.
  mut watch : Scope?
}

///|
/// The cursor row `raw` names in a list of `total` rows: `-1` for none, otherwise `raw` held
/// inside `[-1, total)`.
pub fn normalize_list_cursor(raw : Int32, total : Int32) -> Int32 {
  if total <= 0 {
    -1
  } else {
    raw.clamp(min=-1, max=total - 1)
  }
}

///|
fn CursorRec::row(self : CursorRec) -> Int32 {
  normalize_list_cursor(self.raw.get(), self.list.total_rows())
}

///|
/// The record of `list` itself: `None` once the list is gone or another list holds its key.
fn SceneDriver::cursor_rec(
  self : SceneDriver,
  list : VirtualListHandle,
) -> CursorRec? {
  match self.cursors.get(pack_id(list.id())) {
    Some(rec) if physical_equal(rec.list, list) => Some(rec)
    _ => None
  }
}

///|
/// The only write: the last one wins, and a write of no row (`-1`) drops any reveal still
/// waiting.
fn write_cursor(rec : CursorRec, row : Int32) -> Unit {
  rec.seen = row
  rec.reveal = row >= 0
  rec.raw.set_if_changed(row) |> ignore
}

///|
/// Scrolls each waiting cursor row into view once the write gate is open and its list has a
/// height, reading the row as it is now. Whether any list scrolled. Runs as `settle` step 3.2 and
/// in `begin_frame` after the first layout.
fn SceneDriver::apply_reveals(self : SceneDriver) -> Bool {
  if self.graph.is_write_gate_closed() {
    return false
  }
  let mut moved = false
  for list in self.lists {
    guard self.cursor_rec(list) is Some(rec) && rec.reveal else { continue }
    guard self.scene.abs_rect(list.id()) is Some(r) && r.h > 0.0 else {
      continue
    }
    rec.reveal = false
    let row = self.graph.untrack(() => rec.row())
    if row >= 0 && list.reveal_row(row) {
      moved = true
    }
  }
  moved
}

///|
/// Whether a reveal is waiting on a list that already has a height, so a frame would carry it
/// out (`needs_frame`). A list still without one waits for the frame that lays it out, rather
/// than asking for frames that cannot reveal anything.
fn SceneDriver::reveal_due(self : SceneDriver) -> Bool {
  for _, rec in self.cursors {
    if rec.reveal && self.scene.abs_rect(rec.list.id()) is Some(r) && r.h > 0.0 {
      return true
    }
  }
  false
}

///|
/// The cursor row of `list`, `-1` when there is none. Read inside an effect, it follows the
/// cursor.
pub fn SceneDriver::list_cursor(
  self : SceneDriver,
  list : VirtualListHandle,
) -> Int32 {
  match self.cursor_rec(list) {
    Some(rec) => rec.row()
    None => -1
  }
}

///|
/// Puts the cursor of `list` on `row` and asks for it to be revealed at the next settle or frame;
/// `-1` clears the cursor and cancels a waiting reveal. A list not yet tracked is tracked first.
/// Called from application code, the row is revealed when the outermost `invoke_app` settles.
pub fn SceneDriver::set_list_cursor(
  self : SceneDriver,
  list : VirtualListHandle,
  row : Int32,
) -> Unit {
  self.track_virtual_list(list)
  guard self.cursor_rec(list) is Some(rec) else { return }
  write_cursor(rec, row)
}
