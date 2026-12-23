///|
/// A block maps a contiguous range of virtual rows to code. Decoration and
/// padding rows have no item. A wrap fragment has its own key and joins without LF.
/// Keys derive from the source, never the row index that changes on expansion or eviction.
priv struct CodeBlock {
  row : Int32
  item : Int32
  count : Int32
  key : UInt64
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
  controls : Map[Int32, (@signal.Scope, @signal.NodeHandle) -> Unit]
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
}

///|
fn CodeRows::new() -> CodeRows {
  { blocks: [], by_key: [], controls: Map([]), height: 0, count: 0, width: 0, }
}

///|
fn CodeRows::control(
  self : CodeRows,
  build : (@signal.Scope, @signal.NodeHandle) -> Unit,
) -> Unit {
  self.controls[self.height] = build
  self.height += 1
}

///|
fn CodeRows::add(
  self : CodeRows,
  key : UInt64,
  count : Int32,
  read : (Int32) -> CodeLine,
  from~ : Int32 = 0,
  to~ : Int32 = 2147483647,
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
    from,
    to,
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
  self.blocks[last_before(self.blocks.length(), i => self.blocks[i].item <= item)]
}

///|
fn CodeRows::index(self : CodeRows, key : UInt64) -> Int32? {
  let i = last_before(self.by_key.length(), i => self.by_key[i].key <= key)
  guard i >= 0 else { return None }
  let b = self.by_key[i]
  let delta = key - b.key
  if delta < b.count.to_uint64() {
    Some(b.item + delta.to_int())
  } else {
    None
  }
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
  if b.from == 0 && b.to >= text.length() {
    text
  } else {
    text[b.from:b.to].to_owned()
  }
}

///|
fn cuts(text : String, columns : Int32) -> Array[Int32] {
  let out = [0]
  let mut col = 0
  let mut offset = 0
  for c in text {
    let width = if c == '\t' { 8 } else if c.to_int() >= 0x2e80 { 2 } else { 1 }
    if col > 0 && col + width > columns {
      out.push(offset)
      col = 0
    }
    offset += if c.to_int() > 65535 { 2 } else { 1 }
    col += width
  }
  out.push(offset)
  out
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
    let number = self.text(
      sc,
      row,
      () => if b.from == 0 { line.gutter } else { "" },
      size=11.0,
      color=p => {
        if line.tint < 0 {
          p.text_error
        } else if line.tint > 0 {
          p.success
        } else {
          p.text_muted
        }
      },
      format=@engine.TextFormat::new(family=Mono, align=End),
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(gutter)),
        flex_shrink: 0.0,
        margin_r: 10.0,
      },
    )
    self.driver.set_ax_hidden(number, true) |> ignore
  }
  let node = self.text(
    sc,
    row,
    () => text,
    size=12.0,
    color=p => p.text_primary,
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
let code_pitch : Double = 30.0

///|
fn Ui::code_pane(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  data : @signal.Signal[CodeRows],
  height : Double,
  gutter : Float,
  label : String,
) -> CodePane {
  let viewport = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default()
    .with_w(Pt(0.0))
    .with_h(Pt(Float::from_double(height))),
    flex_grow: 1.0,
    direction: Column,
    overflow: Clip,
  })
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
    row_h=code_pitch,
    viewport_h=height,
    () => data.get().height,
    (scope, row, r) => {
      @signal.for_each_in(
        scope,
        row,
        () => {
          if r < data.get().height {
            [data.writes().to_uint64() + 1UL]
          } else {
            []
          }
        },
        (child, _) => {
          let box = self.new_box(child, self.next_key(), layout={
            ..@engine.LayoutStyle::default().with_h(
              Pt(Float::from_double(code_pitch)),
            ),
            direction: Row,
            align_items: Center,
            pad_l: 6.0,
            gap: 4.0,
          })
          let rows = data.peek()
          if rows.controls.get(r) is Some(f) {
            f(child, box)
          } else if rows.item(r) is Some(i) {
            let id = self.code_row(child, box, rows.at(i), i, gutter)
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
  self.driver.track_virtual_list(list)
  let scroll = self.driver.watch_scroll(list.node())
  let region = self.driver.text_region(
    content,
    color=() => self.palette.get().selection(),
    items=() => {
      let rows = data.peek()
      {
        count: () => rows.count,
        key: i => {
          let b = rows.at(i)
          b.key + (i - b.item).to_uint64()
        },
        index: k => rows.index(k),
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
  self.driver.set_ax_label(content, label) |> ignore
  { list, scroll, horizontal, region, }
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
