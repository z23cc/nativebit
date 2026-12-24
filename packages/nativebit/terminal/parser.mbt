///|
priv struct Csi {
  params : Array[Int32]
  mut value : Int32
  mut question : Bool
  mut started : Bool
  mut unsupported : Bool
}

///|
priv enum ParseState {
  Ground
  EscapeStart
  EscapeIntermediate
  ControlSequence(Csi)
  ControlString(osc~ : Bool, escaped~ : Bool)
}

///|
priv struct Decoder {
  mut parser : ParseState
  mut utf_left : Int32
  mut utf_value : Int32
  mut utf_min : Int32
}

///|
fn Decoder::new() -> Decoder {
  { parser: Ground, utf_left: 0, utf_value: 0, utf_min: 0, }
}

///|
priv struct Sink {
  put : (Char) -> Unit
  control : (Int32) -> Unit
  escape : (Int32) -> Unit
  dispatch_csi : (Csi, Char) -> Unit
}

///|
pub fn Terminal::feed(self : Terminal, bytes : Bytes) -> Unit {
  let sink : Sink = {
    put: c => self.put(c),
    control: b => self.control(b),
    escape: b => self.escape(b),
    dispatch_csi: (seq, c) => self.dispatch_csi(seq, c),
  }
  for byte in bytes {
    self.decoder.consume(sink, byte.to_int())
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
      self.parser = Ground
    } else {
      self.parser = ControlString(osc~, escaped=byte == 0x1b)
    }
    return
  }
  if byte == 0x1b {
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
fn Terminal::control(self : Terminal, byte : Int32) -> Unit {
  match byte {
    0x08 => self.place_cursor(self.row, self.col - 1)
    0x09 => self.place_cursor(self.row, (self.col / 8 + 1) * 8)
    0x0a | 0x0b | 0x0c => self.advance_line()
    0x0d => self.place_cursor(self.row, 0)
    _ => ()
  }
}

///|
fn Decoder::escape(self : Decoder, sink : Sink, byte : Int32) -> Unit {
  self.parser = Ground
  match byte {
    0x20..<=0x2f => self.parser = EscapeIntermediate
    0x5b =>
      self.parser = ControlSequence({
        params: [],
        value: 0,
        question: false,
        started: false,
        unsupported: false,
      })
    0x5d => self.parser = ControlString(osc=true, escaped=false)
    0x50 | 0x58 | 0x5e | 0x5f =>
      self.parser = ControlString(osc=false, escaped=false)
    _ => (sink.escape)(byte)
  }
}

///|
fn Terminal::escape(self : Terminal, byte : Int32) -> Unit {
  match byte {
    0x37 => self.save_cursor()
    0x38 => self.restore_cursor()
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
  self.saved_wrap = self.wrap
  self.saved_style = self.style
}

///|
fn Terminal::restore_cursor(self : Terminal) -> Unit {
  self.place_cursor(self.saved_row, self.saved_col)
  self.wrap = self.saved_wrap
  self.style = self.saved_style
}

///|
fn Terminal::reset(self : Terminal) -> Unit {
  self.style = default_style
  self.place_cursor(0, 0)
  self.save_cursor()
  self.visible = true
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
  match byte {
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
  if csi.question {
    if csi.params.contains(25) && (command == 'h' || command == 'l') {
      self.visible = command == 'h'
    }
    return
  }
  let n = value.max(1)
  match command {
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
