///|
pub(all) enum Mode {
  Plain
  Tls
  StartTls
}

///|
pub(all) enum Failure {
  Invalid
  Closed
  Busy
  Network
  Timeout
  Handshake
}

///|
pub(all) enum Request {
  Connect
  Read(Int32)
  Write(Bytes)
  Upgrade
  Finish
}

///|
/// A transport must complete each request once while the window is alive.
pub(all) struct Transport {
  start : (Request, (Result[Bytes, Failure]) -> Unit) -> Unit
  close : () -> Unit
}

///|
struct Connection {
  mut wire : Transport?
  mut reading : Bool
  mut writing : Bool
  mut ended : Bool
  mut sent_fin : Bool
  mut upgrade : Bool
  mut preamble : Int32
}

///|
pub fn Connection::close(self : Connection) -> Unit {
  if self.wire is Some(t) {
    self.wire = None
    (t.close)()
  }
}

///|
/// Use StartTls only for a bounded plaintext negotiation.
pub fn Connection::open(
  mode : Mode,
  wire : Transport,
  done : (Result[Unit, Failure]) -> Unit,
) -> Connection {
  let s = {
    wire: Some(wire),
    reading: false,
    writing: false,
    ended: false,
    sent_fin: false,
    upgrade: mode is StartTls,
    preamble: 65536,
  }
  s.submit(Connect, result => done(result.map(_ => ())))
  s
}

///|
fn Connection::submit(
  self : Connection,
  op : Request,
  done : (Result[Bytes, Failure]) -> Unit,
) -> Unit {
  guard self.wire is Some(wire) else { return done(Err(Closed)) }
  if (op is Read(_) && self.ended) || (!(op is Read(_)) && self.sent_fin) {
    return done(Err(Closed))
  }
  // Connecting and upgrading own both directions until the protocol is ready.
  let r = op is (Read(_) | Connect | Upgrade)
  let w = !(op is Read(_))
  if (r && self.reading) || (w && self.writing) {
    return done(Err(Busy))
  }
  match op {
    Read(n) if n < 1 || n > 16384 => return done(Err(Invalid))
    Write(b) if b.length() < 1 ||
      b.length() > 16384 ||
      (self.upgrade && b.length() > self.preamble) => return done(Err(Invalid))
    Upgrade if !self.upgrade || self.ended => return done(Err(Invalid))
    Finish if self.upgrade => return done(Err(Invalid))
    _ => ()
  }
  if r {
    self.reading = true
  }
  if w {
    self.writing = true
  }
  (wire.start)(op, status => {
    if r {
      self.reading = false
    }
    if w {
      self.writing = false
    }
    if self.wire is None {
      return done(Err(Closed))
    }
    match (status, op) {
      (Err(Busy), Read(_) | Write(_) | Finish | Upgrade) => ()
      (Err(_), _) => self.close()
      (Ok(_), Upgrade) => self.upgrade = false
      (Ok(_), Finish) => self.sent_fin = true
      (Ok(data), Read(_)) if data.length() == 0 => self.ended = true
      (Ok(_), Write(b)) if self.upgrade => self.preamble -= b.length()
      _ => ()
    }
    done(status)
  })
}

///|
/// Empty bytes mark an orderly end of input. The peer can still receive.
pub fn Connection::read(
  self : Connection,
  done : (Result[Bytes, Failure]) -> Unit,
  max_bytes~ : Int32 = 16384,
) -> Unit {
  self.submit(Read(max_bytes), done)
}

///|
pub fn Connection::write(
  self : Connection,
  bytes : Bytes,
  done : (Result[Unit, Failure]) -> Unit,
) -> Unit {
  self.submit(Write(bytes), result => done(result.map(_ => ())))
}

///|
pub fn Connection::start_tls(
  self : Connection,
  done : (Result[Unit, Failure]) -> Unit,
) -> Unit {
  self.submit(Upgrade, result => done(result.map(_ => ())))
}

///|
pub fn Connection::finish_write(
  self : Connection,
  done : (Result[Unit, Failure]) -> Unit,
) -> Unit {
  self.submit(Finish, result => done(result.map(_ => ())))
}
