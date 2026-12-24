///|
/// Each three-byte entry stores the first code point of a run and two width bits.
fn cell_width(c : Char) -> Int32 {
  let n = c.to_int()
  if n < 0x80 {
    return 1
  }
  let at = (i : Int32) => {
    widths[i * 3].to_int() |
    (widths[i * 3 + 1].to_int() << 8) |
    (widths[i * 3 + 2].to_int() << 16)
  }
  let mut lo = 0
  let mut hi = widths.length() / 3
  while hi - lo > 1 {
    let mid = (hi + lo) / 2
    if at(mid) >> 2 <= n {
      lo = mid
    } else {
      hi = mid
    }
  }
  at(lo) & 3
}

///|
pub fn Cell::text(self : Cell) -> String {
  if self.width == 0 {
    ""
  } else {
    self.character.to_string() + self.suffix
  }
}

///|
fn Terminal::dirty(self : Terminal, row : Int32) -> Unit {
  self.tick += 1UL
  let i = (self.top + row) % self.rows
  self.versions[i] = self.tick
  self.cache[i] = None
}

///|
/// Compare along with the line key. A history line never changes.
pub fn Terminal::row_version(self : Terminal, index : Int32) -> UInt64 {
  if index < self.count || index >= self.length() {
    0UL
  } else {
    self.versions[(self.top + index - self.count) % self.rows]
  }
}

///|
fn Terminal::scroll(self : Terminal, first : Int32, delta : Int32) -> Unit {
  let last = self.bottom
  if first > last {
    return
  }
  let n = delta.abs().min(last - first + 1)
  for i in 0..<(last - first + 1) {
    let to = if delta > 0 { first + i } else { last - i }
    let src = if delta > 0 { to + n } else { to - n }
    let slot = (self.top + to) % self.rows
    self.grid[slot] = if src >= first && src <= last {
      self.line(src)
    } else {
      Array::make(self.columns, blank(self.style))
    }
    self.dirty(to)
  }
}

///|
/// Clear both cells when a cut runs through a wide glyph.
fn split_at(line : Array[Cell], at : Int32, space : Cell) -> Unit {
  if at > 0 && at < line.length() && line[at].width == 0 {
    line[at - 1] = space
    line[at] = space
  }
}

///|
fn Terminal::shift(self : Terminal, n : Int32, insert : Bool) -> Unit {
  let line = self.line(self.row)
  let start = self.col
  let count = n.min(self.columns - start)
  let space = blank(self.style)
  split_at(line, start, space)
  split_at(
    line,
    if insert {
      self.columns - count
    } else {
      start + count
    },
    space,
  )
  for i in 0..<(self.columns - start) {
    let col = if insert { self.columns - 1 - i } else { start + i }
    let from = if insert { col - count } else { col + count }
    line[col] = if from >= start && from < self.columns {
      line[from]
    } else {
      space
    }
  }
  self.dirty(self.row)
}

///|
fn Terminal::write_cell(self : Terminal, cell : Cell) -> Unit {
  if !self.autowrap && self.col + cell.width > self.columns {
    return
  }
  if self.autowrap && (self.wrap || self.col + cell.width > self.columns) {
    self.col = 0
    self.advance_line()
  }
  if self.insert {
    self.shift(cell.width, true)
  }
  let line = self.line(self.row)
  if line[self.col].width == 0 {
    line[self.col - 1] = blank(self.style)
  }
  let end = self.col + cell.width
  if end < self.columns && line[end].width == 0 {
    line[end] = blank(self.style)
  }
  line[self.col] = cell
  if cell.width == 2 {
    line[self.col + 1] = { ..cell, character: ' ', suffix: "", width: 0, }
  }
  self.dirty(self.row)
  self.wrap = self.autowrap && end == self.columns
  self.col = end.min(self.columns - 1)
}

///|
fn Terminal::put(self : Terminal, character : Char) -> Unit {
  let character = if self.graphics && character >= '`' && character <= '~' {
    "◆▒␉␌␍␊°±␤␋┘┐┌└┼⎺⎻─⎼⎽├┤┴┬│≤≥π≠£·"[character.to_int() -
    96]
    .to_int()
    .unsafe_to_char()
  } else {
    character
  }
  let width = cell_width(character)
  if character.to_int() >= 0x300 && (self.col > 0 || self.wrap) {
    let line = self.line(self.row)
    let end = if self.wrap { self.columns } else { self.col }
    let start = if line[end - 1].width == 0 { end - 2 } else { end - 1 }
    let cell = line[start]
    let flag = (c : Char) => c.to_int() >= 0x1f1e6 && c.to_int() <= 0x1f1ff
    let pair = flag(character) && flag(cell.character) && cell.suffix.is_empty()
    if width == 0 ||
      pair ||
      (cell.suffix.has_suffix("\u200d") && character.to_int() >= 0x2300) {
      if cell.suffix.length() >= 31 && cell.suffix.iter().count() >= 31 {
        return
      }
      let wide = cell.width == 2 || pair || character == '\ufe0f' || width == 2
      if wide && start == self.columns - 1 && self.columns > 1 {
        line[start] = blank(self.style)
        self.dirty(self.row)
      }
      self.place_cursor(self.row, start)
      let insert = self.insert
      self.insert = false
      self.write_cell({
        ..cell,
        suffix: cell.suffix + character.to_string(),
        width: if wide {
          self.columns.min(2)
        } else {
          1
        },
      })
      self.insert = insert
      return
    }
  }
  if width > 0 {
    self.write_cell({
      character,
      style: self.style,
      width: width.min(self.columns),
      suffix: "",
    })
  }
}
