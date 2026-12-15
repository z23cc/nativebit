///|
fn find_all(text : String, query : String) -> Array[Int32] {
  let positions = []
  guard !query.is_empty() else { return positions }
  let needle = query[:]
  for offset = 0 {
    match text[offset:].find(needle) {
      Some(relative) => {
        let start = offset + relative
        positions.push(start)
        continue start + query.length()
      }
      None => break
    }
  }
  positions
}

///|
fn State::match_index(self : State, offset : Int32) -> Int32 {
  let mut low = 0
  let mut high = self.matches.length()
  while low < high {
    let mid = low + (high - low) / 2
    if self.matches[mid] < offset {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
fn State::next_match(self : State, offset : Int32) -> Int32 {
  let index = self.match_index(offset)
  if index == self.matches.length() {
    self.matches[0]
  } else {
    self.matches[index]
  }
}

///|
fn State::select_range(self : State, start : Int32, finish : Int32) -> State {
  {
    ..self,
    reveal: self.reveal + 1UL,
    edit: {
      ..self.edit,
      anchor: start,
      focus: finish,
      affinity: Upstream,
      goal_x_pt: -1.0,
    },
  }
}

///|
fn State::find(self : State, forward~ : Bool) -> State {
  guard !self.edit.has_marked() && !self.matches.is_empty() else { return self }
  let (start, finish) = self.edit.selection_range()
  let hit = if forward {
    self.next_match(finish)
  } else {
    let index = self.match_index(start)
    self.matches[if index == 0 { self.matches.length() - 1 } else { index - 1 }]
  }
  self.select_range(hit, hit + self.query.committed_text().length())
}

///|
fn State::record_replacement(
  self : State,
  next : @engine.TextEditState,
) -> State {
  let op = @engine.EditOp::from_diff(
    Replace,
    self.source,
    (self.edit.anchor, self.edit.focus),
    next.text,
    (next.anchor, next.focus),
  )
  match op {
    Some(op) =>
      {
        ..self.with_edit(next),
        history: self.history.push(op),
        reveal: self.reveal + 1UL,
      }
    None => self.with_edit(next)
  }
}

///|
fn State::replace_current(self : State) -> State {
  guard !self.edit.has_marked() && !self.matches.is_empty() else { return self }
  let (start, finish) = self.edit.selection_range()
  let length = self.query.committed_text().length()
  let index = self.match_index(start)
  let at = if index < self.matches.length() &&
    self.matches[index] == start &&
    finish - start == length {
    start
  } else {
    self.next_match(finish)
  }
  let replacement = self.replacement.committed_text()
  let next = self.edit.apply_insert_text(
    at,
    length,
    replacement,
    multiline=true,
  )
  let changed = self.record_replacement(next)
  if changed.matches.is_empty() {
    changed
  } else {
    let start = changed.next_match(next.focus)
    changed.select_range(start, start + length)
  }
}

///|
fn State::replace_all(self : State) -> State {
  guard !self.edit.has_marked() && !self.matches.is_empty() else { return self }
  let query = self.query.committed_text()
  let replacement = self.replacement.committed_text()
  guard query != replacement else { return self }
  let result = StringBuilder()
  let mut cursor = 0
  for at in self.matches {
    result.write_view(self.source[cursor:at])
    result.write_string(replacement)
    cursor = at + query.length()
  }
  result.write_view(self.source[cursor:])
  let caret = self.matches[0] + replacement.length()
  let edit = @engine.TextEditState::new(text=result.to_string())
  self.record_replacement({ ..edit, anchor: caret, focus: caret, })
}
