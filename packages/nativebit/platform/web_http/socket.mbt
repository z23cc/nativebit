///|
fn ws_open(s : String, limit : Int32, cap : Int32, timeout : Int32) -> Int32 = "host" "ws_open"

///|
fn ws_take(h : Int32) -> Int32 = "host" "ws_take"

///|
fn ws_data(h : Int32) -> String = "host" "ws_data"

///|
fn ws_control(h : Int32, k : Int32, b : String, n : Int32) -> Int32 = "host" "ws_control"

///|
pub fn sockets() -> @http.SocketPort {
  (s, limit, cap, timeout) => {
    guard s.split("\n").count() == 2 else { return Err(Unsupported) }
    let h = ws_open(s, limit, cap, timeout)
    guard h > 0 else { return Err(if h == 0 { Unsupported } else { Invalid }) }
    Ok({
      control: (k, b) => {
        ws_control(h, k, @web.pack_bytes_view_u16(b[:]), b.length())
      },
      take: () => {
        let k = ws_take(h)
        guard k != 0 else { return None }
        let raw = ws_data(h)
        Some(
          (
            k,
            Bytes::makei(raw.length(), i => {
              raw.code_unit_at(i).to_int().to_byte()
            }),
          ),
        )
      },
    })
  }
}
