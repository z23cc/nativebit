///|
pub struct LogSpan {
  start : Int32
  end : Int32
  style : Style
}

///|
pub struct LogLine {
  key : UInt64
  text : String
  spans : Array[LogSpan]
}

///|
/// Completed lines occupy a ring. The unfinished line, when present, counts toward
/// the same limit. Index zero always means the oldest retained line. A key never
/// changes or gets reused. Observers invalidate a frame once per chunk, never per byte.
struct LogBuffer {
  mut decoder : Decoder
  limit : Int32
  max_columns : Int32
  ring : Array[LogLine]
  mut head : Int32
  mut next : UInt64
  cells : Array[Cell]
  mut col : Int32
  mut style : Style
  mut cached : LogLine?
  updates : Updates
}

///|
pub fn LogBuffer::new(
  line_limit~ : Int32 = 10000,
  max_columns~ : Int32 = 4096,
) -> LogBuffer {
  {
    decoder: Decoder::new(),
    limit: line_limit.max(1),
    max_columns: max_columns.clamp(min=1, max=65536),
    ring: [],
    head: 0,
    next: 1UL,
    cells: [],
    col: 0,
    style: default_style,
    cached: None,
    updates: Updates::new(),
  }
}

///|
pub fn LogBuffer::length(self : LogBuffer) -> Int32 {
  (self.ring.length() + (if self.cells.is_empty() { 0 } else { 1 })).min(
    self.limit,
  )
}

///|
pub fn LogBuffer::first_key(self : LogBuffer) -> UInt64 {
  self.next +
  (if self.cells.is_empty() { 0UL } else { 1UL }) -
  self.length().to_uint64()
}

///|
fn LogBuffer::snapshot(self : LogBuffer) -> LogLine {
  if self.cached is Some(line) {
    return line
  }
  let line = styled_line(self.next, self.cells, self.cells.length())
  self.cached = Some(line)
  line
}

///|
fn styled_line(key : UInt64, cells : Array[Cell], end : Int32) -> LogLine {
  let spans = []
  let out = StringBuilder()
  let mut offset = 0
  let mut start = 0
  for i in 0..<end {
    let c = cells[i]
    if c.width != 0 {
      out.write_char(c.character)
      out.write_string(c.suffix)
      offset += (if c.character.to_int() > 65535 { 2 } else { 1 }) +
        c.suffix.length()
    }
    if i + 1 == end || cells[i + 1].style != c.style {
      spans.push({ start, end: offset, style: c.style, })
      start = offset
    }
  }
  { key, text: out.to_string(), spans, }
}

///|
pub fn LogBuffer::line(self : LogBuffer, index : Int32) -> LogLine? {
  guard index >= 0 && index < self.length() else { return None }
  let key = self.first_key() + index.to_uint64()
  if key == self.next {
    Some(self.snapshot())
  } else {
    let distance = (self.next - key).to_int()
    Some(
      self.ring[(self.head + self.ring.length() - distance) % self.ring.length()],
    )
  }
}

///|
fn LogBuffer::put(self : LogBuffer, c : Char) -> Unit {
  if self.col < self.max_columns {
    let cell : Cell = { character: c, style: self.style, width: 1, suffix: "", }
    if self.col < self.cells.length() {
      self.cells[self.col] = cell
    } else {
      while self.cells.length() < self.col {
        self.cells.push(blank(self.style))
      }
      self.cells.push(cell)
    }
    self.cached = None
  }
  if self.col < 2147483647 {
    self.col += 1
  }
}

///|
fn LogBuffer::control(self : LogBuffer, b : Int32) -> Unit {
  match b {
    8 => self.col = (self.col - 1).max(0)
    9 =>
      for _ in 0..<(8 - self.col % 8) {
        self.put(' ')
      }
    13 => self.col = 0
    10 => {
      let line = self.snapshot()
      if self.ring.length() == self.limit {
        self.ring[self.head] = line
        self.head = (self.head + 1) % self.limit
      } else {
        self.ring.push(line)
      }
      self.next += 1UL
      self.cells.clear()
      self.col = 0
      self.cached = None
    }
    _ => ()
  }
}

///|
pub fn LogBuffer::subscribe(
  self : LogBuffer,
  changed : () -> Unit,
) -> () -> Unit {
  self.updates.add(changed)
}

///|
priv struct Updates {
  listeners : Map[Int32, () -> Unit]
  mut token : Int32
}

///|
fn Updates::new() -> Updates {
  { listeners: Map([]), token: 0, }
}

///|
fn Updates::emit(self : Updates) -> Unit {
  for f in self.listeners.values().to_array() {
    f()
  }
}

///|
fn Updates::add(self : Updates, changed : () -> Unit) -> () -> Unit {
  let id = self.token
  self.token += 1
  self.listeners[id] = changed
  () => self.listeners.remove(id)
}

///|
pub fn LogBuffer::clear(self : LogBuffer) -> Unit {
  self.decoder = Decoder::new()
  self.ring.clear()
  self.head = 0
  self.cells.clear()
  self.col = 0
  self.style = default_style
  self.cached = None
  // Even a partial line erased by CSI K may already have been published.
  self.next += 1UL
  self.updates.emit()
}

///|
pub fn LogBuffer::append(self : LogBuffer, bytes : Bytes) -> Unit {
  let sink : Sink = {
    put: c => self.put(c),
    control: b => self.control(b),
    escape: _ => (),
    osc: _ => (),
    dispatch_csi: (seq, c) => {
      if c == 'm' && !seq.question {
        self.style = sgr(self.style, seq.params)
      } else if c == 'K' && !seq.question {
        match seq.params[0] {
          0 =>
            while self.cells.length() > self.col {
              self.cells.pop() |> ignore
            }
          1 =>
            for
              i in 0..<self.cells
              .length()
              .min(self.col.min(self.max_columns) + 1) {
              self.cells[i] = blank(self.style)
            }
          2 => self.cells.clear()
          _ => ()
        }
        self.cached = None
      }
    },
  }
  for byte in bytes {
    self.decoder.consume(sink, byte.to_int())
  }
  self.updates.emit()
}

///|
pub fn LogBuffer::append_text(self : LogBuffer, text : String) -> Unit {
  self.append(@utf8.encode(text))
}

///|
pub fn LogBuffer::finish(self : LogBuffer) -> Unit {
  self.decoder.finish(c => self.put(c))
  self.updates.emit()
}
