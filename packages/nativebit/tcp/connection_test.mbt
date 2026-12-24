///|
test "a stalled reader does not block writes, upgrading waits for both" {
  let replies : Array[(Result[Bytes, @tcp.Failure]) -> Unit] = []
  let mut closed = 0
  let s = @tcp.Connection::open(
    StartTls,
    { start: (_, reply) => replies.push(reply), close: () => closed += 1, },
    r => r.unwrap(),
  )
  let mut busy = 0
  let rejected = r => if r is Err(@tcp.Busy) { busy += 1 }
  s.write(b"x", rejected)
  replies[0](Ok(b""))
  let mut got = b""
  s.read(r => got = r.unwrap())
  s.write(b"hello", r => r.unwrap())
  s.write(b"x", rejected)
  s.start_tls(rejected)
  replies[2](Ok(b""))
  s.start_tls(rejected)
  replies[1](Ok(b"yes"))
  assert_eq(got, b"yes")
  assert_eq(busy, 4)
  s.start_tls(r => r.unwrap())
  replies[3](Ok(b""))
  let mut invalid = false
  s.start_tls(r => invalid = r is Err(Invalid))
  assert_true(invalid)
  s.finish_write(r => r.unwrap())
  replies[4](Ok(b""))
  let mut denied = 0
  s.write(b"x", r => if r is Err(Closed) { denied += 1 })
  s.read(r => if r is Err(Closed) { denied += 1 })
  s.close()
  s.close()
  replies[5](Ok(b"late"))
  assert_eq(denied, 2)
  assert_eq(closed, 1)
}

///|
test "limit checks, EOF and failed TLS never allow a plaintext retry" {
  let mut closes = 0
  let mut sends = 0
  let wire : @tcp.Transport = {
    start: (op, done) => {
      match op {
        Upgrade => done(Err(Handshake))
        Write(_) => {
          sends += 1
          done(Ok(b""))
        }
        _ => done(Ok(b""))
      }
    },
    close: () => closes += 1,
  }
  let s = @tcp.Connection::open(StartTls, wire, r => r.unwrap())
  let mut invalid = 0
  for n in [0, 16385] {
    s.read(r => if r is Err(Invalid) { invalid += 1 }, max_bytes=n)
    s.write(Bytes::make(n, 0), r => if r is Err(Invalid) { invalid += 1 })
  }
  for _ in 0..<4 {
    s.write(Bytes::make(16384, 1), r => r.unwrap())
  }
  s.write(b"x", r => if r is Err(Invalid) { invalid += 1 })
  assert_eq(invalid, 5)
  s.start_tls(_ => ())
  s.write(b"plaintext", _ => ())
  assert_eq(closes, 1)
  assert_eq(sends, 4)
  let p = @tcp.Connection::open(Plain, wire, r => r.unwrap())
  p.read(r => ignore(r.unwrap()))
  p.write(b"reply", r => r.unwrap())
  assert_eq(sends, 5)
  p.close()
}
