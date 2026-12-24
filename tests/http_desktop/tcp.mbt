///|
fn tcp_checks(addr : Int32) -> Unit {
  let bus = @desktop.Desktop::new(f => f())
  let (drain, stop) = bus.attach(1L)
  defer stop()
  let client = @desktop_tcp.Client::new(bus)
  let mut result : Result[Unit, @tcp.Failure]? = None
  let done = r => result = Some(r)
  fn wait() -> Result[Unit, @tcp.Failure] {
    for _ in 0..<8000 {
      drain()
      if result is Some(r) {
        result = None
        return r
      }
      sleep(1000)
    }
    abort("TCP deadline")
  }
  let s = client.connect(
    "127.0.0.1",
    addr,
    Plain,
    done,
    keep_alive=true,
    timeout_ms=3000,
  )
  defer s.close()
  wait().unwrap()
  s.write(b"payload", done)
  s.write(b"extra", r => require(r is Err(Busy), "write credit"))
  wait().unwrap()
  s.finish_write(done)
  wait().unwrap()
  s.write(b"extra", r => require(r is Err(Closed), "half close"))
  let mut response = b""
  let receive = r => {
    match r {
      Ok(v) => {
        response = v
        done(Ok(()))
      }
      Err(e) => done(Err(e))
    }
  }
  s.read(receive, max_bytes=1)
  s.read(r => require(r is Err(Busy), "read credit"))
  wait().unwrap()
  require(response == b"Y", "first byte")
  s.read(receive)
  wait().unwrap()
  require(response == b"Z", "second byte")
  s.read(receive)
  wait().unwrap()
  require(response.length() == 0, "eof")
  for mode in [@tcp.Tls, StartTls] {
    let conn = client.connect("127.0.0.1", addr, mode, done, timeout_ms=3500)
    if mode is StartTls {
      wait().unwrap()
      conn.write(b"upgrade", done)
      wait().unwrap()
      conn.read(receive)
      wait().unwrap()
      require(response == b"Y", "upgrade reply")
      conn.start_tls(done)
    }
    require(wait() is Err(Handshake | Network), "untrusted TLS")
    conn.close()
  }
  let idle = client.connect("127.0.0.1", addr, Plain, done, timeout_ms=600)
  wait().unwrap()
  idle.read(receive)
  require(wait() is Err(Timeout), "read timeout")
  let cancelled = client.connect("127.0.0.1", addr, Plain, done)
  cancelled.close()
  require(wait() is Err(Closed), "cancel dial")
  println("TCP_DESKTOP_PASS")
}

///|
/// Linux has no TCP host yet, so its executable must not reach this.
pub fn run_tcp() -> Bool {
  guard @env.args() is [_, "--tcp", addr] else { return false }
  tcp_checks(addr.iter().fold(init=0, (p, c) => p * 10 + c.to_int() - 48))
  true
}
