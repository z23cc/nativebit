///|
priv struct Csi {
  params : Array[Int32]
  mut value : Int32
  mut intermediate : Int32
  mut question : Bool
  mut started : Bool
  mut unsupported : Bool
}

///|
priv enum ParseState {
  Ground
  EscapeStart
  EscapeIntermediate
  Charset
  ControlSequence(Csi)
  ControlString(osc~ : Bool, escaped~ : Bool)
}

///|
priv struct Decoder {
  payload : Array[Byte]
  mut length : Int32
  mut parser : ParseState
  mut utf_left : Int32
  mut utf_value : Int32
  mut utf_min : Int32
}

///|
fn Decoder::new() -> Decoder {
  {
    payload: [],
    length: 0,
    parser: Ground,
    utf_left: 0,
    utf_value: 0,
    utf_min: 0,
  }
}

///|
priv struct Sink {
  put : (Char) -> Unit
  control : (Int32) -> Unit
  osc : (Bytes) -> Unit
  escape : (Int32) -> Unit
  dispatch_csi : (Csi, Char) -> Unit
}

///|
let ascii : FixedArray[Cell] = FixedArray::makei(127, i => {
  character: i.unsafe_to_char(),
  width: 1,
  suffix: "",
  style: default_style,
})

///|
pub fn Terminal::feed(self : Terminal, bytes : Bytes) -> Unit {
  let sink : Sink = {
    put: c => self.put(c),
    control: b => self.control(b),
    osc: bytes => self.osc(bytes),
    escape: b => self.escape(b),
    dispatch_csi: (seq, c) => self.dispatch_csi(seq, c),
  }
  // In a printable run the decoder stays in Ground and only its two edges
  // can touch half of a wide glyph. Invalidate the row once per run.
  let mut i = 0
  while i < bytes.length() {
    if bytes[i] >= 32 &&
      bytes[i] < 127 &&
      self.decoder.parser is Ground &&
      self.decoder.utf_left == 0 &&
      !self.insert &&
      !self.graphics &&
      self.autowrap {
      if self.wrap {
        self.col = 0
        self.advance_line()
      }
      let line = self.line(self.row)
      let mut col = self.col
      if line[col].width == 0 {
        line[col - 1] = blank(self.style)
      }
      let plain = self.style == default_style
      while col < self.columns &&
            i < bytes.length() &&
            bytes[i] >= 32 &&
            bytes[i] < 127 {
        let cell = ascii[bytes[i].to_int()]
        line[col] = if plain { cell } else { { ..cell, style: self.style, } }
        col += 1
        i += 1
      }
      if col < self.columns && line[col].width == 0 {
        line[col] = blank(self.style)
      }
      self.wrap = col == self.columns
      self.col = col.min(self.columns - 1)
      self.dirty(self.row)
    } else {
      self.decoder.consume(sink, bytes[i].to_int())
      i += 1
    }
  }
  self.updates.emit()
}

///|
pub fn Terminal::finish(self : Terminal) -> Unit {
  self.decoder.finish(c => self.put(c))
  self.updates.emit()
}

///|
fn Decoder::finish(self : Decoder, put : (Char) -> Unit) -> Unit {
  if self.utf_left != 0 {
    put('�')
    self.utf_left = 0
  }
  self.parser = Ground
}

///|
fn Decoder::consume(self : Decoder, sink : Sink, byte : Int32) -> Unit {
  if self.utf_left != 0 {
    if byte >= 0x80 && byte <= 0xbf {
      self.utf_value = (self.utf_value << 6) | (byte & 0x3f)
      self.utf_left -= 1
      if self.utf_left == 0 {
        let value = self.utf_value
        (sink.put)(
          if value >= self.utf_min &&
            value <= 0x10ffff &&
            (value < 0xd800 || value > 0xdfff) {
            value.unsafe_to_char()
          } else {
            '�'
          },
        )
      }
      return
    }
    self.utf_left = 0
    (sink.put)('�')
  }
  if byte == 0x18 || byte == 0x1a {
    self.parser = Ground
    return
  }
  if self.parser is ControlString(osc~, escaped~) {
    if (osc && byte == 0x07) || (escaped && byte == 0x5c) {
      if osc && self.payload.length() <= 4096 {
        (sink.osc)(Bytes::from_array(self.payload))
      }
      self.parser = Ground
    } else {
      if osc && self.payload.length() <= 4096 {
        if escaped {
          self.payload.push(b'\x1b')
        }
        if byte != 0x1b {
          self.payload.push(byte.to_byte())
        }
      }
      self.parser = ControlString(osc~, escaped=byte == 0x1b)
    }
    return
  }
  if byte == 0x1b {
    self.length = 0
    self.parser = EscapeStart
    return
  }
  if byte < 0x20 || byte == 0x7f {
    (sink.control)(byte)
    return
  }
  match self.parser {
    Ground => self.print_byte(sink, byte)
    EscapeStart => self.escape(sink, byte)
    Charset => {
      self.parser = Ground
      (sink.escape)(byte + 256)
    }
    EscapeIntermediate => if byte >= 0x30 { self.parser = Ground }
    ControlSequence(csi) => self.csi_byte(sink, csi, byte)
    ControlString(_) => ()
  }
}

///|
fn Decoder::print_byte(self : Decoder, sink : Sink, byte : Int32) -> Unit {
  match byte {
    0x20..<=0x7e => (sink.put)(byte.unsafe_to_char())
    0xc2..<=0xdf => {
      self.utf_value = byte & 0x1f
      self.utf_left = 1
      self.utf_min = 0x80
    }
    0xe0..<=0xef => {
      self.utf_value = byte & 0x0f
      self.utf_left = 2
      self.utf_min = 0x800
    }
    0xf0..<=0xf4 => {
      self.utf_value = byte & 0x07
      self.utf_left = 3
      self.utf_min = 0x10000
    }
    _ => (sink.put)('�')
  }
}

///|
fn Terminal::tab(self : Terminal, step : Int32) -> Unit {
  let mut c = self.col + step
  while c > 0 && c < self.columns - 1 && !self.tabs[c] {
    c += step
  }
  self.place_cursor(self.row, c)
}

///|
fn Terminal::control(self : Terminal, byte : Int32) -> Unit {
  match byte {
    0x08 => self.place_cursor(self.row, self.col - 1)
    0x09 => self.tab(1)
    0x0a | 0x0b | 0x0c => self.advance_line()
    0x0d => self.place_cursor(self.row, 0)
    _ => ()
  }
}

///|
fn Decoder::escape(self : Decoder, sink : Sink, byte : Int32) -> Unit {
  self.parser = Ground
  match byte {
    0x28 => self.parser = Charset
    0x20..<=0x2f => self.parser = EscapeIntermediate
    0x5b =>
      self.parser = ControlSequence({
        params: [],
        value: 0,
        question: false,
        intermediate: 0,
        started: false,
        unsupported: false,
      })
    0x5d => {
      self.payload.clear()
      self.parser = ControlString(osc=true, escaped=false)
    }
    0x50 | 0x58 | 0x5e | 0x5f =>
      self.parser = ControlString(osc=false, escaped=false)
    _ => (sink.escape)(byte)
  }
}

///|
fn Terminal::escape(self : Terminal, byte : Int32) -> Unit {
  match byte {
    0x130 | 0x142 => self.graphics = byte == 0x130
    0x48 => self.tabs[self.col] = true
    0x37 => self.save_cursor()
    0x38 => self.restore_cursor()
    0x4d =>
      if self.row == self.margin {
        self.scroll(self.margin, -1)
      } else {
        self.place_cursor(self.row - 1, self.col)
      }
    0x44 => self.advance_line()
    0x45 => {
      self.col = 0
      self.advance_line()
    }
    0x63 => self.reset()
    _ => ()
  }
}

///|
fn Terminal::save_cursor(self : Terminal) -> Unit {
  self.saved_row = self.row
  self.saved_col = self.col
  self.saved_mode = (self.graphics, self.autowrap)
  self.saved_wrap = self.wrap
  self.saved_style = self.style
}

///|
fn Terminal::restore_cursor(self : Terminal) -> Unit {
  self.place_cursor(self.saved_row, self.saved_col)
  self.graphics = self.saved_mode.0
  self.autowrap = self.saved_mode.1
  self.wrap = self.saved_wrap
  self.style = self.saved_style
}

///|
fn Terminal::soft_reset(self : Terminal) -> Unit {
  self.autowrap = true
  self.graphics = false
  self.visible = true
  self.insert = false
  self.margin = 0
  self.bottom = self.rows - 1
  self.modes = initial_modes
  self.style = default_style
}

///|
fn Terminal::reset(self : Terminal) -> Unit {
  self.switch_screen(false)
  self.tabs = FixedArray::makei(500, i => i % 8 == 0)
  self.soft_reset()
  self.place_cursor(0, 0)
  self.save_cursor()
  self.clear_history()
  self.first += self.rows.to_uint64()
  self.erase_display(2)
}

///|
fn Decoder::csi_byte(
  self : Decoder,
  sink : Sink,
  csi : Csi,
  byte : Int32,
) -> Unit {
  self.length = (self.length + 1).min(4097)
  if self.length > 4096 || (csi.intermediate != 0 && byte < 0x40) {
    csi.unsupported = true
  }
  match byte {
    0x20 | 0x21 => csi.intermediate = byte
    0x40..<=0x7e => {
      self.parser = Ground
      if !csi.unsupported {
        csi.params.push(csi.value)
        (sink.dispatch_csi)(csi, byte.unsafe_to_char())
      }
    }
    0x3f if !csi.started => {
      csi.started = true
      csi.question = true
    }
    0x30..<=0x39 => {
      csi.started = true
      csi.value = (csi.value * 10 + byte - 0x30).min(9999)
    }
    0x3b => {
      csi.started = true
      if csi.params.length() == 31 {
        csi.unsupported = true
      }
      if !csi.unsupported {
        csi.params.push(csi.value)
        csi.value = 0
      }
    }
    _ => {
      csi.started = true
      csi.unsupported = true
    }
  }
}

///|
fn Terminal::dispatch_csi(self : Terminal, csi : Csi, command : Char) -> Unit {
  let value = csi.params[0]
  if csi.intermediate == 33 && command == 'p' {
    self.soft_reset()
    return
  }
  guard csi.intermediate == 0 || (csi.intermediate == 32 && command == 'q') else {
    return
  }
  if csi.question {
    if command == 'h' || command == 'l' {
      for param in csi.params {
        self.mode(param, command == 'h')
      }
    }
    return
  }
  let n = value.max(1)
  match command {
    'c' | 'n' if csi.params.length() == 1 && self.replies.length() < 1010 =>
      self.replies += match (command, value) {
        ('c', 0) => "\u001b[?1;2c"
        ('n', 5) => "\u001b[0n"
        ('n', 6) => "\u001b[\{self.row+1};\{self.col+1}R"
        _ => ""
      }
    'q' if csi.intermediate == 32 && value <= 6 =>
      self.modes = {
        ..self.modes,
        shape: match value {
          3 | 4 => Underline
          5 | 6 => Bar
          _ => Block
        },
        blink: value == 0 || value % 2 == 1,
      }
    'h' | 'l' if value == 4 => self.insert = command == 'h'
    'Z' =>
      for _ in 0..<n.min(self.columns) {
        self.tab(-1)
      }
    'g' =>
      if value == 3 {
        self.tabs.fill(false)
      } else if value == 0 {
        self.tabs[self.col] = false
      }
    'b' if self.col > 0 || self.wrap => {
      let line = self.line(self.row)
      let i = if self.wrap { self.col } else { self.col - 1 }
      let cell = if line[i].width == 0 { line[i - 1] } else { line[i] }
      for _ in 0..<n.min(self.columns) {
        self.write_cell(cell)
      }
    }
    'r' => {
      let last = csi.params.get(1).unwrap_or(0)
      let end = if last == 0 { self.rows } else { last.min(self.rows) }
      if n < end {
        self.margin = n - 1
        self.bottom = end - 1
        self.place_cursor(0, 0)
      }
    }
    'L' | 'M' if self.row >= self.margin && self.row <= self.bottom => {
      self.scroll(self.row, if command == 'L' { -n } else { n })
      self.place_cursor(self.row, 0)
    }
    'S' | 'T' => self.scroll(self.margin, if command == 'T' { -n } else { n })
    '@' | 'P' => self.shift(n, command == '@')
    'A' => self.place_cursor(self.row - n, self.col)
    'B' | 'e' => self.place_cursor(self.row + n, self.col)
    'C' | 'a' => self.place_cursor(self.row, self.col + n)
    'D' => self.place_cursor(self.row, self.col - n)
    'E' => self.place_cursor(self.row + n, 0)
    'F' => self.place_cursor(self.row - n, 0)
    'G' | '`' => self.place_cursor(self.row, n - 1)
    'd' => self.place_cursor(n - 1, self.col)
    'H' | 'f' => {
      let col = if csi.params.length() > 1 {
        csi.params[1].max(1) - 1
      } else {
        0
      }
      self.place_cursor(n - 1, col)
    }
    'J' => self.erase_display(value)
    'K' =>
      match value {
        0 => self.erase_line(self.row, self.col, self.columns)
        1 => self.erase_line(self.row, 0, self.col + 1)
        2 => self.erase_line(self.row, 0, self.columns)
        _ => ()
      }
    'X' => self.erase_line(self.row, self.col, (self.col + n).min(self.columns))
    'm' => self.style = sgr(self.style, csi.params)
    's' => self.save_cursor()
    'u' => self.restore_cursor()
    _ => ()
  }
}

///|
fn Terminal::clear_history(self : Terminal) -> Unit {
  while self.count > 0 {
    self.evict()
  }
}

///|
fn Terminal::erase_display(self : Terminal, mode : Int32) -> Unit {
  match mode {
    0 => {
      self.erase_line(self.row, self.col, self.columns)
      for row in (self.row + 1)..<self.rows {
        self.erase_line(row, 0, self.columns)
      }
    }
    1 => {
      for row in 0..<self.row {
        self.erase_line(row, 0, self.columns)
      }
      self.erase_line(self.row, 0, self.col + 1)
    }
    2 =>
      for row in 0..<self.rows {
        self.erase_line(row, 0, self.columns)
      }
    3 => self.clear_history()
    _ => ()
  }
}
