///|
/// Controlled multiline/single-line text field owning a pure-value `@engine.EditHistory`
/// alongside `@base.EditField` (`docs/phase3-spec.md` §3.1.1).
///
/// D3 JSON persistence contract:
/// - `ToJson` serializes ONLY `committed_text()` (never persists the undo/redo stack or live IME marked text).
/// - `FromJson` initializes a fresh `UndoableEditField` with an empty `EditHistory`.
/// - Any external text override bypassing `EditOp` MUST call `apply_external_override` to clear history.
#derive(Eq, Debug)
pub(all) struct UndoableEditField {
  edit : EditField
  history : @engine.EditHistory
}

///|
pub fn UndoableEditField::new(text~ : String = "") -> UndoableEditField {
  { edit: EditField::new(text~), history: @engine.EditHistory::empty(), }
}

///|
pub fn UndoableEditField::committed_text(self : UndoableEditField) -> String {
  self.edit.committed_text()
}

///|
pub fn UndoableEditField::has_marked(self : UndoableEditField) -> Bool {
  self.edit.has_marked()
}

///|
pub fn UndoableEditField::can_undo(self : UndoableEditField) -> Bool {
  !self.edit.has_marked() && self.history.can_undo()
}

///|
pub fn UndoableEditField::can_redo(self : UndoableEditField) -> Bool {
  !self.edit.has_marked() && self.history.can_redo()
}

///|
/// Apply a non-history-producing state update (caret/selection move or live IME composition).
pub fn UndoableEditField::apply_edit(
  self : UndoableEditField,
  next : @engine.TextEditState,
) -> UndoableEditField {
  { ..self, edit: EditField::from_state(next), }
}

///|
/// Apply an authoritative post-filter edit emitted by `on_edit_op` and record `op` in `history`.
pub fn UndoableEditField::apply_edit_op(
  self : UndoableEditField,
  next : @engine.TextEditState,
  op : @engine.EditOp,
) -> UndoableEditField {
  { edit: EditField::from_state(next), history: self.history.push(op), }
}

///|
/// Programmatic text replacement bypassing `EditOp`: explicitly clears `history` so Undo can
/// never operate on a stale baseline (`docs/phase3-spec.md` §3.1.1).
pub fn UndoableEditField::apply_external_override(
  self : UndoableEditField,
  next_text : String,
) -> UndoableEditField {
  let _ = self
  UndoableEditField::new(text=next_text)
}

///|
/// Controlled Clear button action: strict no-op during active IME composition or when empty;
/// otherwise clears text and records a `ProgrammaticClear` `EditOp` directly in `history`.
pub fn UndoableEditField::apply_clear(
  self : UndoableEditField,
) -> UndoableEditField {
  if self.edit.has_marked() {
    return self
  }
  let cur = self.edit.edit.normalized()
  if cur.text.length() == 0 {
    return self
  }
  let cleared = @engine.TextEditState::new()
  let op : @engine.EditOp = {
    kind: ProgrammaticClear,
    start_u16: 0,
    removed: cur.text,
    inserted: "",
    sel_before: (cur.anchor, cur.focus),
    sel_after: (0, 0),
  }
  { edit: EditField::from_state(cleared), history: self.history.push(op), }
}

///|
/// Undo one reversible edit step. Strict no-op during active IME composition; clears history
/// safely if text precondition mismatches.
pub fn UndoableEditField::undo(
  self : UndoableEditField,
) -> (UndoableEditField, Bool) {
  let (next_state, next_hist, did_undo) = self.history.undo(self.edit.edit)
  ({ edit: EditField::from_state(next_state), history: next_hist, }, did_undo)
}

///|
/// Redo one reversible edit step. Strict no-op during active IME composition; clears history
/// safely if text precondition mismatches.
pub fn UndoableEditField::redo(
  self : UndoableEditField,
) -> (UndoableEditField, Bool) {
  let (next_state, next_hist, did_redo) = self.history.redo(self.edit.edit)
  ({ edit: EditField::from_state(next_state), history: next_hist, }, did_redo)
}

///|
/// Canonical persisted representation: committed text only, caret at end, empty history stack.
pub fn UndoableEditField::normalize_for_persist(
  self : UndoableEditField,
) -> UndoableEditField {
  UndoableEditField::new(text=self.edit.committed_text())
}

///|
pub impl ToJson for UndoableEditField with fn to_json(self) {
  Json::string(self.edit.committed_text())
}

///|
pub impl @json.FromJson for UndoableEditField with fn from_json(json, path) {
  let s : String = @json.from_json(json, path~)
  UndoableEditField::new(text=s)
}
