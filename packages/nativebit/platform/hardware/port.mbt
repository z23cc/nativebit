///|
extern "C" fn start(app : Int64, k : Int32) -> Int64 = "nb_hw_start"

///|
#borrow(buf, meta)
extern "C" fn take(
  h : Int64,
  buf : FixedArray[Byte],
  meta : FixedArray[Double],
) -> Int32 = "nb_hw_take"

///|
#borrow(b)
extern "C" fn send(
  h : Int64,
  op : Int32,
  b : Bytes,
  n : Int32,
  t : Double,
) -> Bool = "nb_hw_send"

///|
extern "C" fn close(h : Int64, mask : Int32) -> Int64 = "nb_hw_close"

///|
pub fn port(app : Int64, now_ms : () -> Double) -> @hw.Port {
  {
    now_ms,
    start: (k, _, _) => {
      let mut h = start(app, k)
      guard h != 0L else { return None }
      let b = FixedArray::make(65536, b'\x00')
      let v = FixedArray::make(2, 0.0)
      Some({
        close: mask => h = close(h, mask),
        send: (op, data, t) => send(h, op, data, data.length(), t),
        take: () => {
          let c = take(h, b, v)
          guard c != 0 else { return None }
          Some((c, v[0], Bytes::makei(v[1].to_int(), i => b[i])))
        },
      })
    },
  }
}
