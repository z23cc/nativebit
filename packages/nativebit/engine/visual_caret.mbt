///|
priv struct VisualCell {
  start : Int32
  end : Int32
  left : Float
  right : Float
  rtl : Bool
}

///|
priv struct VisualRow {
  shape : ShapedParagraph
  index : Int32
  cells : Array[VisualCell]
}

///|
/// Upstream is the trailing edge of the previous grapheme, Downstream the
/// leading edge of the next. They can be far apart at the same UTF-16 offset.
fn VisualRow::x(self : VisualRow, pos : Int32, side : CaretAffinity) -> Float? {
  let mut fallback : Float? = None
  for cell in self.cells {
    if cell.start == pos || cell.end == pos {
      let after = pos == cell.end
      let x = if after == cell.rtl { cell.left } else { cell.right }
      if after == (side is Upstream) {
        return Some(x)
      }
      fallback = Some(x)
    }
  }
  fallback
}

///|
fn VisualCell::edge(self : VisualCell, right : Bool) -> (Int32, CaretAffinity) {
  if right == self.rtl {
    (self.start, Downstream)
  } else {
    (self.end, Upstream)
  }
}

///|
fn VisualRow::nearest(self : VisualRow, at : Float) -> (Int32, CaretAffinity) {
  for c in self.cells {
    if at < c.right {
      return c.edge(at > (c.left + c.right) * 0.5)
    }
  }
  self.cells[self.cells.length() - 1].edge(true)
}

///|
/// The host owns both edges, including ligatures and spacing. A primary caret at
/// a run junction can be on the other run, so consult both ends of the range.
pub fn WritingFlow::enable_carets(
  self : WritingFlow,
  next : (String, Int32) -> Int32,
) -> Unit {
  let mut cache : VisualRow? = None
  self.visual = Some((host, sp, text, li) => {
    if cache is Some(row) && physical_equal(row.shape, sp) && row.index == li {
      return Some(row)
    }
    guard li >= 0 && li < sp.lines.length() else { return None }
    let line = sp.lines[li]
    let end = line.utf16_start + line.utf16_len
    guard line.utf16_start < end && end <= text.length() else { return None }
    let cells : Array[VisualCell] = []
    let mut i = line.utf16_start
    let mut x = host.caret_x_for_utf16(sp.shape_id, li, i)
    while i < end {
      let j = next(text, i).min(end)
      guard j > i &&
        host.line_spans(SpanQuery::new(sp.shape_id, li, i, j))
        is [(left, right), ..] else {
        return None
      }
      let y = host.caret_x_for_utf16(sp.shape_id, li, j)
      let rtl = if x is Some(a) && a >= left - 0.01 && a <= right + 0.01 {
        (a - right).abs() < (a - left).abs()
      } else if y is Some(b) && b >= left - 0.01 && b <= right + 0.01 {
        (b - left).abs() < (b - right).abs()
      } else {
        text[i].to_int()
        is (0x590..<=0x8ff | 0xfb1d..<=0xfdff | 0xfe70..<=0xfefc)
      }
      cells.push({ start: i, end: j, left, right, rtl, })
      x = y
      i = j
    }
    cells.sort_by((a, b) => a.left.compare(b.left))
    cache = Some({ shape: sp, index: li, cells, })
    cache
  })
}

///|
impl TextLayoutPort with fn visual_x(_, _, _, _, _, _) {
  None
}

///|
impl TextLayoutPort with fn visual_hit(_, _, _, _, _) {
  None
}

///|
impl TextLayoutPort for WritingPort with fn visual_x(
  self,
  sp,
  text,
  li,
  at,
  side,
) {
  guard self.flow.visual is Some(load) &&
    load(self.host, sp, text, li) is Some(row) else {
    return None
  }
  row.x(at, side)
}

///|
impl TextLayoutPort for WritingPort with fn visual_hit(self, sp, text, li, x) {
  guard self.flow.visual is Some(load) &&
    load(self.host, sp, text, li) is Some(row) else {
    return None
  }
  Some(row.nearest(x))
}

///|
fn VisualRow::step(
  self : VisualRow,
  at : Float,
  right : Bool,
  word : Bool,
  text : String,
) -> (Int32, CaretAffinity)? {
  let mut target : Int32? = None
  for i in 0..<self.cells.length() {
    let c = self.cells[if right { i } else { self.cells.length() - 1 - i }]
    if (if right { c.right <= at } else { c.left >= at }) {
      continue
    }
    let (offset, side) = c.edge(right)
    if !word {
      return Some((offset, side))
    }
    let forward = right != c.rtl
    if target is None {
      target = Some(
        if forward {
          next_word_boundary(text, c.start)
        } else {
          prev_word_boundary(text, c.end)
        },
      )
    }
    if target is Some(goal) &&
      (if forward { offset >= goal } else { offset <= goal }) {
      return Some((offset, side))
    }
  }
  if target is Some(_) {
    Some(self.edge(right))
  } else {
    None
  }
}

///|
fn VisualRow::edge(self : VisualRow, right : Bool) -> (Int32, CaretAffinity) {
  self.cells[if right { self.cells.length() - 1 } else { 0 }].edge(right)
}

///|
pub fn WritingFlow::visual_move(
  self : WritingFlow,
  host : &TextLayoutPort,
  id : StableId,
  state : TextEditState,
  sel : UInt32,
  shift : Bool,
) -> TextEditState? {
  let home = sel == sel_move_to_beginning_of_line ||
    sel == sel_move_to_beginning_of_line_and_modify_selection
  let end = sel == sel_move_to_end_of_line ||
    sel == sel_move_to_end_of_line_and_modify_selection
  let word = sel == sel_move_word_left || sel == sel_move_word_right
  let expand = shift ||
    sel == sel_move_left_and_modify_selection ||
    sel == sel_move_right_and_modify_selection ||
    sel == sel_move_to_beginning_of_line_and_modify_selection ||
    sel == sel_move_to_end_of_line_and_modify_selection
  let arrow = sel == sel_move_left ||
    sel == sel_move_right ||
    sel == sel_move_left_and_modify_selection ||
    sel == sel_move_right_and_modify_selection
  let up = sel == sel_move_up || sel == sel_move_up_and_modify_selection
  let down = sel == sel_move_down || sel == sel_move_down_and_modify_selection
  guard (arrow || word || home || end || up || down) &&
    !state.has_marked() &&
    self.scene.laid_out_text_shape(id, state.text, host.font_epoch())
    is Some((sp, size)) else {
    return None
  }
  let lines = editable_visual_lines(state.text, sp, size)
  let (li, _) = resolve_caret_visual_line(lines, state.focus, state.affinity)
  let rtl = self.slot(id.idx).direction is Some(Rtl)
  let right = if home || end {
    end != rtl
  } else {
    sel == sel_move_right ||
    sel == sel_move_right_and_modify_selection ||
    sel == sel_move_word_right
  }
  guard self.visual is Some(load) else { return None }
  let row = load(host, sp, state.text, li)
  let jump = (edge : (Int32, CaretAffinity)) => {
    Some(state.move_caret_to(edge.0, expand, edge.1, -1))
  }
  if row is Some(current) && current.x(state.focus, state.affinity) is Some(x) {
    if home || end {
      return jump(current.edge(right))
    }
    if up || down {
      let goal = if state.goal_x_pt >= 0 {
        state.goal_x_pt
      } else {
        lines[li].x_pt + x
      }
      let dst = li + (if up { -1 } else { 1 })
      guard load(host, sp, state.text, dst) is Some(to) else { return None }
      let (at, side) = to.nearest(goal - lines[dst].x_pt)
      return Some(
        state.move_caret_to(
          at,
          expand ||
          sel == sel_move_up_and_modify_selection ||
          sel == sel_move_down_and_modify_selection,
          side,
          goal,
        ),
      )
    }
    if arrow && !expand && state.anchor != state.focus {
      guard current.x(state.anchor, Downstream) is Some(a) else { return None }
      return if (a > x) == right {
        jump((state.anchor, Downstream))
      } else {
        jump((state.focus, state.affinity))
      }
    }
    if current.step(x, right, word, state.text) is Some(edge) {
      return jump(edge)
    }
  } else if !arrow && !word {
    return None
  }
  let next = li + (if right != rtl { 1 } else { -1 })
  guard next >= 0 && next < lines.length() else { return Some(state) }
  if load(host, sp, state.text, next) is Some(to) {
    return jump(to.edge(!right))
  }
  jump((lines[next].utf16_start, Downstream))
}
