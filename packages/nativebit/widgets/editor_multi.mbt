///|
/// Activate with the first multi-selection. Single-cursor clients do not
/// need to link the edit fan-out or track a parallel undo stack.
priv struct MultiHooks {
  mirror : (CodeEditor, @engine.EditOp) -> Bool
  push : (CodeEditor, @engine.EditOp) -> Unit
}

///|
priv struct MultiStep {
  depth : Int32
  before : Array[(Int32, Int32)]
  after : Array[(Int32, Int32)]
}

///|
/// Sort and merge in source order, then move the merged primary back to the front.
/// A caret on a selection boundary belongs to that selection, but adjacent
/// nonempty ranges are distinct replacements.
fn editor_ranges(
  text : String,
  input : Array[(Int32, Int32)],
) -> Array[(Int32, Int32)] {
  let sorted = input.map(pair => {
    let (a, b) = pair
    if a == b {
      let p = @engine.align_utf16_down(text, a)
      (p, p)
    } else {
      @engine.align_utf16_range_outward(text, a.min(b), a.max(b))
    }
  })
  let primary = sorted[0]
  sorted.sort()
  let merged : Array[(Int32, Int32)] = []
  let mut index = 0
  for range in sorted {
    let (a, b) = range
    let last = merged.length() - 1
    if last >= 0 &&
      (
        a < merged[last].1 ||
        (a == merged[last].1 && (a == b || merged[last].0 == a))
      ) {
      merged[last] = (merged[last].0, b.max(merged[last].1))
    } else {
      merged.push((a, b))
    }
    if (a, b) == primary {
      index = merged.length() - 1
    }
  }
  if index > 0 {
    let first = merged.remove(index)
    merged.insert(0, first)
  }
  merged
}

///|
/// A move has no EditOp. Forget secondary ranges once the new primary settles
/// so moving back later cannot silently reactivate them.
fn CodeEditor::watch_primary(self : CodeEditor, scope : @signal.Scope) -> Unit {
  scope.effect(() => {
    let ranges = self.multi.get()
    if !ranges.is_empty() {
      self.doc.display() |> ignore
      if !self.doc.is_composing() &&
        (self.doc.selection() != ranges[0] || !self.in_sync()) {
        self.keep_ranges([])
      }
    }
  })
}

///|
/// The active UTF-16 ranges, primary first and then in source order. A normal
/// caret move or a document reload invalidates the previous secondary ranges.
pub fn CodeEditor::selections(self : CodeEditor) -> Array[(Int32, Int32)] {
  self.doc.display() |> ignore
  let ranges = self.multi.get()
  let primary = self.doc.selection()
  if !ranges.is_empty() &&
    ranges[0] == primary &&
    self.in_sync() &&
    !self.doc.is_composing() {
    ranges.copy()
  } else {
    [primary]
  }
}

///|
fn CodeEditor::keep_ranges(
  self : CodeEditor,
  ranges : Array[(Int32, Int32)],
) -> Unit {
  self.multi.set_if_changed(if ranges.length() > 1 { ranges } else { [] })
  |> ignore
}

///|
/// Installs a primary range and optional secondary ranges. Endpoints are
/// clamped to the document, nonempty ranges expand to scalar boundaries and
/// carets snap down. Overlapping ranges are merged.
pub fn CodeEditor::set_selections(
  self : CodeEditor,
  selections : Array[(Int32, Int32)],
) -> Bool {
  guard !selections.is_empty() &&
    !self.is_composing() &&
    !self.driver.graph().is_write_gate_closed() else {
    return false
  }
  let ranges = editor_ranges(self.doc.text(), selections)
  guard ranges != self.selections() else { return false }
  let (a, b) = ranges[0]
  guard self.select_range(a, b) else { return false }
  if ranges.length() > 1 && self.multi_hooks is None {
    self.multi_hooks = Some({
      mirror: CodeEditor::mirror_edit,
      push: (editor, op) => editor.push_edit(op),
    })
    self.watch_primary(self.scope)
  }
  self.keep_ranges(ranges)
  true
}

///|
/// Adds a UTF-16 range or caret, keeping the primary selection.
pub fn CodeEditor::add_selection(
  self : CodeEditor,
  start : Int32,
  end : Int32,
) -> Bool {
  let ranges = self.selections()
  ranges.push((start, end))
  self.set_selections(ranges)
}

///|
/// Leaves only the primary selection.
pub fn CodeEditor::clear_secondary_selections(self : CodeEditor) -> Bool {
  guard !self.is_composing() && !self.driver.graph().is_write_gate_closed() else {
    return false
  }
  self.multi.set_if_changed([])
}

///|
/// Selects the word under a caret, or adds and reveals the next unselected
/// literal occurrence of the primary selection, wrapping once.
pub fn CodeEditor::select_next_occurrence(self : CodeEditor) -> Bool {
  guard !self.is_composing() else { return false }
  let text = self.doc.text()
  let ranges = self.selections()
  let (a, b) = ranges[0]
  if a == b {
    ranges[0] = @engine.word_range_at(text, a)
    return self.set_selections(ranges)
  }
  let needle = text[a:b]
  ranges.sort()
  // Search each gap once, starting immediately after the primary.
  let count = ranges.length()
  let first = ranges.search((a, b)).unwrap() + 1
  for i in 0..<(count + 1) {
    let gap = (first + i) % (count + 1)
    let start = if gap == 0 { 0 } else { ranges[gap - 1].1 }
    let end = if gap == count { text.length() } else { ranges[gap].0 }
    if text[start:end].find(needle) is Some(offset) {
      let at = start + offset
      ranges.insert(0, (at, at + needle.length()))
      return self.set_selections(ranges)
    }
  }
  false
}

///|
/// Replaces all active ranges by the same text as one undoable edit.
pub fn CodeEditor::replace_selections(self : CodeEditor, text : String) -> Bool {
  guard !self.is_composing() && !self.driver.graph().is_write_gate_closed() else {
    return false
  }
  self.resync() |> ignore
  let ranges = self.selections()
  self.apply_ranges(ranges, ranges, text)
}

///|
/// Build the composite edit from the last committed source. In record() the
/// field already shows the primary edit, so show() would discard its history.
fn CodeEditor::apply_ranges(
  self : CodeEditor,
  before : Array[(Int32, Int32)],
  targets : Array[(Int32, Int32)],
  insert : String,
  preserve~ : Bool = false,
  hits? : Array[FindHit],
  select~ : Bool = false,
) -> Bool {
  let source = self.known
  let sorted = targets.copy()
  sorted.sort()
  let out = StringBuilder()
  let after : Array[(Int32, Int32)] = []
  let mut offset = 0
  let mut delta = 0
  let inserts = sorted.mapi((i, _) => {
    match hits {
      Some(h) => h[i].expand(insert)
      None => insert
    }
  })
  for i, range in sorted {
    let insert = inserts[i]
    let (a, b) = range
    out.write_view(source[offset:a])
    out.write_string(insert)
    let caret = a + delta + insert.length()
    if (a, b) == targets[0] {
      after.insert(0, (caret, caret))
    } else {
      after.push((caret, caret))
    }
    delta += insert.length() - (b - a)
    offset = b
  }
  out.write_view(source[offset:])
  let text = out.to_string()
  let carets = if hits is Some(_) {
    [after[0]]
  } else if select {
    [(targets[0].0, after[0].1)]
  } else if preserve {
    // Map original endpoints through the ordered indentation edits.
    let ordered = before.copy()
    ordered.sort()
    let mut index = 0
    let mut shift = 0
    fn project(pos : Int32) -> Int32 {
      while index < sorted.length() && sorted[index].0 <= pos {
        let (a, b) = sorted[index]
        if b > pos {
          return a + shift
        }
        shift += insert.length() - (b - a)
        index += 1
      }
      pos + shift
    }
    let mapped = []
    for pair in ordered {
      let start = project(pair.0)
      let stop = project(pair.1)
      if pair == before[0] {
        mapped.insert(0, (start, stop))
      } else {
        mapped.push((start, stop))
      }
    }
    editor_ranges(text, mapped)
  } else {
    editor_ranges(text, after)
  }
  let changes : Array[@engine.EditOp] = []
  for i, (a, b) in sorted {
    let insert = inserts[i]
    if source[a:b] != insert[:] {
      changes.push({
        kind: Replace,
        start_u16: a,
        removed: source[a:b].to_owned(),
        inserted: insert,
        sel_before: before[0],
        sel_after: carets[0],
      })
    }
  }
  if changes.is_empty() && (hits is Some(_) || carets == before) {
    return false
  }
  let next = @engine.TextEditState::new(text~)
  let state = { ..next, anchor: carets[0].0, focus: carets[0].1, }
  guard self.driver.set_edit_state(self.doc, state) || self.doc.state() == state else {
    return false
  }
  self.driver.reveal_selection(self.doc) |> ignore
  self.keep_ranges(carets)
  if changes.get(0) is Some(op) {
    self.push_edit(op, before~, after=carets, group=changes)
  }
  true
}

///|
/// A composition diff can trim common text or slide across repeated scalars.
/// Recover the full insertion from the original selection and its two flanks.
fn CodeEditor::mirror_edit(self : CodeEditor, op : @engine.EditOp) -> Bool {
  let ranges = self.multi.peek()
  let (anchor, focus) = op.sel_before
  let (a, b) = (anchor.min(focus), anchor.max(focus))
  guard !ranges.is_empty() &&
    ranges[0] == (a, b) &&
    !(op.kind is (AxSetValue | ProgrammaticClear)) else {
    return false
  }
  let text = self.known
  let now = self.doc.text()
  if a == b && op.kind == Delete && op.inserted.is_empty() {
    let backward = op.start_u16 < a
    guard (if backward {
      op.start_u16 + op.removed.length() == a
    } else {
      op.start_u16 == a
    }) else {
      return false
    }
    let targets = ranges.map(pair => {
      let (left, right) = pair
      if left != right {
        pair
      } else if backward {
        (@engine.prev_code_point(text, left), right)
      } else {
        (left, @engine.next_code_point(text, right))
      }
    })
    targets[0] = (op.start_u16, op.start_u16 + op.removed.length())
    return self.apply_ranges(ranges, editor_ranges(text, targets), "")
  }
  let end = b + now.length() - text.length()
  guard end >= a &&
    now.get_view(start=a, end~) is Some(insert) &&
    text[:a] == now[:a] &&
    text[b:] == now[end:] else {
    return false
  }
  self.apply_ranges(ranges, ranges, insert.to_owned())
}

///|
/// Keep only the secondary selection snapshots alongside the engine history.
/// A push truncates the redo branch and may evict old entries. At capacity,
/// an unchanged depth can mean either coalescing or eviction.
fn CodeEditor::push_edit(
  self : CodeEditor,
  op : @engine.EditOp,
  before~ : Array[(Int32, Int32)] = [],
  after~ : Array[(Int32, Int32)] = [],
  group? : Array[@engine.EditOp],
) -> Unit {
  if self.moved is Some(f) {
    f(group.unwrap_or([op]), false)
  }
  let history = if group is Some(edits) {
    self.history.push_group(edits)
  } else {
    self.history.push(op)
  }
  let depth = history.undo_len()
  if !self.steps.is_empty() {
    let old = self.history.undo_len()
    let mut dropped = old + 1 - depth
    if dropped > 0 && depth > 0 && op.kind is (Insert | Delete) {
      if !self.history.can_redo() &&
        history.total_cu() == self.history.total_cu() + op.cost_cu() {
        dropped = 0
      } else {
        let (previous, _, _) = history.undo(self.doc.state())
        if previous.text != self.known {
          dropped -= 1
        }
      }
    }
    self.steps = self.steps.filter_map(step => {
      if step.depth > dropped && step.depth <= old {
        Some({ ..step, depth: step.depth - dropped, })
      } else {
        None
      }
    })
  }
  if depth > 0 && before.length() > 1 {
    self.steps.push({ depth, before, after, })
  }
  self.known = self.doc.text()
  self.set_history(history)
}

///|
fn CodeEditor::restore_ranges(
  self : CodeEditor,
  depth : Int32,
  undo : Bool,
) -> Unit {
  for step in self.steps {
    if step.depth == depth {
      self.keep_ranges(if undo { step.before } else { step.after })
      break
    }
  }
}

///|
/// Colours the scalar beside a secondary caret, or the preceding scalar at the
/// end of the document.
fn CodeEditor::secondary_spans(self : CodeEditor) -> Array[@engine.TextRun] {
  guard !self.multi.get().is_empty() else { return [] }
  let ranges = self.selections()
  let text = self.doc.text()
  let spans : Array[@engine.TextRun] = []
  let color = @nb.Color::rgb(203, 166, 247)
  for i in 1..<ranges.length() {
    let (a, b) = ranges[i]
    let (start, end) = if a != b {
      (a, b)
    } else if a == text.length() {
      (@engine.prev_code_point(text, a), b)
    } else {
      (a, @engine.next_code_point(text, b))
    }
    if start < end &&
      (spans.is_empty() || spans[spans.length() - 1].end <= start) {
      spans.push(@engine.TextRun::colored(start, end, color))
    }
  }
  spans
}

///|
fn CodeEditor::copy_ranges(self : CodeEditor) -> String? {
  let ranges = self.selections()
  guard ranges.length() > 1 else { return None }
  ranges.sort()
  let text = self.text()
  let pieces = ranges.filter_map(pair => {
    if pair.0 == pair.1 {
      None
    } else {
      Some(text[pair.0:pair.1].to_owned())
    }
  })
  Some(pieces.join("\n"))
}

///|
fn CodeEditor::repeat_selection(
  self : CodeEditor,
  pair : (Int32, Int32),
) -> Unit {
  let ranges = self.multi.peek()
  if ranges.get(0) == Some(pair) && self.in_sync() {
    self.apply_ranges(ranges, ranges, self.known[pair.0:pair.1].to_owned())
    |> ignore
  }
}

///|
fn CodeEditor::multi_command(self : CodeEditor, sel : UInt32) -> Bool {
  let ranges = self.selections()
  guard ranges.length() > 1 else { return false }
  let source = self.known
  if sel == @engine.sel_insert_tab || sel == @engine.sel_insert_backtab {
    let dedent = sel == @engine.sel_insert_backtab
    if !dedent && ranges.all(pair => pair.0 == pair.1) {
      self.apply_ranges(ranges, ranges, "\t") |> ignore
      return true
    }
    let targets : Array[(Int32, Int32)] = []
    let ordered = ranges.copy()
    ordered.sort()
    let mut i = 0
    let mut start = 0
    for (a, b) in ordered {
      while i < b || i <= a {
        if i == a || (i > a && i == start) {
          if targets.is_empty() || targets[targets.length() - 1].0 != start {
            let mut stop = start
            if dedent {
              if source.get(start) == Some(0x09) {
                stop += 1
              } else {
                while stop - start < 2 && source.get(stop) == Some(0x20) {
                  stop += 1
                }
              }
            }
            if !dedent || start != stop {
              targets.push((start, stop))
            }
          }
        }
        if source.get(i) == Some(0x0a) {
          start = i + 1
        }
        i += 1
      }
    }
    if !targets.is_empty() {
      self.apply_ranges(
        ranges,
        targets,
        if dedent {
          ""
        } else {
          "\t"
        },
        preserve=true,
      )
      |> ignore
    }
    return true
  }
  // Resolve the deletion bounds with movement selectors. Constructing one
  // intermediate document per caret makes a bulk deletion quadratic.
  let movement = if sel == @engine.sel_delete_backward {
    @engine.sel_move_left
  } else if sel == @engine.sel_delete_forward {
    @engine.sel_move_right
  } else if sel == @engine.sel_delete_word_backward {
    @engine.sel_move_word_left
  } else if sel == @engine.sel_delete_word_forward {
    @engine.sel_move_word_right
  } else {
    @engine.sel_move_to_beginning_of_line
  }
  let targets = ranges.map(pair => {
    let (a, b) = pair
    if a != b {
      return pair
    }
    let state = { ..self.doc.state(), anchor: a, focus: b, }
    let (next, _) = state.apply_unshaped_selector(movement, multiline=true)
    (a.min(next.focus), a.max(next.focus))
  })
  self.apply_ranges(ranges, editor_ranges(source, targets), "") |> ignore
  true
}
