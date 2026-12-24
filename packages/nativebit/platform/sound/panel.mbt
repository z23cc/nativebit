///|
#borrow(title, artist, png)
extern "C" fn panel_send(
  mode : Int32,
  title : String,
  t : Int32,
  artist : String,
  a : Int32,
  png : Bytes,
  n : Int32,
  mask : Int32,
  pos : Double,
  duration : Double,
  rate : Double,
) -> Int32 = "nb_panel_send"

///|
extern "C" fn panel_poll() -> Double = "nb_panel_poll"

///|
pub fn panel() -> @api.PanelPort {
  {
    send: (m, t, a, b, k, p, d, r) => {
      panel_send(m, t, t.length(), a, a.length(), b, b.length(), k, p, d, r)
    },
    poll: panel_poll,
  }
}
