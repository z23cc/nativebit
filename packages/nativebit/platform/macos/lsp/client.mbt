///|
struct Client {
  scope : @signal.Scope
  child : @process.Child
  available : () -> Bool
  incoming : () -> @process.Event?
  out : @deque.Deque[Bytes]
  mut queued : Int32
  mut writable : Bool
  input : @buffer.Buffer
  mut header : Int32
  mut total : Int32
}

///|
#borrow(path)
extern "C" fn access(path : Bytes, mode : Int32) -> Int32 = "access"

///|
pub fn Client::start(executable : String, root : String) -> Client? {
  guard executable.has_prefix("/") &&
    !executable.contains("\u0000") &&
    access(@utf8.encode(executable + "\u0000"), 1) == 0 else {
    return None
  }
  let mut step : (() -> Unit)? = None
  let mut event : @process.Event? = None
  let bus = @desktop.Desktop::new(f => step = Some(f))
  let (drain, close) = bus.attach(0L)
  let scope = @signal.Scope::root(@signal.Graph::new())
  scope.on_cleanup(() => {
    step = None
    close()
  })
  guard @native.processes(bus).spawn(
      scope,
      executable,
      ["--stdio"],
      e => event = Some(e),
      cwd=root,
      max_bytes=9223372036854775807L,
    )
    is Ok(child) else {
    scope.dispose()
    return None
  }
  // Only poll runs the posted callback. Running it also arms the next event.
  let available = () => {
    drain()
    step is Some(_)
  }
  let incoming = () => {
    guard step is Some(f) else { return None }
    step = None
    f()
    let value = event
    event = None
    value
  }
  Some({
    scope,
    child,
    available,
    incoming,
    out: @deque.Deque([]),
    queued: 0,
    writable: true,
    input: @buffer.Buffer(),
    header: 0,
    total: 0,
  })
}

///|
fn Client::flush(self : Client) -> Unit {
  if self.writable && self.out.pop_front() is Some(data) {
    self.queued -= data.length()
    self.writable = false
    if !(self.child.write)(data) {
      self.close()
    }
  }
}

///|
pub fn Client::send(self : Client, body : String) -> Bool {
  guard self.alive() && !body.is_empty() && body.length() <= 8388608 else {
    return false
  }
  let bytes = @utf8.encode(body)
  let frame = @utf8.encode("Content-Length: \{bytes.length()}\r\n\r\n") + bytes
  guard bytes.length() <= 8388608 && self.queued + frame.length() <= 16777216 else {
    return false
  }
  self.queued += frame.length()
  for i = 0; i < frame.length(); i = i + 65536 {
    self.out.push_back(frame[i:(i + 65536).min(frame.length())].to_owned())
  }
  self.flush()
  self.alive()
}

///|
fn content_length(bytes : BytesView) -> Int32 {
  let header = @utf8.decode(bytes) catch { _ => return 0 }
  if header.contains("\u0000") {
    return 0
  }
  let mut length = 0
  for line in header.split("\r\n") {
    guard line.split_once(":") is Some((key, value)) else { return 0 }
    if key.to_owned().to_lower() == "content-length" {
      if length != 0 {
        return 0
      }
      for c in value.trim(chars=" \t") {
        guard c.is_ascii_digit() else { return 0 }
        length = length * 10 + c.to_int() - 48
        if length > 8388608 {
          return 0
        }
      }
      if length == 0 {
        return 0
      }
    }
  }
  length
}

///|
fn Client::complete(self : Client) -> Bool {
  if self.header == 0 && self.input.length() >= 4 {
    let data = self.input.to_bytes()
    guard data.find(b"\r\n\r\n") is Some(n) && n <= 8188 else {
      if data.length() >= 8192 {
        self.close()
      }
      return false
    }
    let size = content_length(data[:n])
    if size == 0 {
      self.close()
      return false
    }
    self.header = n + 4
    self.total = self.header + size
  }
  self.total > 0 && self.input.length() >= self.total
}

///|
pub fn Client::ready(self : Client) -> Bool {
  self.alive() && (self.complete() || (self.available)())
}

///|
pub fn Client::poll(self : Client) -> String? {
  guard self.ready() else { return None }
  if !self.complete() {
    match (self.incoming)() {
      Some(Stdout(bytes)) => self.input.write_bytesview(bytes[:])
      Some(Writable) => {
        self.writable = true
        self.flush()
      }
      Some(Stderr(_)) => ()
      _ => self.close()
    }
    guard self.complete() else { return None }
  }
  let data = self.input.to_bytes()
  let body = @utf8.decode(data[self.header:self.total]) catch {
    _ => {
      self.close()
      return None
    }
  }
  self.input.reset()
  self.input.write_bytesview(data[self.total:])
  self.header = 0
  self.total = 0
  Some(body)
}

///|
pub fn Client::alive(self : Client) -> Bool {
  !self.scope.is_disposed()
}

///|
pub fn Client::close(self : Client) -> Unit {
  self.scope.dispose()
  self.input.reset()
  self.out.clear()
}
