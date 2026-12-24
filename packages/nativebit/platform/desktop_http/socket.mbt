///|
#borrow(s, config)
extern "C" fn ws_open(
  s : String,
  n : Int32,
  limit : Int32,
  timeout : Int32,
  config : Bytes,
  size : Int32,
) -> Int64 = "nb_ws_client"

///|
extern "C" fn ws_arm(h : Int64, q : Int64, ticket : Int32) = "nb_ws_arm"

///|
#borrow(len)
extern "C" fn ws_head(h : Int64, len : FixedArray[Int32]) -> Int32 = "nb_ws_head"

///|
#borrow(data)
extern "C" fn ws_copy(h : Int64, data : FixedArray[Byte]) = "nb_ws_copy"

///|
#borrow(b)
extern "C" fn ws_control(h : Int64, k : Int32, b : Bytes, n : Int32) -> Int32 = "nb_ws_control"

///|
pub fn sockets(
  bus : @desktop.Desktop,
  proxy~ : Proxy = Proxy::system(),
) -> @http.SocketPort {
  (s, limit, _, timeout) => {
    guard bus.handle != 0L else { return Err(Closed) }
    guard proxy.config is Some(cfg) else { return Err(Invalid) }
    let h = ws_open(s, s.length(), limit, timeout, cfg, cfg.length())
    guard h != -1L else { return Err(Unsupported) }
    guard h != 0L else { return Err(Network) }
    let mut live = true
    let control = (k, b : Bytes) => {
      if k == -1 {
        live = false
      }
      ws_control(h, k, b, b.length())
    }
    if bus.watch(t => {
        if live {
          ws_arm(h, bus.handle, t)
        }
        live
      })
      is Err(e) {
      control(-1, b"") |> ignore
      return Err(if e is Busy { Busy } else { Closed })
    }
    let n = FixedArray::make(1, 0)
    Ok({
      control,
      take: () => {
        let k = ws_head(h, n)
        guard k != 0 else { return None }
        let b = FixedArray::make(n[0], b'\x00')
        if n[0] > 0 {
          ws_copy(h, b)
        }
        Some((k, Bytes::from_array(b[:])))
      },
    })
  }
}
