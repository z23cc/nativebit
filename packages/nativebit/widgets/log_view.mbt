///|
/// Follow is a property of the viewport. While paused, eviction moves the offset
/// by the height of the removed prefix and never reassigns a selected line key.
pub struct LogView {
  finder : TextFinder
  pane : CodePane
  priv epoch : @signal.Signal[Int32]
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
struct AnsiPalette {
  indexed : Array[@nb.Color]
  foreground : @nb.Color?
  background : @nb.Color?
}

///|
pub fn AnsiPalette::new(
  indexed~ : Array[@nb.Color] = [],
  foreground? : @nb.Color,
  background? : @nb.Color,
) -> AnsiPalette {
  { indexed: indexed.copy(), foreground, background, }
}

///|
fn ansi_rgb(
  c : @terminal.Color,
  fallback : @nb.Color,
  p : Palette,
  palette : AnsiPalette,
) -> @nb.Color {
  match c {
    Default => fallback
    Rgb(r, g, b) => @nb.Color::rgb(r, g, b)
    Indexed(i) if palette.indexed.get(i) is Some(color) => color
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
fn log_runs(
  line : @terminal.LogLine,
  query : String,
  p : Palette,
  palette~ : AnsiPalette = AnsiPalette::new(),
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
    let f = ansi_rgb(
      s.foreground,
      palette.foreground.unwrap_or(p.text_primary),
      p,
      palette,
    )
    let b = ansi_rgb(
      s.background,
      palette.background.unwrap_or(p.bg_surface),
      p,
      palette,
    )
    let (fg, bg) = if s.inverse { (b, f) } else { (f, b) }
    intersections(span.start, span.end, marks, (a, z, hit) => {
      let back = if hit { mix_code(bg, p.warning, 50) } else { bg }
      let ink = readable(if s.dim { mix_code(fg, back, 30) } else { fg }, back)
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
priv enum OutputSource {
  Stream(@terminal.LogBuffer)
  Screen(@terminal.Terminal)
}

///|
fn OutputSource::first_key(self : OutputSource) -> UInt64 {
  match self {
    Stream(b) => b.first_key()
    Screen(t) => t.first_key()
  }
}

///|
fn OutputSource::length(self : OutputSource) -> Int32 {
  match self {
    Stream(b) => b.length()
    Screen(t) => t.length()
  }
}

///|
fn OutputSource::line(self : OutputSource, i : Int32) -> @terminal.LogLine? {
  match self {
    Stream(b) => b.line(i)
    Screen(t) => t.output_line(i)
  }
}

///|
fn OutputSource::subscribe(
  self : OutputSource,
  changed : () -> Unit,
) -> () -> Unit {
  match self {
    Stream(b) => b.subscribe(changed)
    Screen(t) => t.subscribe(changed)
  }
}

///|
fn log_rows(
  buffer : OutputSource,
  query : String,
  columns : Int32,
  numbers : Bool,
  timestamp : ((UInt64) -> String)?,
  width : Int32,
  cache : CutCache,
  include_line : ((@terminal.LogLine) -> Bool)?,
  palette : AnsiPalette,
) -> CodeRows {
  let data = CodeRows::new(line_bits=44)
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
          Some(l) => log_runs(l, query, p, palette~)
          None => []
        }
      },
    }
  }
  if columns == 0 {
    data.width = width
  }
  if include_line is None && query.is_empty() && columns == 0 {
    data.add(first, buffer.length(), i => read(first + i.to_uint64()))
    return data
  }
  for i in 0..<buffer.length() {
    guard buffer.line(i) is Some(line) &&
      (query.is_empty() || line.text.contains(query)) else {
      continue
    }
    if include_line is Some(accept) && !accept(line) {
      continue
    }
    let key = line.key
    if columns == 0 {
      data.add(key, 1, _ => read(key))
    } else {
      let parts = cache.cuts(key, line.text, columns)
      data.add(key, parts.length() - 1, _ => read(key), cuts=parts)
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
  row_h_pt~ : Double = default_code_row_h_pt,
  line_numbers~ : Bool = false,
  timestamp? : (UInt64) -> String,
  include_line? : (@terminal.LogLine) -> Bool,
  palette~ : AnsiPalette = AnsiPalette::new(),
  filter~ : () -> String = () => "",
  soft_wrap~ : () -> Bool = () => false,
  live~ : Bool = false,
) -> LogView {
  self.output_view(
    sc,
    parent,
    key,
    Stream(buffer),
    viewport_h,
    row_h_pt,
    palette,
    line_numbers~,
    timestamp?,
    include_line?,
    filter~,
    soft_wrap~,
    live~,
  )
}

///|
/// Read-only history and screen. The application feeds and resizes the terminal.
pub fn Ui::terminal_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  terminal : @terminal.Terminal,
  viewport_h~ : Double,
  row_h_pt~ : Double = default_code_row_h_pt,
  palette~ : AnsiPalette = AnsiPalette::new(),
) -> LogView {
  let discard = () => terminal.take_replies() |> ignore
  discard()
  sc.on_cleanup(terminal.subscribe(discard))
  self.output_view(
    sc,
    parent,
    key,
    Screen(terminal),
    viewport_h,
    row_h_pt,
    palette,
  )
}

///|
fn Ui::output_view(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  buffer : OutputSource,
  viewport_h : Double,
  row_h_pt : Double,
  palette : AnsiPalette,
  line_numbers~ : Bool = false,
  timestamp? : (UInt64) -> String,
  include_line? : (@terminal.LogLine) -> Bool,
  filter~ : () -> String = () => "",
  soft_wrap~ : () -> Bool = () => false,
  live~ : Bool = false,
  input~ : Bool = false,
) -> LogView {
  let root = self.surface(sc, parent, key~, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
    flex_shrink: 0.0,
    gap: 4.0,
  })
  let sc = self.driver.physical_scope(sc, root)
  let band = self.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_h(Pt(Float::from_double(viewport_h))),
    direction: Row,
    flex_shrink: 0.0,
  })
  let width = self.driver.watch_layout(band)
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
    row_h_pt,
    gutter,
    () => {
      if input {
        self.word(TerminalOutput, "Terminal output") +
        " · Ctrl+Tab → · Ctrl+Shift+Tab ←"
      } else if buffer is Screen(_) {
        self.word(TerminalOutput, "Terminal output")
      } else {
        self.word(Log, "Log")
      }
    },
    screen=match buffer {
      Screen(t) => Some(t)
      _ => None
    },
  )
  let following = sc.signal(true)
  let finder = TextFinder::new(
    self,
    sc,
    () => pane.region.text_items(),
    Some(pane.scroll),
    log=buffer,
  )
  let dirty = sc.signal(0)
  let view : LogView = { pane, following, finder, epoch: dirty, }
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
  let cache = CutCache::new()
  let mut oldest = buffer.first_key()
  let mut last_y = 0.0
  let mut pending_y : Double? = None
  let mut last_height = 0
  let observe = () => {
    let y = pane.y()
    if y != last_y {
      let max_y = pane.list.node().scene().scroll_limits(pane.list.id()).1
      following.set_if_changed(y >= max_y) |> ignore
      last_y = y
    }
    y
  }
  sc.effect(() => {
    dirty.get() |> ignore
    pending = false
    let y = observe()
    let query = filter()
    let wrap = soft_wrap()
    let columns = if wrap {
      ((width().w - gutter - 24.0).to_double() / 7.5).to_int().max(8)
    } else {
      0
    }
    let first = buffer.first_key()
    if !wrap {
      cache.lines.clear()
    } else if first > oldest {
      if first - oldest > cache.lines.length().to_uint64() {
        cache.lines.clear()
      } else {
        while oldest < first {
          cache.lines.remove(oldest)
          oldest += 1UL
        }
      }
    }
    oldest = first
    if buffer is Screen(t) {
      widest = t.size().1
    } else if !wrap {
      if scanned < first {
        widest = 0
      }
      let start = if scanned > first { (scanned - first).to_int() } else { 0 }
      for i in start..<buffer.length() {
        if buffer.line(i) is Some(line) {
          widest = widest.max(code_columns(line.text))
        }
      }
      // A cursor can rewrite any live row. Only history is immutable.
      let stable = match buffer {
        Screen(t) => t.history_length()
        Stream(b) => (b.length() - 1).max(0)
      }
      scanned = first + stable.to_uint64()
    }
    let old = data.peek()
    let next = log_rows(
      buffer,
      query,
      columns,
      line_numbers,
      timestamp,
      if input {
        width().w.to_int()
      } else {
        widest * 8 + gutter.to_double().to_int() + 24
      },
      cache,
      include_line,
      palette,
    )
    let row = (y / pane.row_h_pt).to_int()
    if !following.peek() && old.anchor(row) is Some((line, offset)) {
      let target = next
        .locate(line, offset)
        .unwrap_or_else(() => {
          let after = last_before(next.by_key.length(), i => {
              next.by_key[i].key < line
            }) +
            1
          if next.by_key.get(after) is Some(b) {
            b.row
          } else {
            0
          }
        })
      if target != row {
        pending_y = Some(y + (target - row).to_double() * pane.row_h_pt)
      }
    }
    data.set(next)
  })
  self.driver.on_layout(band, _ => {
    let total = data.peek().height
    if pending_y is Some(y) {
      pending_y = None
      pane.scroll.set_offset(0.0, y)
    } else {
      observe() |> ignore
      if following.peek() && total != last_height {
        pane.scroll.set_offset(0.0, 1.0e12)
      }
    }
    last_y = pane.y()
    last_height = total
    false
  })
  |> ignore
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
      if following.get() {
        self.word(Following, "Following")
      } else {
        self.word(Paused, "Paused")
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
    () => self.word(JumpToLatest, "Jump to latest"),
    () => view.jump_to_latest(),
    enabled=() => !following.get(),
  )
  |> ignore
  view
}
