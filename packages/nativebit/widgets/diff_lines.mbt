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
/// The one account of which line is in which row. Both panes share it, and everything that names
/// a line asks it.
priv struct LineMap {
  blocks : Array[LineBlock]
  // Indices into `blocks` of those with a line of the side; its numbers go up with the rows.
  before : Array[Int32]
  after : Array[Int32]
}

///|
fn LineMap::new() -> LineMap {
  { blocks: [], before: [], after: [], }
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
/// The last block of a section with a line of `side` that `fits`, or else its first one. `None` in
/// a closed file.
fn LineMap::last(
  self : LineMap,
  section : Section,
  side : DiffSide,
  fits : (LineBlock) -> Bool,
) -> LineBlock? {
  let list = self.on(side)
  let last = (fits : (LineBlock) -> Bool) => {
    last_before(list.length(), i => fits(self.blocks[list[i]]))
  }
  let min = last(b => b.section.base < section.base) + 1
  let max = last(b => b.section.base <= section.base)
  guard min <= max else { return None }
  Some(self.blocks[list[last(fits).clamp(min~, max~)]])
}

///|
/// The first row of a line and how many it has. A line in a fold counts as the one shown above it.
fn LineMap::rows_of(
  self : LineMap,
  section : Section,
  side : DiffSide,
  number : Int32,
) -> (Int32, Int32)? {
  self
  .last(section, side, b => {
    b.section.base < section.base ||
    (b.section.base == section.base && b.number(side) <= number)
  })
  .map(b => {
    if b.lines == b.rows {
      (b.row + (number - b.number(side)).clamp(min=0, max=b.lines - 1), 1)
    } else {
      (b.row, b.rows)
    }
  })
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
  self.last(section, side, b => b.row <= row).map(b => b.line(row, side))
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
/// Puts the moving end of the selection on a line and shows it. With `grow` the other end stays.
fn DiffView::pick_line(
  self : DiffView,
  to : (Section, DiffSide, Int32),
  grow : Bool,
  reveal~ : Bool = true,
) -> Unit {
  let (section, side, head) = to
  let anchor = match self.state.pick.peek() {
    Some(p) if grow => p.anchor
    _ => head
  }
  self.state.pick.set(Some({ section, side, anchor, head, }))
  if reveal && self.state.map.rows_of(section, side, head) is Some((row, n)) {
    self.left.list.reveal_row(row + n - 1) |> ignore
    self.left.list.reveal_row(row) |> ignore
  }
}

///|
/// Moves by `rows`, and past the first or last line to it. A range ends where its section does.
fn DiffView::move_line(
  self : DiffView,
  rows : Int32,
  grow : Bool,
  split : Bool,
) -> Unit {
  let map = self.state.map
  guard self.line_cursor() is Some((section, side, number)) else { return }
  guard self.state.pick.peek() is Some(_) else {
    return self.pick_line((section, side, number), false)
  }
  guard map.rows_of(section, side, number) is Some((row, n)) else { return }
  let down = rows > 0
  let from = row + (if down { rows.max(n) } else { rows })
  let keep = if split || grow { Some(side) } else { None }
  let to = match map.seek(from, down, keep) {
    None => map.seek(from, !down, keep)
    to => to
  }
  guard to is Some(at) else { return }
  let at = if grow && at.0.base != section.base {
    let end = if down { 1 << 30 } else { 0 }
    (section, side, map.nearest(section, side, end).unwrap_or(number))
  } else {
    at
  }
  self.pick_line(at, grow)
}

///|
/// The line of the other side in the same row, or else the closest one of the section, above first.
fn DiffView::cross_line(self : DiffView, side : DiffSide) -> Unit {
  let map = self.state.map
  guard self.line_cursor() is Some((section, from, number)) &&
    map.rows_of(section, from, number) is Some((row, _)) else {
    return
  }
  if map.nearest(section, side, row) is Some(n) {
    self.pick_line((section, side, n), false)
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
  self.bind_ax_label(sc, keys, () => self.word(LineNumbers, "Line numbers"))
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
      let text = () => {
        match child.graph().untrack(() => view.selected_lines()) {
          Some({ side, first, last, .. }) =>
            (if side is Before {
              self.word(Before, "Before")
            } else {
              self.word(After, "After")
            }) +
            " " +
            (if first == last { "\{first}" } else { "\{first}–\{last}" })
          None => ""
        }
      }
      self.bind_ax_label(child, status, text)
      status
    },
  )
  self.driver.on_keys(
    keys,
    () => {
      let v = view
      let split = sc.graph().untrack(split)
      let page = ((height / v.left.row_h_pt).to_int() - 1).max(1)
      let all = 1 << 30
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
  let mut y : Float = 0.0
  let mut open = false
  let mut map = view.state.map
  let close = () => {
    open = false
    view.state.undrag = None
  }
  let under = (p : LinePick) => {
    let row = ((pane.y() + y.clamp(min=0.0, max=height - 1.0).to_double()) /
    pane.row_h_pt).to_int()
    view.state.map.nearest(p.section, p.side, row)
  }
  // Only what the pointer passes over is selected. When the rows were made again and brought
  // another line under it, the drag is over, and the lines it had stay selected.
  let settle = () => {
    if open && !physical_equal(map, view.state.map) {
      map = view.state.map
      if !(view.state.pick.peek() is Some(p) && under(p) == Some(p.head)) {
        close()
      }
    }
  }
  let drag = () => {
    guard open && view.state.pick.peek() is Some(p) else { return }
    if under(p) is Some(n) && n != p.head {
      view.pick_line((p.section, p.side, n), true, reveal=false)
    }
  }
  let tick : Ref[() -> Unit] = Ref(() => ())
  let timer = self.driver.timer(sc, () => (tick.val)())
  sc.on_cleanup(() => tick.val = () => ())
  let beyond = () => if y < 0.0 { y } else { (y - height).max(0.0) }
  let scroll = () => if open && beyond() != 0.0 { timer.start(16) }
  tick.val = () => {
    settle()
    let by = beyond()
    guard open && by != 0.0 && self.driver.dragging() else { return }
    let speed = (by.abs() * 0.3).clamp(min=2.0, max=40.0).to_double()
    pane.move_to((pane.y() + (if by < 0.0 { -speed } else { speed })).max(0.0))
    drag()
    scroll()
  }
  self.driver.on_drag(strip, ev => {
    settle()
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
        let before = v.state.pick.peek()
        v.state.undrag = before
        map = v.state.map
        open = true
        let grow = (ev.mods & @engine.mod_shift) != 0U &&
          before is Some(p) &&
          p.section.base == b.section.base &&
          p.side == side
        v.pick_line((b.section, side, b.line(row, side)), grow, reveal=false)
        self.driver.focus_id(keys.id()) |> ignore
      }
      Move => {
        drag()
        scroll()
      }
      Up => {
        drag()
        close()
        timer.stop()
      }
      Cancel => {
        if open {
          view.state.pick.set(view.state.undrag)
        }
        close()
        timer.stop()
      }
    }
  })
  |> ignore
}

///|
fn DiffView::change_lines(self : DiffView, accept : Bool) -> Unit {
  if self.state.change is Some(f) && self.state.pick.peek() is Some(p) {
    let { side, first, last, .. } = p.range()
    let lines = (first - 1, last)
    f(
      if side is Before {
        InLines(lines, (0, 0))
      } else {
        InLines((0, 0), lines)
      },
      accept,
    )
  }
}

///|
/// Accepts the changed ones among the selected lines, and nothing of the other side. That ends the
/// selection. It needs complete texts, like `accept_hunk`, so with a patch it does nothing.
pub fn DiffView::accept_lines(self : DiffView) -> Unit {
  self.change_lines(true)
}

///|
pub fn DiffView::revert_lines(self : DiffView) -> Unit {
  self.change_lines(false)
}
