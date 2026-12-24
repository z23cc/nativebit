///|
struct Client {
  bus : @desktop.Desktop
  live : Map[Int64, @tcp.Connection]
}

///|
#borrow(host)
extern "C" fn create(
  host : Bytes,
  port : Int32,
  mode : Int32,
  keep_alive : Bool,
) -> Int64 = "nb_tcp_new"

///|
#borrow(bytes)
extern "C" fn start(
  handle : Int64,
  op : Int32,
  bytes : Bytes,
  n : Int32,
  timeout : Int32,
  queue : Int64,
  ticket : Int32,
) = "nb_tcp_start"

///|
#borrow(dst)
extern "C" fn copy(handle : Int64, dst : FixedArray[Byte], n : Int32) = "nb_tcp_copy"

///|
extern "C" fn release(handle : Int64) = "nb_tcp_close"

///|
/// Share one client across the window. Detaching the services closes its connections.
pub fn Client::new(bus : @desktop.Desktop) -> Client {
  let client = { bus, live: Map([]), }
  bus.on_close(() => {
    for conn in client.live.values().to_array() {
      conn.close()
    }
  })
  client
}

///|
fn rejected(
  mode : @tcp.Mode,
  reason : @tcp.Failure,
  done : (Result[Unit, @tcp.Failure]) -> Unit,
) -> @tcp.Connection {
  @tcp.Connection::open(
    mode,
    { start: (_, reply) => reply(Err(reason)), close: () => (), },
    done,
  )
}

///|
/// Pass an ASCII DNS name or IP literal. Each operation gets its own deadline.
pub fn Client::connect(
  self : Client,
  host : String,
  port : Int32,
  mode : @tcp.Mode,
  done : (Result[Unit, @tcp.Failure]) -> Unit,
  timeout_ms~ : Int32 = 30000,
  keep_alive~ : Bool = false,
) -> @tcp.Connection {
  let bus = self.bus
  if bus.handle == 0L {
    return rejected(mode, Closed, done)
  }
  if host.length() < 1 ||
    host.length() > 253 ||
    port < 1 ||
    port > 65535 ||
    timeout_ms <= 0 ||
    host
    .iter()
    .any(c => !(c is ('a'..<='z' | 'A'..<='Z' | '0'..<='9' | '.' | ':' | '-'))) {
    return rejected(mode, Invalid, done)
  }
  if self.live.length() >= 64 {
    return rejected(mode, Busy, done)
  }
  let h = create(
    @utf8.encode(host + "\u0000"),
    port,
    match mode {
      Plain => 0
      Tls => 1
      StartTls => 2
    },
    keep_alive,
  )
  if h == 0L {
    return rejected(mode, Network, done)
  }
  let mut closed = false
  let wire : @tcp.Transport = {
    close: () => {
      closed = true
      self.live.remove(h)
      release(h)
    },
    start: (request, reply) => {
      let (op, bytes, n) = match request {
        Connect => (0, b"", 0)
        Read(n) => (1, b"", n)
        Write(b) => (2, b, b.length())
        Upgrade => (3, b"", 0)
        Finish => (4, b"", 0)
      }
      bus.pump.submit(
        ticket => start(h, op, bytes, n, timeout_ms, bus.handle, ticket),
        code => Ok(code),
        status => {
          if closed {
            return reply(Err(Closed))
          }
          match status {
            Err(_) => reply(Err(Busy))
            Ok(-2) => reply(Err(Timeout))
            Ok(-6) => reply(Err(Handshake))
            Ok(code) if code < 0 => reply(Err(Network))
            Ok(0) => reply(Ok(b""))
            Ok(size) => {
              let buf = FixedArray::make(size, b'\x00')
              copy(h, buf, size)
              reply(Ok(Bytes::from_array(buf[:])))
            }
          }
        },
      )
      |> ignore
    },
  }
  let s = @tcp.Connection::open(mode, wire, done)
  if !closed {
    self.live[h] = s
  }
  s
}
