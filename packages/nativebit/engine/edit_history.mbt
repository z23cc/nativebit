///|
/// Pure-value `EditOp` and `EditHistory` for controlled multiline editors
/// (`docs/phase3-spec.md` §3.1.1).
/// Strictly zero JSON, zero closures, zero generics; unreachable from `examples/web_preview.wasm`
/// (+0 B / +0 funcs).
pub let edit_history_max_entries : Int32 = 200

///|
pub let edit_history_max_total_cu : Int32 = 1_000_000

///|
#derive(Eq, Debug)
pub(all) enum EditOpKind {
  Insert
  Delete
  Replace
  Paste
  Cut
  ImeCommit
  AxSetValue
  ProgrammaticClear
}

///|
/// Single reversible UTF-16 text operation emitted at `Runtime::commit_text_edit` (after filter)
/// or directly by `base::UndoableEditField::apply_clear`.
#derive(Eq, Debug)
pub(all) struct EditOp {
  kind : EditOpKind
  start_u16 : Int32
  removed : String
  inserted : String
  sel_before : (Int32, Int32)
  sel_after : (Int32, Int32)
}

///|
pub fn EditOp::cost_cu(self : EditOp) -> Int32 {
  self.removed.length() + self.inserted.length()
}

///|
/// Construct an `EditOp` in O(|removed| + |inserted|) when the exact UTF-16 edit bounds
/// `(start_u16, old_end_u16, new_end_u16)` are known (avoids O(n) scanning on 1M-CU documents).
pub fn EditOp::from_bounds(
  kind : EditOpKind,
  prev_text : String,
  prev_sel : (Int32, Int32),
  next_text : String,
  next_sel : (Int32, Int32),
  start_u16 : Int32,
  old_end_u16 : Int32,
  new_end_u16 : Int32,
) -> EditOp? {
  let prev_len = prev_text.length()
  let next_len = next_text.length()
  let s = align_utf16_down(prev_text, clamp_i32(start_u16, 0, prev_len))
  let oe = align_utf16_up(prev_text, clamp_i32(old_end_u16, s, prev_len))
  let ne = align_utf16_up(next_text, clamp_i32(new_end_u16, s, next_len))
  let removed = utf16_slice(prev_text, s, oe)
  let inserted = utf16_slice(next_text, s, ne)
  if removed == inserted {
    return None
  }
  Some({
    kind,
    start_u16: s,
    removed,
    inserted,
    sel_before: prev_sel,
    sel_after: next_sel,
  })
}

///|
/// Fallback UTF-16 scalar-safe common-prefix / common-suffix diff used when a custom filter
/// altered `proposed.text`, on `ImeCommit` exit from `ime_base`, or on `AxSetValue`.
pub fn EditOp::from_diff(
  kind : EditOpKind,
  prev_text : String,
  prev_sel : (Int32, Int32),
  next_text : String,
  next_sel : (Int32, Int32),
) -> EditOp? {
  if prev_text == next_text {
    return None
  }
  let plen = prev_text.length()
  let nlen = next_text.length()
  let min_len = if plen < nlen { plen } else { nlen }
  let mut pref = 0
  while pref < min_len &&
        prev_text.code_unit_at(pref) == next_text.code_unit_at(pref) {
    pref = pref + 1
  }
  pref = align_utf16_down(prev_text, pref)
  pref = align_utf16_down(next_text, pref)
  let mut p_end = plen
  let mut n_end = nlen
  while p_end > pref &&
        n_end > pref &&
        prev_text.code_unit_at(p_end - 1) == next_text.code_unit_at(n_end - 1) {
    p_end = p_end - 1
    n_end = n_end - 1
  }
  p_end = align_utf16_up(prev_text, p_end)
  n_end = align_utf16_up(next_text, n_end)
  if p_end < pref {
    p_end = pref
  }
  if n_end < pref {
    n_end = pref
  }
  let removed = utf16_slice(prev_text, pref, p_end)
  let inserted = utf16_slice(next_text, pref, n_end)
  if removed == inserted {
    return None
  }
  Some({
    kind,
    start_u16: pref,
    removed,
    inserted,
    sel_before: prev_sel,
    sel_after: next_sel,
  })
}

///|
fn str_contains_newline(s : String) -> Bool {
  for i = 0; i < s.length(); i = i + 1 {
    if s.code_unit_at(i).to_int() == 0x0A {
      return true
    }
  }
  false
}

///|
fn is_inline_ws_cu(cu : Int32) -> Bool {
  cu == 0x20 || cu == 0x09 || cu == 0x3000
}

///|
fn try_coalesce_ops(prev : EditOp, cur : EditOp) -> EditOp? {
  if prev.kind != cur.kind {
    return None
  }
  // Never coalesce across selection/caret moves (`prev.sel_after == cur.sel_before`).
  if prev.sel_after != cur.sel_before {
    return None
  }
  match prev.kind {
    Insert => {
      if prev.removed.length() != 0 || cur.removed.length() != 0 {
        return None
      }
      if cur.start_u16 != prev.start_u16 + prev.inserted.length() {
        return None
      }
      if prev.inserted.length() == 0 || cur.inserted.length() == 0 {
        return None
      }
      if str_contains_newline(prev.inserted) ||
        str_contains_newline(cur.inserted) {
        return None
      }
      // Break coalescing across whitespace -> non-whitespace word boundary.
      let prev_last = prev.inserted
        .code_unit_at(prev.inserted.length() - 1)
        .to_int()
      let cur_first = cur.inserted.code_unit_at(0).to_int()
      if is_inline_ws_cu(prev_last) && !is_inline_ws_cu(cur_first) {
        return None
      }
      if prev.inserted.length() + cur.inserted.length() >
        edit_history_max_total_cu {
        return None
      }
      Some({
        kind: Insert,
        start_u16: prev.start_u16,
        removed: "",
        inserted: prev.inserted + cur.inserted,
        sel_before: prev.sel_before,
        sel_after: cur.sel_after,
      })
    }
    Delete => {
      if prev.inserted.length() != 0 || cur.inserted.length() != 0 {
        return None
      }
      if prev.removed.length() == 0 || cur.removed.length() == 0 {
        return None
      }
      if str_contains_newline(prev.removed) || str_contains_newline(cur.removed) {
        return None
      }
      if prev.removed.length() + cur.removed.length() >
        edit_history_max_total_cu {
        return None
      }
      if cur.start_u16 + cur.removed.length() == prev.start_u16 {
        // Adjacent backward delete (Backspace chain)
        let prev_first = prev.removed.code_unit_at(0).to_int()
        let cur_last = cur.removed
          .code_unit_at(cur.removed.length() - 1)
          .to_int()
        if is_inline_ws_cu(prev_first) && !is_inline_ws_cu(cur_last) {
          return None
        }
        Some({
          kind: Delete,
          start_u16: cur.start_u16,
          removed: cur.removed + prev.removed,
          inserted: "",
          sel_before: prev.sel_before,
          sel_after: cur.sel_after,
        })
      } else if cur.start_u16 == prev.start_u16 {
        // Adjacent forward delete (Delete-forward chain)
        let prev_last = prev.removed
          .code_unit_at(prev.removed.length() - 1)
          .to_int()
        let cur_first = cur.removed.code_unit_at(0).to_int()
        if is_inline_ws_cu(prev_last) && !is_inline_ws_cu(cur_first) {
          return None
        }
        Some({
          kind: Delete,
          start_u16: prev.start_u16,
          removed: prev.removed + cur.removed,
          inserted: "",
          sel_before: prev.sel_before,
          sel_after: cur.sel_after,
        })
      } else {
        None
      }
    }
    // Paste, Cut, Replace, ImeCommit, AxSetValue, ProgrammaticClear NEVER coalesce.
    _ => None
  }
}

///|
/// Pure-value bounded undo/redo history stack (max 200 entries, max 1M UTF-16 code units).
/// Enforces precondition text matching on every Undo/Redo (clearing safely on mismatch) and
/// strict no-op during active IME composition.
#derive(Eq, Debug)
pub struct EditHistory {
  priv undo_stack : Array[EditOp]
  priv redo_stack : Array[EditOp]
  priv total_cu : Int32
  priv checkpoint_depth : Int32
}

///|
pub fn EditHistory::empty() -> EditHistory {
  { undo_stack: [], redo_stack: [], total_cu: 0, checkpoint_depth: -1, }
}

///|
/// Keep subsequent typing separate from the most recent saved edit.
/// Undo and redo may return to this boundary without losing either stack.
pub fn EditHistory::checkpoint(self : EditHistory) -> EditHistory {
  { ..self, checkpoint_depth: self.undo_stack.length(), }
}

///|
pub fn EditHistory::can_undo(self : EditHistory) -> Bool {
  !self.undo_stack.is_empty()
}

///|
pub fn EditHistory::can_redo(self : EditHistory) -> Bool {
  !self.redo_stack.is_empty()
}

///|
pub fn EditHistory::undo_len(self : EditHistory) -> Int32 {
  self.undo_stack.length()
}

///|
pub fn EditHistory::redo_len(self : EditHistory) -> Int32 {
  self.redo_stack.length()
}

///|
pub fn EditHistory::total_cu(self : EditHistory) -> Int32 {
  self.total_cu
}

///|
pub fn EditHistory::clear(_self : EditHistory) -> EditHistory {
  EditHistory::empty()
}

///|
pub fn EditHistory::push(self : EditHistory, op : EditOp) -> EditHistory {
  if op.removed == op.inserted {
    return self
  }
  let op_cu = op.cost_cu()
  if op_cu > edit_history_max_total_cu {
    // Single entry exceeding 1M UTF-16 code units clears history per §3.1.1.
    return EditHistory::empty()
  }
  let next_undo = self.undo_stack.copy()
  // Any new edit clears the redo stack; recompute total_cu from remaining undo_stack.
  let mut cu : Int32 = 0
  for u in next_undo {
    cu = cu + u.cost_cu()
  }
  if !next_undo.is_empty() && next_undo.length() != self.checkpoint_depth {
    let last_idx = next_undo.length() - 1
    let prev = next_undo[last_idx]
    match try_coalesce_ops(prev, op) {
      Some(merged) => {
        cu = cu - prev.cost_cu() + merged.cost_cu()
        next_undo[last_idx] = merged
      }
      None => {
        next_undo.push(op)
        cu = cu + op_cu
      }
    }
  } else {
    next_undo.push(op)
    cu = cu + op_cu
  }
  // Evict oldest entries until both entry-count (<=200) and total-CU (<=1M) caps hold.
  let mut drop_n = 0
  while next_undo.length() - drop_n > edit_history_max_entries ||
        (cu > edit_history_max_total_cu && drop_n < next_undo.length()) {
    cu = cu - next_undo[drop_n].cost_cu()
    drop_n = drop_n + 1
  }
  // A new edit discards a checkpoint in the redo stack. Eviction shifts older depths.
  let checkpoint_depth = if self.checkpoint_depth > self.undo_stack.length() {
    -1
  } else {
    (self.checkpoint_depth - drop_n).max(-1)
  }
  if drop_n > 0 {
    let trimmed : Array[EditOp] = Array(capacity=next_undo.length() - drop_n)
    for i = drop_n; i < next_undo.length(); i = i + 1 {
      trimmed.push(next_undo[i])
    }
    { undo_stack: trimmed, redo_stack: [], total_cu: cu, checkpoint_depth, }
  } else {
    { undo_stack: next_undo, redo_stack: [], total_cu: cu, checkpoint_depth, }
  }
}

///|
fn is_valid_utf16_edit_range(
  text : String,
  start : Int32,
  expected_len : Int32,
) -> Bool {
  let tlen = text.length()
  if start < 0 ||
    expected_len < 0 ||
    start > tlen ||
    expected_len > tlen - start {
    return false
  }
  let end = start + expected_len
  align_utf16_down(text, start) == start && align_utf16_down(text, end) == end
}

///|
pub fn EditHistory::undo(
  self : EditHistory,
  current : TextEditState,
) -> (TextEditState, EditHistory, Bool) {
  let cur = current.normalized()
  if cur.has_marked() || self.undo_stack.is_empty() {
    return (cur, self, false)
  }
  let next_undo = self.undo_stack.copy()
  let op = next_undo.pop().unwrap()
  let ins_len = op.inserted.length()
  if !is_valid_utf16_edit_range(cur.text, op.start_u16, ins_len) ||
    utf16_slice(cur.text, op.start_u16, op.start_u16 + ins_len) != op.inserted {
    // Precondition mismatch (external mutation bypassed EditOp or broke scalar alignment):
    // clear history safely without widening into adjacent surrogate pairs!
    return (cur, EditHistory::empty(), false)
  }
  let new_text = replace_utf16_range(
    cur.text,
    op.start_u16,
    op.start_u16 + ins_len,
    op.removed,
  )
  let next_state = TextEditState::{
    text: new_text,
    anchor: op.sel_before.0,
    focus: op.sel_before.1,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }.normalized()
  let next_redo = self.redo_stack.copy()
  next_redo.push(op)
  (next_state, { ..self, undo_stack: next_undo, redo_stack: next_redo, }, true)
}

///|
pub fn EditHistory::redo(
  self : EditHistory,
  current : TextEditState,
) -> (TextEditState, EditHistory, Bool) {
  let cur = current.normalized()
  if cur.has_marked() || self.redo_stack.is_empty() {
    return (cur, self, false)
  }
  let next_redo = self.redo_stack.copy()
  let op = next_redo.pop().unwrap()
  let rem_len = op.removed.length()
  if !is_valid_utf16_edit_range(cur.text, op.start_u16, rem_len) ||
    utf16_slice(cur.text, op.start_u16, op.start_u16 + rem_len) != op.removed {
    // Precondition mismatch: clear history safely!
    return (cur, EditHistory::empty(), false)
  }
  let new_text = replace_utf16_range(
    cur.text,
    op.start_u16,
    op.start_u16 + rem_len,
    op.inserted,
  )
  let next_state = TextEditState::{
    text: new_text,
    anchor: op.sel_after.0,
    focus: op.sel_after.1,
    goal_x_pt: -1.0,
    affinity: Downstream,
    marked_start: -1,
    marked_len: 0,
    marked_clauses: [],
  }.normalized()
  let next_undo = self.undo_stack.copy()
  next_undo.push(op)
  (next_state, { ..self, undo_stack: next_undo, redo_stack: next_redo, }, true)
}
