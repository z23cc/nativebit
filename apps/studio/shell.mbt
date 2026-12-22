///|
priv struct Shell {
  pty : @pty.Session
  screen : @terminal.Terminal
  stream : @streams.StreamGroup[@pty.Session, Bytes, Int32, String]
  mut seq : UInt64
  mut pending : Bytes
  mut offset : Int32
  mut writable : Bool
  mut status : String
  mut rows : Int32
  mut cols : Int32
}

///|
fn Shell::new() -> Shell raise {
  let pty = @pty.Session::start(8, 90)
  let stream = @streams.StreamGroup::new(1, (session : @pty.Session) => {
    session.close()
  })
  ignore(stream.start(1, () => pty))
  {
    pty,
    stream,
    screen: @terminal.Terminal::new(8, 90),
    rows: 8,
    cols: 90,
    seq: 0UL,
    pending: b"",
    offset: 0,
    writable: true,
    status: "Local shell · Enter to run",
  }
}

///|
fn Shell::enqueue(self : Shell, line : String) -> Bool {
  guard self.writable &&
    self.stream.active() &&
    self.pty.status() is Running &&
    self.offset == self.pending.length() else {
    return false
  }
  self.pending = @utf8.encode(line + "\n")
  self.offset = 0
  true
}

///|
fn Shell::poll(self : Shell, rect : @nb.Rect?) -> Bool raise {
  guard self.stream.active() else { return false }
  // Reading can close the PTY master before the child has exited.
  let chunk = self.pty.read()
  let status = self.pty.status()
  let was_writable = self.writable
  self.writable = status is Running
  if was_writable && !self.writable {
    self.status = "Waiting for shell exit"
  }
  if self.writable && rect is Some(area) {
    let rows = @terminal.clamp_rows(((area.h - 67.0) / 16.0).to_int())
    let cols = @terminal.clamp_columns(((area.w - 24.0) / 8.0).to_int())
    if rows != self.rows || cols != self.cols {
      self.pty.resize(rows, cols)
      self.screen.resize(rows, cols)
      self.rows = rows
      self.cols = cols
    }
  }
  if self.writable && self.offset < self.pending.length() {
    self.offset += self.pty.write(self.pending, offset=self.offset)
  }
  if chunk.length() > 0 {
    self.seq += 1UL
    ignore(self.stream.post(1, Data(self.seq, chunk)))
  } else if status is Exited(code) {
    self.status = "Shell exited · " + code.to_string()
    ignore(self.stream.post(1, End(Ok(()))))
  }
  match self.stream.poll() {
    Some((_, Data(_, bytes))) => self.screen.feed(bytes)
    Some((_, End(_))) => self.screen.finish()
    _ => return was_writable != self.writable
  }
  true
}
