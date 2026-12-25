///|
pub(all) enum Message {
  Text(String)
  Binary(Bytes)
}

///|
pub(all) enum SocketEvent {
  Open(String?)
  Received(Message)
  End(Result[(Int32, String), Failure])
}

///|
/// One message per credit. control -2 acknowledges, -1 aborts, 0 reads
/// pending bytes, 1/2 send text/binary and 1000+ starts a close handshake.
pub(all) struct SocketWire {
  take : () -> (Int32, Bytes)?
  control : (Int32, Bytes) -> Int32
}

///|
pub type SocketPort = (String, Int32, Int32, Int32) -> Result[
  SocketWire,
  Failure,
]

///|
struct Socket {
  life : @signal.Scope
  wire : SocketWire
  receive : (SocketEvent) -> Unit
  limit : Int32
  pending : Int32
  mut opened : Bool
  mut closing : Bool
  mut ended : Bool
}

///|
fn Socket::finish(
  self : Socket,
  result : Result[(Int32, String), Failure],
) -> Unit {
  guard !self.ended else { return }
  self.ended = true
  self.life.dispose()
  (self.receive)(End(result))
}

///|
pub fn Socket::cancel(self : Socket) -> Unit {
  self.finish(Err(Closed))
}

///|
pub fn Socket::pending_bytes(self : Socket) -> Int32 {
  if self.ended {
    0
  } else {
    (self.wire.control)(0, b"")
  }
}

///|
pub fn Socket::send(self : Socket, msg : Message) -> Result[Unit, Failure] {
  guard self.opened && !self.closing && !self.ended else { return Err(Closed) }
  let (kind, data) = match msg {
    Text(t) => (1, @utf8.encode(t))
    Binary(b) => (2, b)
  }
  guard data.length() <= self.limit else { return Err(Limit) }
  guard data.length() <= self.pending - self.pending_bytes() else {
    return Err(Busy)
  }
  match (self.wire.control)(kind, data) {
    0 => Ok(())
    -9 => Err(Busy)
    _ => Err(Closed)
  }
}

///|
pub fn Socket::close(
  self : Socket,
  code~ : Int32 = 1000,
  reason~ : String = "",
) -> Result[Unit, Failure] {
  guard self.opened && !self.closing && !self.ended else { return Err(Closed) }
  let data = @utf8.encode(reason)
  guard (code == 1000 || code is (3000..<=4999)) && data.length() <= 123 else {
    return Err(Invalid)
  }
  self.closing = true
  if (self.wire.control)(code, data) == 0 {
    Ok(())
  } else {
    Err(Closed)
  }
}

///|
fn Socket::deliver(self : Socket, k : Int32, b : Bytes) -> Unit {
  if k < 0 || k == 1006 || k == 1007 {
    let e : Failure = match k {
      -2 => Timeout(Total)
      -3 => Limit
      -4 => Redirect
      -6 => Tls
      -7 | 1007 => Protocol
      -8 => Unsupported
      -9 => Busy
      -10 => ProxyAuthentication
      _ => Network
    }
    return self.finish(Err(e))
  }
  let text = if k == 2 {
    ""
  } else {
    @utf8.decode(b) catch {
      _ => return self.finish(Err(Protocol))
    }
  }
  if k >= 1000 {
    return self.finish(Ok((k, text)))
  }
  if k == 3 {
    self.opened = true
    (self.receive)(Open(if text.is_empty() { None } else { Some(text) }))
  } else if b.length() > self.limit {
    self.finish(Err(Limit))
  } else if !self.closing {
    (self.receive)(Received(if k == 1 { Text(text) } else { Binary(b) }))
  }
  if !self.ended {
    (self.wire.control)(-2, b"") |> ignore
  }
}

///|
pub fn connect(
  port : SocketPort,
  work : @signal_work.FrameWork,
  scope : @signal.Scope,
  url : String,
  receive : (SocketEvent) -> Unit,
  headers~ : Headers = [],
  protocols~ : Array[String] = [],
  max_message~ : Int32 = 8388608,
  max_pending~ : Int32 = 8388608,
  timeout_ms~ : Int32 = 30000,
) -> Result[Socket, Failure] {
  guard !scope.is_disposed() else { return Err(Closed) }
  let scheme = url.to_lower()
  guard (scheme.has_prefix("ws://") || scheme.has_prefix("wss://")) &&
    !url.contains("#") &&
    max_message > 0 &&
    max_pending > 0 &&
    timeout_ms > 0 else {
    return Err(Invalid)
  }
  let seen : Map[String, Unit] = Map([])
  for p in protocols {
    guard @signal.header_name(p[:]) && !seen.contains(p) else {
      return Err(Invalid)
    }
    seen[p] = ()
  }
  let target = "http" + url[2:].to_owned()
  let fields = headers.map(pair => pair.0 + ":" + pair.1)
  if Call::new(Method::get(), target, headers~).validate() is Err(e) {
    return Err(e)
  }
  let names = protocols.join(", ")
  guard names.length() <= 8192 else { return Err(Limit) }
  let request = [url, names, ..fields].join("\n")
  let w = match port(request, max_message, max_pending, timeout_ms) {
    Err(e) => return Err(e)
    Ok(w) => w
  }
  let life = scope.child()
  let s = {
    life,
    wire: w,
    receive,
    limit: max_message,
    pending: max_pending,
    opened: false,
    closing: false,
    ended: false,
  }
  let inbox : @streams.StreamGroup[SocketWire, (Int32, Bytes), Unit, Failure] = @streams.StreamGroup::new(
    1,
    w => (w.control)(-1, b"") |> ignore,
  )
  inbox.start(1, () => w) |> ignore
  life.on_cleanup(() => inbox.dispose())
  let mut seq = 0UL
  let mut held = false
  let ready = () => {
    if !s.ended && !held && (w.take)() is Some(item) {
      seq += 1UL
      held = inbox.post(1, Data(seq, item)) is Accepted
    }
    held
  }
  let step = () => {
    for _ in 0..<64 {
      guard !s.ended && ready() && inbox.poll() is Some((_, Data(_, (k, b)))) else {
        break
      }
      held = false
      s.deliver(k, b)
    }
  }
  guard work.on_frame(life, ready, step, while_hidden=true) else {
    life.dispose()
    return Err(Closed)
  }
  life.on_cleanup(() => s.cancel())
  Ok(s)
}
