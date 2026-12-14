///|
#derive(Eq, Debug)
pub(all) enum Color {
  Default
  Indexed(Int32)
  Rgb(Int32, Int32, Int32)
}

///|
#derive(Eq, Debug)
pub(all) struct Style {
  foreground : Color
  background : Color
  bold : Bool
  underline : Bool
  inverse : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Cell {
  character : Char
  style : Style
}

///|
let default_style : Style = {
  foreground: Default,
  background: Default,
  bold: false,
  underline: false,
  inverse: false,
}

///|
fn blank(style : Style) -> Cell {
  { character: ' ', style, }
}

///|
pub fn clamp_rows(rows : Int32) -> Int32 {
  rows.clamp(min=1, max=120)
}

///|
pub fn clamp_columns(columns : Int32) -> Int32 {
  columns.clamp(min=1, max=240)
}

///|
pub struct Terminal {
  priv mut rows : Int32
  priv mut columns : Int32
  priv mut grid : Array[Array[Cell]]
  priv mut top : Int32
  priv history : Array[String]
  priv history_limit : Int32
  priv mut history_head : Int32
  priv mut row : Int32
  priv mut col : Int32
  priv mut saved_row : Int32
  priv mut saved_col : Int32
  priv mut saved_wrap : Bool
  priv mut saved_style : Style
  priv mut wrap : Bool
  priv mut visible : Bool
  priv mut style : Style
  priv mut parser : ParseState
  priv mut utf_left : Int32
  priv mut utf_value : Int32
  priv mut utf_min : Int32
}

///|
pub fn Terminal::new(
  rows : Int32,
  columns : Int32,
  scrollback~ : Int32 = 500,
) -> Terminal {
  let rows = clamp_rows(rows)
  let columns = clamp_columns(columns)
  {
    rows,
    columns,
    grid: Array::makei(rows, _ => Array::make(columns, blank(default_style))),
    top: 0,
    history: [],
    history_limit: scrollback.clamp(min=0, max=2000),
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
    parser: Ground,
    utf_left: 0,
    utf_value: 0,
    utf_min: 0,
  }
}

///|
fn Terminal::line(self : Terminal, row : Int32) -> Array[Cell] {
  self.grid[(self.top + row) % self.rows]
}

///|
fn line_text(line : Array[Cell]) -> String {
  let mut end = line.length()
  while end > 0 && line[end - 1].character == ' ' {
    end -= 1
  }
  let text = StringBuilder()
  for col in 0..<end {
    text.write_char(line[col].character)
  }
  text.to_string()
}

///|
fn Terminal::remember(self : Terminal, line : Array[Cell]) -> Unit {
  if self.history_limit == 0 {
    return
  }
  let text = line_text(line)
  if self.history.length() < self.history_limit {
    self.history.push(text)
  } else {
    self.history[self.history_head] = text
    self.history_head = (self.history_head + 1) % self.history_limit
  }
}

///|
pub fn Terminal::screen(self : Terminal) -> Array[Array[Cell]] {
  Array::makei(self.rows, row => self.line(row).copy())
}

///|
pub fn Terminal::transcript(self : Terminal) -> Array[String] {
  let count = self.history.length()
  let lines = Array::makei(count, i => {
    self.history[(self.history_head + i) % count]
  })
  for row in 0..<self.rows {
    lines.push(line_text(self.line(row)))
  }
  lines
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
  if self.row < self.rows - 1 {
    self.row += 1
  } else {
    self.remember(self.line(0))
    self.grid[self.top] = Array::make(self.columns, blank(self.style))
    self.top = (self.top + 1) % self.rows
  }
}

///|
fn Terminal::put(self : Terminal, character : Char) -> Unit {
  if self.wrap {
    self.col = 0
    self.advance_line()
  }
  self.line(self.row)[self.col] = { character, style: self.style, }
  if self.col == self.columns - 1 {
    self.wrap = true
  } else {
    self.col += 1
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
  for col in start..<end {
    line[col] = erased
  }
}
