///|
#borrow(title, artist, png)
extern "C" fn panel_send(
  app : Int64,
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
pub fn panel(app : Int64) -> @api.PanelPort {
  {
    send: (m, t, a, b, k, p, d, r) => {
      let n = b.length()
      panel_send(app, m, t, t.length(), a, a.length(), b, n, k, p, d, r)
    },
    poll: panel_poll,
  }
}
