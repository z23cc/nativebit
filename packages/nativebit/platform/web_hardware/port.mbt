///|
fn start(k : Int32, id : String, f : Int32) -> Int32 = "host" "hw_start"

///|
fn read(h : Int32) -> String = "host" "hw_read"

///|
fn meta(h : Int32) -> Double = "host" "hw_meta"

///|
fn send(h : Int32, op : Int32, b : String, n : Int32, t : Double) -> Bool = "host" "hw_send"

///|
fn close(h : Int32, mask : Int32) -> Unit = "host" "hw_close"

///|
pub fn port(now_ms : () -> Double) -> @api.Port {
  {
    now_ms,
    start: (k, id, f) => {
      let h = start(k, id, f)
      guard h != 0 else { return None }
      Some({
        close: mask => close(h, mask),
        send: (op, b, t) => {
          send(h, op, @web.pack_bytes_view_u16(b[:]), b.length(), t)
        },
        take: () => {
          let s = read(h)
          guard s.length() > 0 else { return None }
          let b = Bytes::makei(s.length() - 1, i => s[i + 1].to_byte())
          Some((s[0].to_int() - 16, meta(h), b))
        },
      })
    },
  }
}
