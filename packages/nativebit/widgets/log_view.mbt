///|
/// Follow is a property of the viewport. While paused, eviction moves the offset
/// by the height of the removed prefix and never reassigns a selected line key.
pub struct LogView {
  pane : CodePane
  priv following : @signal.Signal[Bool]
}

///|
pub fn LogView::follows_end(self : LogView) -> Bool {
  self.following.get()
}

///|
pub fn LogView::jump_to_latest(self : LogView) -> Unit {
  self.following.set(true)
  self.pane.scroll.set_offset(0.0, 1.0e12)
}

///|
fn ansi_rgb(
  c : @terminal.Color,
  fallback : @nb.Color,
  p : Palette,
) -> @nb.Color {
  match c {
    Default => fallback
    Rgb(r, g, b) => @nb.Color::rgb(r, g, b)
    Indexed(i) if i < 16 => {
      let base = match i % 8 {
        0 => @nb.Color::rgb(24, 27, 35)
        1 => p.text_error
        2 => p.success
        3 => p.warning
        4 => p.info
        5 => @nb.Color::rgb(179, 91, 194)
        6 => @nb.Color::rgb(15, 161, 174)
        _ => @nb.Color::rgb(230, 232, 240)
      }
      if i >= 8 {
        mix_code(base, @nb.Color::rgb(255, 255, 255), 26)
      } else {
        base
      }
    }
    Indexed(i) if i < 232 => {
      let channel = (n : Int32) => if n == 0 { 0 } else { 55 + 40 * n }
      let v = i - 16
      @nb.Color::rgb(channel(v / 36), channel(v / 6 % 6), channel(v % 6))
    }
    Indexed(i) => {
      let v = 8 + (i - 232) * 10
      @nb.Color::rgb(v, v, v)
    }
  }
}

///|
fn luma(c : @nb.Color) -> Int32 {
  (c.r() * 299 + c.g() * 587 + c.b() * 114) / 1000
}

///|
fn log_runs(
  line : @terminal.LogLine,
  query : String,
  p : Palette,
) -> Array[@engine.TextRun] {
  let marks = []
  if !query.is_empty() {
    let mut at = 0
    while at < line.text.length() {
      guard line.text[at:].find(query) is Some(d) else { break }
      marks.push((at + d, at + d + query.length()))
      at += d + query.length()
    }
  }
  let result = []
  for span in line.spans {
    let s = span.style
    let f = ansi_rgb(s.foreground, p.text_primary, p)
    let b = ansi_rgb(s.background, p.bg_surface, p)
    let (fg, bg) = if s.inverse { (b, f) } else { (f, b) }
    intersections(span.start, span.end, marks, (a, z, hit) => {
      let back = if hit { mix_code(bg, p.warning, 50) } else { bg }
      let contrast = if luma(back) > 128 {
        @nb.Color::rgb(0, 0, 0)
      } else {
        @nb.Color::rgb(255, 255, 255)
      }
      let mut ink = if s.dim { mix_code(fg, back, 30) } else { fg }
      while (luma(ink) - luma(back)).abs() < (if s.dim { 72 } else { 105 }) {
        ink = mix_code(ink, contrast, 25)
      }
      result.push(
        @engine.TextRun::new(
          a,
          z,
          color=ink,
          background=if back == p.bg_surface {
            @nb.Color::transparent()
          } else {
            back
          },
          weight=if s.bold { Bold } else { Regular },
          italic=s.italic,
          underline=s.underline,
          strikethrough=s.strikethrough,
        ),
      )
    })
  }
  result
}

///|
fn log_rows(
  buffer : @terminal.LogBuffer,
  query : String,
  columns : Int32,
  numbers : Bool,
  timestamp : ((UInt64) -> String)?,
  width : Int32,
) -> CodeRows {
  let data = CodeRows::new()
  let first = buffer.first_key()
  let read = (key : UInt64) => {
    let line = buffer.line((key - buffer.first_key()).to_int())
    let gutter = match timestamp {
      Some(f) => f(key)
      None => if numbers { key.to_string() } else { "" }
    }
    CodeLine::{
      text: match line {
        Some(l) => l.text
        None => ""
      },
      label: gutter,
      gutter,
      tint: 0,
      runs: p => {
        match line {
          Some(l) => log_runs(l, query, p)
          None => []
        }
      },
    }
  }
  if columns == 0 {
    data.width = width
  }
  if query.is_empty() && columns == 0 {
    data.add(first, buffer.length(), i => read(first + i.to_uint64()))
    return data
  }
  for i in 0..<buffer.length() {
    guard buffer.line(i) is Some(line) &&
      (query.is_empty() || line.text.contains(query)) else {
      continue
    }
    let key = line.key
    if columns == 0 {
      data.add(key, 1, _ => read(key))
    } else {
      let parts = cuts(line.text, columns)
      for j in 0..<(parts.length() - 1) {
        data.add(
          (key << 20) + parts[j].to_uint64(),
          1,
          _ => read(key),
          from=parts[j],
          to=parts[j + 1],
        )
      }
    }
  }
  data
}

///|
pub fn Ui::log_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  buffer : @terminal.LogBuffer,
  viewport_h~ : Double,
  line_numbers~ : Bool = false,
  timestamp? : (UInt64) -> String,
  filter~ : () -> String = () => "",
  soft_wrap~ : Bool = false,
  live~ : Bool = false,
) -> LogView {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  let band = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(viewport_h))),
    direction: Row,
    flex_shrink: 0.0,
  })
  let width = self.driver.watch_node_size(band)
  let gutter : Float = if timestamp is Some(_) {
    90.0
  } else if line_numbers {
    50.0
  } else {
    0.0
  }
  let data = sc.signal(CodeRows::new())
  let pane = self.code_pane(
    sc,
    band,
    self.next_key(),
    data,
    viewport_h,
    gutter,
    "Log",
  )
  let following = sc.signal(true)
  let view : LogView = { pane, following, }
  let dirty = sc.signal(0)
  let mut pending = false
  sc.on_cleanup(
    buffer.subscribe(() => {
      if !pending {
        pending = true
        dirty.set(dirty.peek() + 1)
      }
    }),
  )
  let mut widest = 0
  let mut scanned = 0UL
  let mut previous = ""
  sc.effect(() => {
    dirty.get() |> ignore
    pending = false
    let query = filter()
    let columns = if soft_wrap {
      ((width().0 - gutter - 24.0).to_double() / 7.5).to_int().max(8)
    } else {
      0
    }
    let first = buffer.first_key()
    if !soft_wrap {
      let start = if scanned > first { (scanned - first).to_int() } else { 0 }
      for i in start..<buffer.length() {
        if buffer.line(i) is Some(line) {
          widest = widest.max(line.text.length())
        }
      }
      scanned = first + (buffer.length() - 1).max(0).to_uint64()
    }
    let old = data.peek()
    let next = log_rows(
      buffer,
      query,
      columns,
      line_numbers,
      timestamp,
      widest * 8 + gutter.to_double().to_int() + 24,
    )
    if !following.peek() && query == previous && !old.blocks.is_empty() {
      let y = sc.graph().untrack(() => pane.scroll.offset().1)
      let row = (y / code_pitch).to_int()
      if old.item(row) is Some(index) {
        let b = old.at(index)
        let target = next
          .index(b.key + (index - b.item).to_uint64())
          .unwrap_or(0)
        pane.scroll.set_offset(0.0, (target - row).to_double() * code_pitch + y)
      }
    }
    previous = query
    data.set(next)
  })
  let mut last_height = -1.0
  sc.effect(() => {
    let height = pane.scroll.content().1
    let at_end = pane.scroll.at_edge().3
    if height != last_height && following.peek() {
      pane.scroll.set_offset(0.0, 1.0e12)
      pane.list.converge() |> ignore
    } else {
      following.set_if_changed(at_end) |> ignore
    }
    last_height = height
  })
  let bar = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
    align_items: Center,
    gap: 8.0,
  })
  let status = self.text(
    sc,
    bar,
    () => {
      let n = data.get().count
      if following.get() {
        "Following · \{n}"
      } else {
        "Paused · \{n}"
      }
    },
    size=12.0,
    color=p => p.text_muted,
    layout={ ..@engine.LayoutStyle::default(), flex_grow: 1.0, },
  )
  if live {
    self.driver.set_ax_role(status, Some(Status)) |> ignore
  }
  self.button(
    sc,
    bar,
    self.next_key(),
    () => "Jump to latest",
    () => view.jump_to_latest(),
    enabled=() => !following.get(),
  )
  |> ignore
  view
}
