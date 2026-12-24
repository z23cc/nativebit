///|
priv struct FieldHistory {
  mut stack : @engine.EditHistory
  mut composition : @engine.TextEditState?
  mut time : UInt64
  mut paste : Bool
}

///|
fn FieldHistory::new() -> FieldHistory {
  {
    stack: @engine.EditHistory::empty(),
    composition: None,
    time: 0UL,
    paste: false,
  }
}

///|
pub fn TextBuffer::keep_history(self : TextBuffer) -> Unit {
  if self.history is None {
    self.history = Some(FieldHistory::new())
  }
}

///|
fn FieldHistory::record(
  self : FieldHistory,
  prev : @engine.TextEditState,
  next : @engine.TextEditState,
) -> Unit {
  if next.has_marked() {
    if !prev.has_marked() {
      self.composition = Some(prev)
    }
    return
  }
  let before = self.composition.unwrap_or(prev)
  self.composition = None
  if before.text == next.text {
    self.stack = self.stack.checkpoint()
    return
  }
  let kind : @engine.EditOpKind = if prev.has_marked() {
    ImeCommit
  } else if self.paste {
    Paste
  } else {
    Insert
  }
  if @engine.EditOp::from_diff(
      kind,
      before.text,
      (before.anchor, before.focus),
      next.text,
      (next.anchor, next.focus),
    )
    is Some(op) {
    self.stack = self.stack.push_field(op)
  }
}

///|
fn TextBuffer::restore(self : TextBuffer, redo : Bool) -> Bool {
  guard self.history is Some(h) && !self.is_composing() else { return false }
  let (st, stack, ok) = if redo {
    h.stack.redo(self.state)
  } else {
    h.stack.undo(self.state)
  }
  h.stack = stack.checkpoint()
  if ok {
    self.history = None
    self.install(st) |> ignore
    self.history = Some(h)
  }
  ok
}

///|
pub fn TextBuffer::can_undo(self : TextBuffer) -> Bool {
  self.display() |> ignore
  self.history is Some(h) && !self.is_composing() && h.stack.can_undo()
}

///|
pub fn TextBuffer::can_redo(self : TextBuffer) -> Bool {
  self.display() |> ignore
  self.history is Some(h) && !self.is_composing() && h.stack.can_redo()
}

///|
pub fn TextBuffer::undo(self : TextBuffer) -> Bool {
  self.restore(false)
}

///|
pub fn TextBuffer::redo(self : TextBuffer) -> Bool {
  self.restore(true)
}
