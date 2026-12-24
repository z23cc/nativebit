///|
/// Lines `first` to `last` of one side of a file, counted from 1 as the view numbers them.
#derive(Eq, Debug)
pub(all) struct DiffRange {
  path : String
  side : DiffSide
  first : Int32
  last : Int32
}

///|
/// The selected lines. Shift moves `head` and leaves `anchor`, so that a range can shrink again.
priv struct LinePick {
  section : Section
  side : DiffSide
  anchor : Int32
  head : Int32
}

///|
fn LinePick::range(self : LinePick) -> DiffRange {
  {
    path: self.section.path(self.side),
    side: self.side,
    first: self.anchor.min(self.head),
    last: self.anchor.max(self.head),
  }
}

///|
fn Section::path(self : Section, side : DiffSide) -> String {
  if side is Before {
    self.old_path
  } else {
    self.new_path
  }
}

///|
fn Section::text(self : Section, side : DiffSide) -> ReadOnlyArray[String] {
  if side is Before {
    self.model.old
  } else {
    self.model.new
  }
}

///|
/// The number of the line before the first one of `side`.
fn Section::at(self : Section, side : DiffSide) -> Int32 {
  if side is Before {
    self.old_at
  } else {
    self.new_at
  }
}

///|
fn Section::has(self : Section, side : DiffSide, number : Int32) -> Bool {
  number > self.at(side) && number <= self.at(side) + self.text(side).length()
}

///|
/// `lines` lines in `rows` rows from `row` on: a row each, or one line that is wrapped. `before`
/// and `after` number the first line, 0 on a side that has none here.
priv struct LineBlock {
  section : Section
  row : Int32
  rows : Int32
  lines : Int32
  before : Int32
  after : Int32
}

///|
/// `count` lines behind the fold bar in `row`.
priv struct LineFold {
  section : Section
  row : Int32
  before : Int32
  after : Int32
  count : Int32
}

///|
/// The one account of which line is in which row. Both panes share it, and everything that names
/// a line asks it.
priv struct LineMap {
  blocks : Array[LineBlock]
  // Indices into `blocks` of those with a line of the side; its numbers go up with the rows.
  before : Array[Int32]
  after : Array[Int32]
  folds : Array[LineFold]
}

///|
priv enum LinePlace {
  Shown(LineBlock)
  Folded(LineFold)
  Absent
}

///|
fn LineMap::new() -> LineMap {
  { blocks: [], before: [], after: [], folds: [], }
}

///|
fn LineBlock::number(self : LineBlock, side : DiffSide) -> Int32 {
  if side is Before {
    self.before
  } else {
    self.after
  }
}

///|
fn LineBlock::line(self : LineBlock, row : Int32, side : DiffSide) -> Int32 {
  self.number(side) + (row - self.row).clamp(min=0, max=self.lines - 1)
}

///|
/// The rows of a line of this block: the first one and how many.
fn LineBlock::span(
  self : LineBlock,
  side : DiffSide,
  number : Int32,
) -> (Int32, Int32) {
  if self.lines == self.rows {
    (self.row + number - self.number(side), 1)
  } else {
    (self.row, self.rows)
  }
}

///|
fn LineMap::add(self : LineMap, block : LineBlock) -> Unit {
  if block.rows > 0 {
    let i = self.blocks.length()
    self.blocks.push(block)
    if block.before > 0 {
      self.before.push(i)
    }
    if block.after > 0 {
      self.after.push(i)
    }
  }
}

///|
fn LineMap::on(self : LineMap, side : DiffSide) -> Array[Int32] {
  if side is Before {
    self.before
  } else {
    self.after
  }
}

///|
fn LineMap::at(self : LineMap, row : Int32) -> LineBlock? {
  let i = last_before(self.blocks.length(), i => self.blocks[i].row <= row)
  if i >= 0 && row < self.blocks[i].row + self.blocks[i].rows {
    Some(self.blocks[i])
  } else {
    None
  }
}

///|
fn LineMap::find(
  self : LineMap,
  section : Section,
  side : DiffSide,
  number : Int32,
) -> LinePlace {
  let list = self.on(side)
  let i = last_before(list.length(), i => {
    let b = self.blocks[list[i]]
    b.section.base < section.base ||
    (b.section.base == section.base && b.number(side) <= number)
  })
  if i >= 0 {
    let b = self.blocks[list[i]]
    if b.section.base == section.base && number < b.number(side) + b.lines {
      return Shown(b)
    }
  }
  for f in self.folds {
    let first = if side is Before { f.before } else { f.after }
    if f.section.base == section.base &&
      number >= first &&
      number < first + f.count {
      return Folded(f)
    }
  }
  Absent
}

///|
/// The line of `side` that a drag inside `section` is on at `row`: the one there or the last one
/// above it, and never one of another section.
fn LineMap::nearest(
  self : LineMap,
  section : Section,
  side : DiffSide,
  row : Int32,
) -> Int32? {
  let list = self.on(side)
  let first = last_before(list.length(), i => {
      self.blocks[list[i]].section.base < section.base
    }) +
    1
  let last = last_before(list.length(), i => {
    self.blocks[list[i]].section.base <= section.base
  })
  guard first <= last else { return None }
  let i = last_before(list.length(), i => self.blocks[list[i]].row <= row)
  let b = self.blocks[list[i.clamp(min=first, max=last)]]
  Some(b.line(row, side))
}

///|
/// The first line at or after `row`, or with `down` false the last one at or before it. Without a
/// `side` any line counts, and a row of both sides is the new one's.
fn LineMap::seek(
  self : LineMap,
  row : Int32,
  down : Bool,
  side : DiffSide?,
) -> (Section, DiffSide, Int32)? {
  let list = side.map(s => self.on(s))
  let get = (i : Int32) => {
    self.blocks[match list {
      Some(a) => a[i]
      None => i
    }]
  }
  let n = list.map_or(self.blocks.length(), a => a.length())
  let above = last_before(n, i => get(i).row <= row)
  let i = if down && (above < 0 || row >= get(above).row + get(above).rows) {
    above + 1
  } else {
    above
  }
  guard i >= 0 && i < n else { return None }
  let b = get(i)
  let side = side.unwrap_or(if b.after > 0 { After } else { Before })
  Some((b.section, side, b.line(row, side)))
}

///|
/// What a number in the gutter shows besides itself.
#derive(Eq)
priv struct LineMark {
  selected : Bool
  cursor : Bool
}

///|
/// A reactive read of the selected lines. The view keeps them by path, side and line number:
/// folding, wrapping, the layout and scrolling never change them. When the texts change, they
/// move with their lines if all of these are still there side by side. Otherwise there is no
/// honest answer to which lines are meant, and the selection ends.
pub fn DiffView::selected_lines(self : DiffView) -> DiffRange? {
  self.state.pick.get().map(p => p.range())
}

///|
/// Selects lines, or none. It scrolls nowhere and answers whether the view has all of them.
pub fn DiffView::select_lines(self : DiffView, range : DiffRange?) -> Bool {
  guard range is Some(r) else {
    self.state.pick.set(None)
    return true
  }
  guard r.first <= r.last &&
    self.state.section_of(r.path, r.side, r.first) is Some(section) &&
    section.has(r.side, r.last) else {
    return false
  }
  self.state.pick.set(
    Some({ section, side: r.side, anchor: r.first, head: r.last, }),
  )
  true
}

///|
/// The selected lines as they are in the text, line ends included.
pub fn DiffView::selected_text(self : DiffView) -> String? {
  self.state.pick
  .get()
  .map(p => {
    let r = p.range()
    let at = p.section.at(r.side)
    p.section.text(r.side)[r.first - 1 - at:r.last - at].to_owned().join("")
  })
}

///|
fn DiffState::section_of(
  self : DiffState,
  path : String,
  side : DiffSide,
  number : Int32,
) -> Section? {
  for file in self.files.peek() {
    for s in file.sections {
      if s.path(side) == path && s.has(side, number) {
        return Some(s)
      }
    }
  }
  None
}

///|
/// The selection in new texts. Two complete texts are compared. Of a patch only pieces are known,
/// so there the same numbers have to hold the same lines.
fn LinePick::follow(self : LinePick, files : Array[DiffFile]) -> LinePick? {
  let { section: old, side, anchor, head, } = self
  let { path, first, last, .. } = self.range()
  for file in files {
    for s in file.sections {
      guard s.path(side) == path else { continue }
      if old.header.is_empty() && s.header.is_empty() {
        let moved = @diff.compare(
          old.text(side).iter().join(""),
          s.text(side).iter().join(""),
        ).follow(first - 1, last)
        return moved.map(to => {
          let by = to.0 - (first - 1)
          { section: s, side, anchor: anchor + by, head: head + by, }
        })
      }
      if s.has(side, first) && s.has(side, last) {
        for n in first..<(last + 1) {
          if s.text(side)[n - 1 - s.at(side)] !=
            old.text(side)[n - 1 - old.at(side)] {
            return None
          }
        }
        return Some({ ..self, section: s, })
      }
    }
  }
  None
}

///|
/// The line the keyboard is on: the end of the selection that moves, or without one the first
/// line in view, where a key begins.
fn DiffView::line_cursor(self : DiffView) -> (Section, DiffSide, Int32)? {
  match self.state.pick.get() {
    Some(p) => Some((p.section, p.side, p.head))
    None => {
      let y = self.left.scroll.offset().1
      self.state.map.seek((y / self.left.row_h_pt).ceil().to_int(), true, None)
    }
  }
}

///|
/// The mark of the number in `row` of the pane that shows `pane`, or of the only pane.
fn DiffView::line_mark(
  self : DiffView,
  row : Int32,
  pane : DiffSide?,
  focused : () -> Bool,
) -> LineMark {
  let none = { selected: false, cursor: false, }
  guard self.state.map.at(row) is Some(b) else { return none }
  let on = (section : Section, side : DiffSide) => {
    section.base == b.section.base &&
    b.number(side) > 0 &&
    pane.map_or(true, p => p == side)
  }
  let selected = match self.state.pick.get() {
    Some(p) if on(p.section, p.side) => {
      let n = b.line(row, p.side)
      n >= p.anchor.min(p.head) && n <= p.anchor.max(p.head)
    }
    _ => false
  }
  let cursor = focused() &&
    self.line_cursor() is Some((section, side, n)) &&
    on(section, side) &&
    n == b.line(row, side)
  { selected, cursor, }
}

///|
fn DiffView::reveal_line(
  self : DiffView,
  section : Section,
  side : DiffSide,
  number : Int32,
) -> Unit {
  let span = match self.state.map.find(section, side, number) {
    Shown(b) => b.span(side, number)
    Folded(f) => (f.row, 1)
    Absent => return
  }
  self.left.list.reveal_row(span.0 + span.1 - 1) |> ignore
  self.left.list.reveal_row(span.0) |> ignore
}

///|
/// Puts the moving end of the selection on a line. With `grow` the other end stays, so the line
/// has to be of the same side and section.
fn DiffView::pick_line(
  self : DiffView,
  to : (Section, DiffSide, Int32),
  grow : Bool,
) -> Unit {
  let (section, side, head) = to
  let anchor = match self.state.pick.peek() {
    Some(p) if grow => {
      guard p.section.base == section.base && p.side == side else { return }
      p.anchor
    }
    _ => head
  }
  self.state.pick.set(Some({ section, side, anchor, head, }))
}

///|
/// Moves by `rows`, and past the first or last line to it.
fn DiffView::move_line(
  self : DiffView,
  rows : Int32,
  grow : Bool,
  split : Bool,
) -> Unit {
  let state = self.state
  let map = state.map
  let picked = state.pick.peek()
  guard self.line_cursor() is Some((section, side, number)) else { return }
  let to = if picked is None {
    Some((section, side, number))
  } else {
    let (row, count) = match map.find(section, side, number) {
      Shown(b) => b.span(side, number)
      Folded(f) => (f.row, 1)
      Absent => return
    }
    let down = rows > 0
    let from = if down { row + rows.max(count) } else { row + rows }
    let keep = if split || grow { Some(side) } else { None }
    match map.seek(from, down, keep) {
      None => map.seek(from, !down, keep)
      to => to
    }
  }
  guard to is Some(at) else { return }
  // A range ends where its section does.
  let at = if grow && picked is Some(p) && at.0.base != p.section.base {
    let end = map.nearest(
      p.section,
      p.side,
      if rows > 0 {
        1073741824
      } else {
        0
      },
    )
    (p.section, p.side, end.unwrap_or(p.head))
  } else {
    at
  }
  self.pick_line(at, grow)
  self.reveal_line(at.0, at.1, at.2)
}

///|
/// The line of the other side in the same row, or else the closest one above or below.
fn DiffView::cross_line(self : DiffView, side : DiffSide) -> Unit {
  let map = self.state.map
  guard self.line_cursor() is Some((section, from, number)) &&
    map.find(section, from, number) is Shown(b) else {
    return
  }
  let row = b.span(from, number).0
  let to = match map.seek(row, false, Some(side)) {
    None => map.seek(row, true, Some(side))
    to => to
  }
  if to is Some(at) {
    self.pick_line(at, false)
    self.reveal_line(at.0, at.1, at.2)
  }
}

///|
/// One focus stop for the whole view. The code keeps its own, where Shift and the arrows select
/// text. It is a hairline after the panes, and the row it is on shows the focus.
fn Ui::line_keys(
  self : Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
  height : Double,
  view : DiffView,
  split : () -> Bool,
  tr : (String) -> String,
  open : ((DiffRange) -> Unit)?,
) -> @signal.NodeHandle {
  let keys = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default()
    .with_w(Pt(1.0))
    .with_h(Pt(Float::from_double(height))),
    flex_shrink: 0.0,
    margin_l: -1.0,
  })
  self.driver.scene().set_control_flags(keys.id(), @engine.ctrl_focusable)
  |> ignore
  self.driver.set_ax_role(keys, Some(Group)) |> ignore
  self.bind_ax_label(sc, keys, () => tr("Line numbers"))
  let focused = self.driver.watch_focus(keys)
  // A new node each time: assistive technology announces a status when it appears.
  @signal.for_each_in(
    sc,
    keys,
    () => {
      match view.state.pick.get() {
        Some(p) if focused() => {
          let { side, first, last, .. } = p.range()
          [
            (p.section.base << 49) ^
            (first.to_uint64() << 25) ^
            (last.to_uint64() << 1) ^
            (if side is After { 1UL } else { 0UL }),
          ]
        }
        _ => []
      }
    },
    (child, _) => {
      let status = self.new_box(child, self.next_key(), layout={
        ..@engine.LayoutStyle::default().with_w(Pt(1.0)).with_h(Pt(1.0)),
        flex_shrink: 0.0,
      })
      self.driver.set_ax_role(status, Some(Status)) |> ignore
      let text = match child.graph().untrack(() => view.selected_lines()) {
        Some({ side, first, last, .. }) =>
          tr(if side is Before { "Before" } else { "After" }) +
          " " +
          (if first == last { "\{first}" } else { "\{first}–\{last}" })
        None => ""
      }
      self.driver.set_ax_label(status, text) |> ignore
      status
    },
  )
  self.driver.on_keys(
    keys,
    () => {
      let v = view
      let split = sc.graph().untrack(split)
      let page = ((height / v.left.row_h_pt).to_int() - 1).max(1)
      let all = 1073741824
      let bound : Array[(UInt32, () -> Unit)] = [
        (@engine.chord_key(0U, @engine.vk_left), () => v.cross_line(Before)),
        (@engine.chord_key(0U, @engine.vk_right), () => v.cross_line(After)),
      ]
      for
        step in [
          (@engine.vk_up, -1),
          (@engine.vk_down, 1),
          (@engine.vk_page_up, -page),
          (@engine.vk_page_down, page),
          (@engine.vk_home, -all),
          (@engine.vk_end, all),
        ] {
        for grow in [false, true] {
          bound.push(
            (
              @engine.chord_key(
                if grow {
                  @engine.mod_shift
                } else {
                  0U
                },
                step.0,
              ),
              () => v.move_line(step.1, grow, split),
            ),
          )
        }
      }
      if v.state.pick.peek() is Some(p) {
        bound.push(
          (
            @engine.chord_key(0U, @engine.vk_escape),
            () => v.state.pick.set(None),
          ),
        )
        if open is Some(f) {
          bound.push(
            (@engine.chord_key(0U, @engine.vk_return), () => f(p.range())),
          )
        }
      }
      bound
    },
    repeat=chord => {
      chord != @engine.chord_key(0U, @engine.vk_return) &&
      chord != @engine.chord_key(0U, @engine.vk_escape)
    },
  )
  |> ignore
  keys
}

///|
/// Takes the presses on the numbers of a pane. The rows cannot: one that scrolls out of the window
/// would end the drag it holds. A link under the strip still gets its click, since the strip has
/// no action of its own.
fn Ui::line_strip(
  self : Ui,
  sc : @signal.Scope,
  pane : CodePane,
  view : DiffView,
  height : Float,
  keys : @signal.NodeHandle,
  side : () -> DiffSide?,
) -> Unit {
  let strip = self.surface(sc, pane.content, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(66.0)).with_h(Pt(height)),
    flex_shrink: 0.0,
    margin_t: -height,
  })
  // The selection before the press, which a cancelled drag gives back.
  let mut before : LinePick? = None
  let mut y : Float = 0.0
  let mut open = false
  let drag = () => {
    guard open && view.state.pick.peek() is Some(p) else { return }
    let row = ((pane.y() + y.clamp(min=0.0, max=height - 1.0).to_double()) /
    pane.row_h_pt).to_int()
    if view.state.map.nearest(p.section, p.side, row) is Some(n) && n != p.head {
      view.pick_line((p.section, p.side, n), true)
    }
  }
  let tick : Ref[() -> Unit] = Ref(() => ())
  let timer = self.driver.timer(sc, () => (tick.val)())
  sc.on_cleanup(() => tick.val = () => ())
  let beyond = () => if y < 0.0 { y } else { (y - height).max(0.0) }
  let scroll = () => if open && beyond() != 0.0 { timer.start(16) }
  tick.val = () => {
    let by = beyond()
    guard open && by != 0.0 && self.driver.dragging() else { return }
    let speed = (by.abs() * 0.3).clamp(min=2.0, max=40.0).to_double()
    pane.move_to((pane.y() + (if by < 0.0 { -speed } else { speed })).max(0.0))
    drag()
    scroll()
  }
  self.driver.on_drag(strip, ev => {
    y = ev.y - ev.rect.y
    match ev.phase {
      Down => {
        let v = view
        let row = ((pane.y() + y.to_double()) / pane.row_h_pt).to_int()
        guard v.state.map.at(row) is Some(b) else { return }
        let side = sc
          .graph()
          .untrack(side)
          .unwrap_or(if b.after > 0 { After } else { Before })
        guard b.number(side) > 0 else { return }
        before = v.state.pick.peek()
        open = true
        let grow = (ev.mods & @engine.mod_shift) != 0U &&
          before is Some(p) &&
          p.section.base == b.section.base &&
          p.side == side
        v.pick_line((b.section, side, b.line(row, side)), grow)
        self.driver.focus_id(keys.id()) |> ignore
      }
      Move => {
        drag()
        scroll()
      }
      Up => {
        drag()
        open = false
        timer.stop()
      }
      Cancel => {
        if open {
          view.state.pick.set(before)
        }
        open = false
        timer.stop()
      }
    }
  })
  |> ignore
}
