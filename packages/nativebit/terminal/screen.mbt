///|
#derive(Eq, Debug)
pub(all) enum Color {
  Default
  Indexed(Int32)
  Rgb(Int32, Int32, Int32)
}

///|
#derive(Eq, Debug)
pub struct Style {
  link : String?
  foreground : Color
  background : Color
  dim : Bool
  italic : Bool
  strikethrough : Bool
  bold : Bool
  underline : Bool
  inverse : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Cell {
  width : Int32
  suffix : String
  character : Char
  style : Style
}

///|
pub fn Style::new(
  foreground~ : Color = Default,
  background~ : Color = Default,
  bold~ : Bool = false,
  dim~ : Bool = false,
  italic~ : Bool = false,
  underline~ : Bool = false,
  strikethrough~ : Bool = false,
  inverse~ : Bool = false,
) -> Style {
  {
    link: None,
    foreground,
    background,
    bold,
    dim,
    italic,
    underline,
    strikethrough,
    inverse,
  }
}

///|
let default_style : Style = Style::new()

///|
fn blank(style : Style) -> Cell {
  {
    character: ' ',
    width: 1,
    suffix: "",
    style: if style.background == Default {
      default_style
    } else {
      { ..default_style, background: style.background, }
    },
  }
}

///|
pub fn clamp_rows(rows : Int32) -> Int32 {
  rows.clamp(min=1, max=300)
}

///|
pub fn clamp_columns(columns : Int32) -> Int32 {
  columns.clamp(min=1, max=500)
}

///|
struct Terminal {
  mut rows : Int32
  mut columns : Int32
  mut main : Terminal?
  mut margin : Int32
  mut bottom : Int32
  mut insert : Bool
  mut tick : UInt64
  mut versions : Array[UInt64]
  mut cache : Array[LogLine?]
  mut title : String
  mut replies : String
  mut modes : Modes
  mut grid : Array[Array[Cell]]
  mut top : Int32
  history : Array[LogLine?]
  mut count : Int32
  mut first : UInt64
  mut used : Int32
  budget : Int32
  updates : Updates
  mut history_head : Int32
  mut row : Int32
  mut col : Int32
  mut saved_row : Int32
  mut saved_col : Int32
  mut saved_wrap : Bool
  mut saved_style : Style
  mut wrap : Bool
  mut visible : Bool
  mut style : Style
  decoder : Decoder
}

///|
pub fn Terminal::new(
  rows : Int32,
  columns : Int32,
  scrollback~ : Int32 = 10000,
  scrollback_bytes~ : Int32 = 33554432,
) -> Terminal {
  let rows = clamp_rows(rows)
  let columns = clamp_columns(columns)
  {
    rows,
    columns,
    main: None,
    margin: 0,
    bottom: rows - 1,
    insert: false,
    tick: 1UL,
    versions: Array::make(rows, 1UL),
    cache: Array::make(rows, None),
    title: "",
    replies: "",
    modes: initial_modes,
    grid: Array::makei(rows, _ => Array::make(columns, blank(default_style))),
    top: 0,
    history: Array::make(scrollback.clamp(min=0, max=100000), None),
    count: 0,
    first: 1UL,
    used: 0,
    budget: scrollback_bytes.clamp(min=0, max=33554432),
    updates: Updates::new(),
    history_head: 0,
    row: 0,
    col: 0,
    saved_row: 0,
    saved_col: 0,
    saved_wrap: false,
    saved_style: default_style,
    wrap: false,
    visible: true,
    style: default_style,
    decoder: Decoder::new(),
  }
}

///|
fn Terminal::line(self : Terminal, row : Int32) -> Array[Cell] {
  self.grid[(self.top + row) % self.rows]
}

///|
fn line_text(line : Array[Cell]) -> String {
  let mut end = line.length()
  while end > 0 &&
        line[end - 1].character == ' ' &&
        line[end - 1].suffix.is_empty() {
    end -= 1
  }
  let text = StringBuilder()
  for col in 0..<end {
    text.write_string(line[col].text())
  }
  text.to_string()
}

///|
fn terminal_line(key : UInt64, cells : Array[Cell]) -> LogLine {
  let mut end = cells.length()
  while end > 0 {
    let c = cells[end - 1]
    if !c.suffix.is_empty() ||
      c.character != ' ' ||
      c.style.background != Default ||
      c.style.inverse ||
      c.style.underline ||
      c.style.strikethrough {
      break
    }
    end -= 1
  }
  styled_line(key, cells, end)
}

///|
/// Budget text and runs together so a style change on every cell is charged too.
fn LogLine::charge(self : LogLine) -> Int32 {
  let mut cost = 64 + 4 * self.text.length() + 96 * self.spans.length()
  for span in self.spans {
    if span.style.link is Some(link) {
      cost += 4 * link.length()
    }
  }
  cost
}

///|
fn Terminal::evict(self : Terminal) -> Unit {
  let slot = self.history_head
  self.used -= self.history[slot].unwrap().charge()
  self.history[slot] = None
  self.count -= 1
  self.first += 1UL
  self.history_head = (slot + 1) % self.history.length()
}

///|
fn Terminal::remember(self : Terminal, line : Array[Cell]) -> Unit {
  if self.main is Some(_) {
    self.first += 1UL
    return
  }
  let cap = self.history.length()
  if cap == 0 || self.budget == 0 {
    self.first += 1UL
    return
  }
  let row = terminal_line(self.first + self.count.to_uint64(), line)
  let cost = row.charge()
  while self.count > 0 && (self.count == cap || self.used + cost > self.budget) {
    self.evict()
  }
  if cost > self.budget {
    self.first += 1UL
    return
  }
  self.history[(self.history_head + self.count) % cap] = Some(row)
  self.count += 1
  self.used += cost
}

///|
pub fn Terminal::history_length(self : Terminal) -> Int32 {
  self.count
}

///|
pub fn Terminal::first_key(self : Terminal) -> UInt64 {
  self.first
}

///|
pub fn Terminal::length(self : Terminal) -> Int32 {
  self.count + self.rows
}

///|
/// A snapshot from the oldest retained row through the bottom screen row.
pub fn Terminal::output_line(self : Terminal, index : Int32) -> LogLine? {
  guard index >= 0 && index < self.length() else { return None }
  let line = if index < self.count {
    self.history_line(index)
  } else {
    let row = index - self.count
    let slot = (self.top + row) % self.rows
    self.cache[slot].unwrap_or_else(() => {
      let result = terminal_line(self.first + index.to_uint64(), self.line(row))
      self.cache[slot] = Some(result)
      result
    })
  }
  Some({ ..line, spans: line.spans.copy(), })
}

///|
pub fn Terminal::subscribe(self : Terminal, changed : () -> Unit) -> () -> Unit {
  self.updates.add(changed)
}

///|
pub fn Terminal::screen(self : Terminal) -> Array[Array[Cell]] {
  Array::makei(self.rows, row => self.line(row).copy())
}

///|
fn Terminal::history_line(self : Terminal, index : Int32) -> LogLine {
  self.history[(self.history_head + index) % self.history.length()].unwrap()
}

///|
pub fn Terminal::transcript(self : Terminal) -> Array[String] {
  Array::makei(self.length(), i => {
    if i < self.count {
      self.history_line(i).text.trim_end(chars=" ").to_owned()
    } else {
      line_text(self.line(i - self.count))
    }
  })
}

///|
pub fn Terminal::cursor(self : Terminal) -> (Int32, Int32) {
  (self.row, self.col)
}

///|
pub fn Terminal::cursor_visible(self : Terminal) -> Bool {
  self.visible
}

///|
fn resize_cursor_column(
  col : Int32,
  wrap : Bool,
  columns : Int32,
) -> (Int32, Bool) {
  // Widening can bring the pending insertion point back inside the row.
  if wrap && col + 1 < columns {
    (col + 1, false)
  } else {
    (col.min(columns - 1), wrap)
  }
}

///|
pub fn Terminal::resize(self : Terminal, rows : Int32, columns : Int32) -> Unit {
  let rows = clamp_rows(rows)
  let columns = clamp_columns(columns)
  if rows == self.rows && columns == self.columns {
    return
  }
  if self.main is Some(t) {
    t.resize_grid(rows, columns)
  }
  self.resize_grid(rows, columns)
  self.updates.emit()
}

///|
fn Terminal::resize_grid(
  self : Terminal,
  rows : Int32,
  columns : Int32,
) -> Unit {
  let offset = (self.row - rows + 1).max(0)
  for row in 0..<offset {
    self.remember(self.line(row))
  }
  let grid = Array::makei(rows, row => {
    let line = Array::make(columns, blank(default_style))
    if row + offset < self.rows {
      let old = self.line(row + offset)
      for col in 0..<columns.min(self.columns) {
        line[col] = old[col]
      }
    }
    if line[columns - 1].width == 2 {
      line[columns - 1] = blank(default_style)
    }
    line
  })
  self.grid = grid
  self.top = 0
  self.rows = rows
  self.columns = columns
  self.row -= offset
  let (col, wrap) = resize_cursor_column(self.col, self.wrap, columns)
  self.col = col
  self.wrap = wrap
  self.saved_row = (self.saved_row - offset).clamp(min=0, max=rows - 1)
  let (saved_col, saved_wrap) = resize_cursor_column(
    self.saved_col,
    self.saved_wrap,
    columns,
  )
  self.saved_col = saved_col
  self.saved_wrap = saved_wrap
  self.margin = 0
  self.bottom = rows - 1
  self.cache = Array::make(rows, None)
  self.tick += 1UL
  self.versions = Array::make(rows, self.tick)
}

///|
fn Terminal::place_cursor(self : Terminal, row : Int32, col : Int32) -> Unit {
  self.row = row.clamp(min=0, max=self.rows - 1)
  self.col = col.clamp(min=0, max=self.columns - 1)
  self.wrap = false
}

///|
fn Terminal::advance_line(self : Terminal) -> Unit {
  self.wrap = false
  if self.row != self.bottom {
    self.row = (self.row + 1).min(self.rows - 1)
  } else if self.margin != 0 || self.bottom != self.rows - 1 {
    self.scroll(self.margin, 1)
  } else {
    self.remember(self.line(0))
    self.grid[self.top] = Array::make(self.columns, blank(self.style))
    self.top = (self.top + 1) % self.rows
    self.dirty(self.bottom)
  }
}

///|
fn Terminal::erase_line(
  self : Terminal,
  row : Int32,
  start : Int32,
  end : Int32,
) -> Unit {
  let line = self.line(row)
  let erased = blank(self.style)
  self.dirty(row)
  split_at(line, start, erased)
  split_at(line, end, erased)
  for col in start..<end {
    line[col] = erased
  }
}
