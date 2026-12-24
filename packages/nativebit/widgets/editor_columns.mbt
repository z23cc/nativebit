///|
priv struct ColumnSelection {
  map : FoldMap
  anchor : (Int32, Int32)
  head : (Int32, Int32)
  ranges : Array[(Int32, Int32)]
}

///|
// Stop at the nearer edge of a tab and never split a grapheme cluster.
fn FoldMap::column_point(
  self : FoldMap,
  line : Int32,
  at~ : Int32 = self.source.length(),
  goal~ : Int32 = 0x7fffffff,
) -> (Int32, Int32) {
  let mut i = self.starts[line]
  let end = i + self.line_text(line).length()
  let mut col = 0
  while i < end && i < at && col < goal {
    let next = if self.source[i] == '\t' { col + 4 - col % 4 } else { col + 1 }
    if goal < next && goal - col < next - goal {
      break
    }
    let j = @graphemes.next_boundary(self.source, i)
    if j > at {
      break
    }
    i = j
    col = next
  }
  (i, col)
}

///|
fn FoldMap::column_of(self : FoldMap, at : Int32) -> (Int32, Int32)? {
  let line = match self.starts.binary_search(at) {
    Ok(i) => i
    Err(i) => i - 1
  }
  guard self.visible_line(line) is Some(row) else { return None }
  Some((row, self.column_point(line, at~).1))
}

///|
/// Inclusive visible rows and zero-based source columns. Tabs advance to
/// multiples of four. Short lines get a caret at their end without padding.
pub fn EditorAssist::select_columns(
  self : EditorAssist,
  anchor : (Int32, Int32),
  head : (Int32, Int32),
  folds~ : FoldMap = self.fold_map(),
) -> Bool {
  let ed = self.editor
  guard !ed.is_composing() &&
    !self.scope.is_disposed() &&
    folds.source == ed.text() &&
    folds.source_line(anchor.0) is Some(_) &&
    folds.source_line(head.0) is Some(_) &&
    anchor.1 >= 0 &&
    head.1 >= 0 else {
    return false
  }
  let ranges = []
  for row in anchor.0.min(head.0)..<(anchor.0.max(head.0) + 1) {
    let line = folds.rows[row]
    let a = folds.column_point(line, goal=anchor.1).0
    let b = folds.column_point(line, goal=head.1).0
    let range = (a.min(b), a.max(b))
    if row == head.0 {
      ranges.insert(0, range)
    } else {
      ranges.push(range)
    }
  }
  guard ed.set_selections(ranges) || ed.selections() == ranges else {
    return false
  }
  self.columns = Some({ map: folds, anchor, head, ranges, })
  true
}

///|
fn EditorAssist::extend_columns(
  self : EditorAssist,
  dx : Int32,
  dy : Int32,
) -> Unit {
  let ed = self.editor
  guard !ed.is_composing() else { return }
  let (map, anchor, head) = match self.columns {
    Some(c) if c.map.source == ed.text() && c.ranges == ed.selections() =>
      (c.map, c.anchor, c.head)
    _ => {
      let map = self.fold_map()
      let st = ed.doc.state()
      guard map.column_of(st.anchor) is Some(a) &&
        map.column_of(st.focus) is Some(b) else {
        return
      }
      (map, a, b)
    }
  }
  let end = (
    (head.0 + dy).clamp(min=0, max=map.rows.length() - 1),
    (head.1 + dx).max(0),
  )
  self.select_columns(anchor, end, folds=map) |> ignore
}

///|
fn EditorAssist::drag_columns(
  self : EditorAssist,
  from : Int32,
  to : Int32,
) -> Unit {
  // Reuse the line table through a drag. The field displays unfolded source.
  let map = match self.columns {
    Some(c) if c.map.source == self.editor.text() && c.map.folded.is_empty() =>
      c.map
    _ => self.fold_map()
  }
  if map.column_of(from) is Some(a) && map.column_of(to) is Some(b) {
    self.select_columns(a, b, folds=map) |> ignore
  }
}
