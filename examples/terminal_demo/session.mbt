///|
priv struct Demo {
  shell : @pty.Session
  terminal : @terminal.Terminal
  cell_width : Float
  mut status : @pty.Status
  mut rows : Int32
  mut columns : Int32
  mut scroll : Int32
  mut pending : Bytes
  mut pending_offset : Int32
  mut input_full : Bool
  mut changed : Bool
}

///|
fn Demo::new(
  shell : @pty.Session,
  cell_width : Float,
  rows : Int32,
  columns : Int32,
) -> Demo {
  {
    shell,
    terminal: @terminal.Terminal::new(rows, columns),
    cell_width,
    rows,
    columns,
    status: Running,
    scroll: 0,
    pending: b"",
    pending_offset: 0,
    input_full: false,
    changed: true,
  }
}

///|
fn Demo::queue(self : Demo, bytes : Bytes) -> Unit {
  if self.status != Running || bytes.is_empty() {
    return
  }
  let remaining = self.pending.length() - self.pending_offset
  if bytes.length() > 32768 - remaining {
    self.input_full = true
    self.changed = true
    return
  }
  let pending = self.pending
  let offset = self.pending_offset
  self.pending = if remaining == 0 {
    bytes
  } else {
    Bytes::makei(remaining + bytes.length(), index => {
      if index < remaining {
        pending[offset + index]
      } else {
        bytes[index - remaining]
      }
    })
  }
  self.pending_offset = 0
  if self.scroll != 0 || self.input_full {
    self.scroll = 0
    self.input_full = false
    self.changed = true
  }
}

///|
fn Demo::pump(self : Demo) -> Unit raise {
  let output = self.shell.read()
  if !output.is_empty() {
    self.terminal.feed(output)
    self.changed = true
  }
  let status = self.shell.status()
  if self.status != status {
    self.status = status
    self.changed = true
    if status is Exited(_) {
      self.terminal.finish()
    }
  }
  if status == Running && !self.pending.is_empty() {
    self.pending_offset += self.shell.write(
      self.pending,
      offset=self.pending_offset,
    )
    if self.pending_offset == self.pending.length() {
      self.pending = b""
      self.pending_offset = 0
    }
  }
}

///|
fn Demo::resize(self : Demo, rows : Int32, columns : Int32) -> Unit raise {
  if rows != self.rows || columns != self.columns {
    if self.status == Running {
      self.shell.resize(rows, columns)
    }
    self.terminal.resize(rows, columns)
    self.rows = rows
    self.columns = columns
    self.changed = true
  }
}

///|
fn Demo::history_move(self : Demo, delta : Int32) -> Unit {
  let max = self.terminal.transcript().length() - self.rows
  let position = (self.scroll + delta).clamp(min=0, max~)
  if self.scroll != position {
    self.scroll = position
    self.changed = true
  }
}
