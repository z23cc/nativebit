///|
/// A block maps a contiguous range of virtual rows to code. Decoration and
/// padding rows have no item. A wrap fragment has its own key and joins without LF.
/// Keys derive from the source, never the row index that changes on expansion or eviction.
priv struct CodeBlock {
  row : Int32
  item : Int32
  count : Int32
  key : UInt64
  cuts : Array[Int32]?
  from : Int32
  to : Int32
  read : (Int32) -> CodeLine
}

///|
priv struct CodeLine {
  text : String
  gutter : String
  label : String
  tint : Int32
  runs : (Palette) -> Array[@engine.TextRun]
}

///|
priv struct CodeRows {
  blocks : Array[CodeBlock]
  by_key : Array[CodeBlock]
  controls : Map[Int32, CodeControl]
  // The low bits identify a source line. A continuation adds its UTF-16 start above them.
  line_bits : Int32
  // Rows that show no line, by their start, their end and how many there are up to that end.
  free : Array[(Int32, Int32, Int32)]
  mut height : Int32
  mut count : Int32
  mut width : Int32
}

///|
/// The virtual list owns vertical position. The clipped parent owns horizontal
/// position, so every mounted row shares the same offset. Split panes mirror both.
pub struct CodePane {
  list : @signal.VirtualListHandle
  scroll : @signal.Scroll
  horizontal : @signal.Scroll
  region : @signal.TextRegion
  priv content : @signal.NodeHandle
  priv row_h_pt : Double
}

///|
fn CodeRows::new(line_bits~ : Int32 = 33) -> CodeRows {
  {
    blocks: [],
    by_key: [],
    controls: Map([]),
    line_bits,
    free: [],
    height: 0,
    count: 0,
    width: 0,
  }
}

///|
priv struct CodeControl {
  key : String
  title : String
  open : Bool
  press : (Bool) -> Unit
  build : (@signal.Scope, @signal.NodeHandle, () -> CodeControl) -> Unit
}

///|
fn CodeRows::control(self : CodeRows, control : CodeControl) -> Unit {
  self.controls[self.height] = control
  self.height += 1
}

///|
fn CodeRows::leave_free(self : CodeRows, rows : Int32) -> Unit {
  let end = self.height + rows
  let before = self.free.last().map_or(0, f => f.2)
  self.free.push((self.height, end, before + rows))
  self.height = end
}

///|
/// The place of a row in the list that is read out. `None` for a free one, which is no part of it.
fn CodeRows::position(self : CodeRows, row : Int32) -> @signal.AxPosition? {
  let size = self.height - self.free.last().map_or(0, f => f.2)
  let i = last_before(self.free.length(), i => self.free[i].0 <= row)
  let before = if i < 0 { 0 } else { self.free[i].2 }
  if (i >= 0 && row < self.free[i].1) || row >= self.height {
    None
  } else {
    @signal.AxPosition::new(row - before + 1, size)
  }
}

///|
fn CodeRows::add(
  self : CodeRows,
  key : UInt64,
  count : Int32,
  read : (Int32) -> CodeLine,
  cuts? : Array[Int32],
) -> Unit {
  if count <= 0 {
    return
  }
  let block : CodeBlock = {
    row: self.height,
    item: self.count,
    count,
    key,
    read,
    from: 0,
    to: 2147483647,
    cuts,
  }
  self.blocks.push(block)
  self.by_key.push(block)
  self.height += count
  self.count += count
}

///|
fn CodeRows::finish(self : CodeRows) -> Unit {
  self.by_key.sort_by((a, b) => a.key.compare(b.key))
}

///|
fn last_before(n : Int32, fits : (Int32) -> Bool) -> Int32 {
  let mut lo = 0
  let mut hi = n
  while lo < hi {
    let m = (lo + hi) / 2
    if fits(m) {
      lo = m + 1
    } else {
      hi = m
    }
  }
  lo - 1
}

///|
fn CodeRows::at(self : CodeRows, item : Int32) -> CodeBlock {
  let b = self.blocks[last_before(self.blocks.length(), i => {
      self.blocks[i].item <= item
    })]
  guard b.cuts is Some(parts) else { return b }
  let j = item - b.item
  { ..b, row: b.row + j, item, from: parts[j], to: parts[j + 1], }
}

///|
/// Selection requires an exact fragment. Reflow anchors to the fragment containing the offset.
fn CodeRows::lookup(
  self : CodeRows,
  line : UInt64,
  offset : Int32,
  exact~ : Bool,
) -> (CodeBlock, Int32)? {
  let i = last_before(self.by_key.length(), i => self.by_key[i].key <= line)
  guard i >= 0 else { return None }
  let b = self.by_key[i]
  let delta = line - b.key
  if b.cuts is Some(parts) {
    guard delta == 0UL else { return None }
    let j = last_before(b.count, k => parts[k] <= offset)
    guard j >= 0 && (!exact || parts[j] == offset) else { return None }
    Some((b, j))
  } else if (!exact || offset == 0) && delta < b.count.to_uint64() {
    Some((b, delta.to_int()))
  } else {
    None
  }
}

///|
fn CodeRows::index(self : CodeRows, key : UInt64) -> Int32? {
  let line = key & ((1UL << self.line_bits) - 1UL)
  let offset = (key >> self.line_bits).to_int()
  self.lookup(line, offset, exact=true).map(pair => pair.0.item + pair.1)
}

///|
fn CodeRows::item(self : CodeRows, row : Int32) -> Int32? {
  let i = last_before(self.blocks.length(), i => self.blocks[i].row <= row)
  guard i >= 0 else { return None }
  let b = self.blocks[i]
  if row < b.row + b.count {
    Some(b.item + row - b.row)
  } else {
    None
  }
}

///|
fn fragment(text : String, b : CodeBlock) -> String {
  let end = if text.has_suffix("\n") {
    text.length() - 1
  } else {
    text.length()
  }
  // A log append may have erased or evicted the line before the next flush.
  if b.from > end {
    return ""
  }
  if b.from == 0 && b.to >= text.length() && end == text.length() {
    text
  } else {
    text[b.from:b.to.min(end)].to_owned()
  }
}

///|
/// One column model for horizontal extent and wrap cuts.
fn code_width(c : Char, col : Int32) -> Int32 {
  if c == '\t' {
    8 - col % 8
  } else if c.to_int() >= 0x2e80 {
    2
  } else {
    1
  }
}

///|
fn code_columns(text : String) -> Int32 {
  let mut col = 0
  for c in text {
    if c != '\n' {
      col += code_width(c, col)
    }
  }
  col
}

///|
priv struct CutCache {
  mut columns : Int32
  lines : Map[UInt64, (String, Array[Int32])]
}

///|
fn CutCache::new() -> CutCache {
  { columns: 0, lines: Map([]), }
}

///|
fn CutCache::cuts(
  self : CutCache,
  key : UInt64,
  text : String,
  columns : Int32,
) -> Array[Int32] {
  if self.columns != columns {
    self.columns = columns
    self.lines.clear()
  }
  if self.lines.get(key) is Some((old, parts)) && physical_equal(old, text) {
    return parts
  }
  let out = [0]
  let mut col = 0
  let mut offset = 0
  let mut boundary = 0
  for c in text {
    if c == '\n' {
      break
    }
    let start = offset
    offset += if c.to_int() > 65535 { 2 } else { 1 }
    if start < boundary {
      continue
    }
    // A text item must not end inside a grapheme, even at a wrap.
    if offset < text.length() && (c.to_int() >= 128 || text[offset] >= 128) {
      boundary = @graphemes.next_boundary(text, start)
    }
    if col > 0 && col + code_width(c, col) > columns {
      out.push(start)
      col = 0
    }
    col += code_width(c, col)
  }
  out.push(offset)
  self.lines[key] = (text, out)
  out
}

///|
/// Anchor in source coordinates, before choosing a fragment in the new layout.
fn CodeRows::anchor(self : CodeRows, row : Int32) -> (UInt64, Int32)? {
  guard self.item(row) is Some(i) else { return None }
  let block = self.at(i)
  Some((block.key + (i - block.item).to_uint64(), block.from))
}

///|
fn CodeRows::locate(self : CodeRows, line : UInt64, offset : Int32) -> Int32? {
  self.lookup(line, offset, exact=false).map(pair => pair.0.row + pair.1)
}

///|
fn CodePane::y(self : CodePane) -> Double {
  self.list.node().scene().scroll_offset_d(self.list.id()).unwrap_or((0.0, 0.0)).1
}

///|
fn CodePane::move_to(self : CodePane, y : Double) -> Unit {
  if self.y() != y {
    self.scroll.set_offset(0.0, y)
    self.list.converge() |> ignore
  }
}

///|
fn readable(ink : @nb.Color, bg : @nb.Color) -> @nb.Color {
  if contrast_ratio(ink, bg) >= 4.5 {
    return ink
  }
  let black = @nb.Color::rgb(0, 0, 0)
  let white = @nb.Color::rgb(255, 255, 255)
  let target = if contrast_ratio(black, bg) > contrast_ratio(white, bg) {
    black
  } else {
    white
  }
  let mut low = 0
  let mut high = 100
  while high - low > 1 {
    let mid = (low + high) / 2
    if contrast_ratio(mix_code(ink, target, mid), bg) >= 4.5 {
      high = mid
    } else {
      low = mid
    }
  }
  mix_code(ink, target, high)
}

///|
fn mix_code(a : @nb.Color, b : @nb.Color, pct : Int32) -> @nb.Color {
  let blend = (x : Int32, y : Int32) => (x * (100 - pct) + y * pct) / 100
  @nb.Color::rgb(blend(a.r(), b.r()), blend(a.g(), b.g()), blend(a.b(), b.b()))
}

///|
fn code_bg(p : Palette, tint : Int32, strong : Bool) -> @nb.Color {
  if tint == 0 {
    return p.bg_surface
  }
  mix_code(
    p.bg_surface,
    if tint < 0 {
      p.text_error
    } else {
      p.success
    },
    if strong {
      34
    } else {
      12
    },
  )
}

///|
fn Ui::code_row(
  self : Ui,
  sc : @signal.Scope,
  row : @signal.NodeHandle,
  b : CodeBlock,
  item : Int32,
  gutter : Float,
  mark : (() -> LineMark)?,
) -> @engine.StableId {
  let line = (b.read)(item - b.item)
  let text = fragment(line.text, b)
  row.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: code_bg(self.palette.get(), line.tint, false),
    })
  })
  if gutter > 0 {
    let cell = self.new_box(sc, 0UL, layout={
      ..@engine.LayoutStyle::default()
      .with_w(Pt(gutter + 4.0))
      .with_h(Pct(100.0)),
      direction: Row,
      align_items: Center,
      flex_shrink: 0.0,
      margin_r: 6.0,
      pad_r: 4.0,
      border_width: if mark is None {
        0.0
      } else {
        2.0
      },
    })
    row.append(cell) |> ignore
    let mark = mark.map(f => sc.memo(f))
    let marked = () => mark is Some(m) && m.get().selected
    if mark is Some(m) {
      cell.bind_paint(() => {
        let p = self.palette.get()
        Some({
          ..@engine.PaintStyle::default(),
          bg: if m.get().selected {
            p.accent
          } else {
            @nb.Color::transparent()
          },
          border_color: match m.get() {
            { selected: true, cursor: true, } =>
              readable(p.bg_surface, p.accent)
            { selected: true, .. } => p.accent
            { cursor: true, .. } => p.focus_ring
            _ => @nb.Color::transparent()
          },
        })
      })
    }
    let number = self.text(
      sc,
      cell,
      () => if b.from == 0 { line.gutter } else { "" },
      size=11.0,
      color=p => {
        if marked() {
          return readable(p.bg_surface, p.accent)
        }
        let raw = if line.tint < 0 {
          p.text_error
        } else if line.tint > 0 {
          p.success
        } else {
          p.text_muted
        }
        readable(raw, code_bg(p, line.tint, false))
      },
      format=@engine.TextFormat::new(family=Mono, align=End),
      layout={ ..@engine.LayoutStyle::default(), flex_grow: 1.0, },
    )
    self.driver.set_ax_hidden(number, true) |> ignore
  }
  let node = self.text(
    sc,
    row,
    () => text,
    size=12.0,
    color=p => readable(p.text_primary, code_bg(p, line.tint, false)),
    format=@engine.TextFormat::new(family=Mono),
    layout={
      ..@engine.LayoutStyle::default(),
      flex_grow: 1.0,
      flex_shrink: 1.0,
    },
  )
  node.bind_text_runs(() => {
    let result = []
    for run in (line.runs)(self.palette.get()) {
      let a = run.start.max(b.from)
      let z = run.end.min(b.to)
      if z > a {
        result.push(run.with_range(a - b.from, z - b.from))
      }
    }
    result
  })
  self.driver.set_ax_label(node, line.label + " " + text) |> ignore
  node.id()
}

///|
let default_code_row_h_pt : Double = 22.0

///|
fn Ui::code_pane(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  data : @signal.Signal[CodeRows],
  height : Double,
  row_h_pt : Double,
  gutter : Float,
  label : () -> String,
  visible~ : () -> Bool = () => true,
  mark? : (Int32) -> LineMark,
  screen~ : @terminal.Terminal? = None,
) -> CodePane {
  let row_h_pt = if row_h_pt.is_finite() && row_h_pt > 0.0 {
    row_h_pt
  } else {
    default_code_row_h_pt
  }
  let viewport = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default()
    .with_w(Pt(0.0))
    .with_h(Pt(Float::from_double(height))),
    flex_grow: 1.0,
    direction: Column,
    overflow: Clip,
  })
  viewport.bind_layout(() => {
    ..@engine.LayoutStyle::default()
    .with_w(Pt(0.0))
    .with_h(Pt(Float::from_double(height))),
    flex_grow: if visible() {
      1.0
    } else {
      0.0
    },
    direction: Column,
    overflow: Clip,
  })
  sc.effect(() => self.driver.set_hidden(viewport, !visible()) |> ignore)
  let horizontal = self.driver.watch_scroll(viewport)
  let content = self.surface(sc, viewport)
  content.bind_layout(() => {
    let width = data.get().width
    {
      ..@engine.LayoutStyle::default()
      .with_min_w(Pct(100.0))
      .with_w(Pt(Float::from_int(width))),
      direction: Column,
      flex_shrink: 0.0,
    }
  })
  let nodes : Map[Int32, @engine.StableId] = Map([])
  let list = @signal.mount_virtual_list(
    sc,
    content,
    self.next_key(),
    row_h=row_h_pt,
    viewport_h=height,
    () => data.get().height,
    (scope, row, r) => {
      scope.effect(() => {
        let rows = data.get()
        let at = rows.position(r)
        self.driver.set_ax_hidden(row, at is None) |> ignore
        self.driver.set_ax_role(
          row,
          if rows.free.is_empty() {
            None
          } else {
            at.map(p => @signal.AxRole::ListItem(p))
          },
        )
        |> ignore
      })
      let mut identity : String? = None
      let mut generation = 0UL
      let mut last = (0UL, 0UL)
      @signal.for_each_in(
        scope,
        row,
        () => {
          let rows = data.get()
          let control = rows.controls.get(r).map(c => c.key)
          if screen is Some(t) {
            let revision = (t.first_key(), t.row_version(r))
            if revision != last {
              last = revision
              generation += 1UL
            }
          } else if control is None || identity != control {
            generation += 1UL
            identity = control
          }
          if r < rows.height {
            [generation]
          } else {
            []
          }
        },
        (child, _) => {
          let box = self.new_box(child, self.next_key(), layout={
            ..@engine.LayoutStyle::default().with_h(
              Pt(Float::from_double(row_h_pt)),
            ),
            direction: Row,
            align_items: Center,
            pad_l: 6.0,
            gap: 4.0,
          })
          let rows = data.peek()
          if rows.controls.get(r) is Some(c) {
            (c.build)(child, box, () => data.get().controls.get(r).unwrap_or(c))
          } else if rows.item(r) is Some(i) {
            let id = self.code_row(
              child,
              box,
              rows.at(i),
              i,
              gutter,
              mark.map(f => () => f(r)),
            )
            nodes[r] = id
            child.on_cleanup(() => {
              if nodes.get(r) == Some(id) {
                nodes.remove(r)
              }
            })
          }
          box
        },
      )
    },
    overscan=4,
  )
  list.keep_focus(self.driver)
  self.driver.track_virtual_list(list)
  let scroll = self.driver.watch_scroll(list.node())
  let region = self.driver.text_region(
    content,
    color=() => self.palette.get().selection(),
    items=() => {
      let rows = data.get()
      {
        count: () => rows.count,
        key: i => {
          let b = rows.at(i)
          (b.from.to_uint64() << rows.line_bits) |
          (b.key + (i - b.item).to_uint64())
        },
        index: k => rows.index(k),
        copied: None,
        text: i => {
          let b = rows.at(i)
          fragment((b.read)(i - b.item).text, b)
        },
        joint: i => if rows.at(i).from == 0 { "\n" } else { "" },
        reveal: i => {
          let b = rows.at(i)
          list.reveal_row(b.row + i - b.item) |> ignore
        },
        shown: () => {
          let shown = []
          let (start, end) = list.window()
          for r in start..<end {
            if nodes.get(r) is Some(id) && rows.item(r) is Some(i) {
              shown.push((i, id))
            }
          }
          shown
        },
      }
    },
  )
  list.node().bind_control_flags(() => @engine.ctrl_virtual_list)
  self.driver.set_ax_role(list.node(), Some(List)) |> ignore
  self.driver.set_ax_role(content, Some(Group)) |> ignore
  self.bind_ax_label(sc, list.node(), label)
  self.bind_ax_label(sc, content, label)
  content.bind_style_deltas(() => {
    [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          self.palette.get().focus_ring,
          offset_pt=-2.0,
        ),
      },
    ]
  })
  self.selection_menu(sc, region, None, None)
  { list, scroll, horizontal, region, content, row_h_pt, }
}

///|
fn intersections(
  start : Int32,
  end : Int32,
  marks : Array[(Int32, Int32)],
  visit : (Int32, Int32, Bool) -> Unit,
) -> Unit {
  let mut pos = start
  let first = last_before(marks.length(), i => marks[i].1 <= start) + 1
  for i in first..<marks.length() {
    let (a, b) = marks[i]
    if a >= end {
      break
    }
    if a > pos {
      visit(pos, a, false)
    }
    visit(a.max(pos), b.min(end), true)
    pos = b.min(end)
  }
  if pos < end {
    visit(pos, end, false)
  }
}
