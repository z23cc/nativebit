///|
fn panel_send(
  mode : Int32,
  title : String,
  artist : String,
  png : String,
  n : Int32,
  mask : Int32,
  pos : Double,
  duration : Double,
  rate : Double,
) -> Int32 = "host" "panel_send"

///|
fn panel_poll() -> Double = "host" "panel_poll"

///|
pub fn panel() -> @api.PanelPort {
  {
    send: (m, t, a, b, k, p, d, r) => {
      panel_send(
        m,
        t,
        a,
        @web.pack_bytes_view_u16(b[:]),
        b.length(),
        k,
        p,
        d,
        r,
      )
    },
    poll: panel_poll,
  }
}
