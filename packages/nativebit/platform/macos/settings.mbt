///|
#borrow(v, text)
extern "C" fn window_op(
  app : Int64,
  id : UInt32,
  op : Int32,
  v : FixedArray[Double],
  text : String,
  len : Int32,
) -> Int32 = "nb_host_window_op"

///|
fn AppContext::window_port(self : AppContext) -> @signal_desktop.WindowPort {
  (id, op, v, text) => {
    self.handle != 0L &&
    v.length() == 14 &&
    window_op(self.handle, id, op, v, text, text.length()) != 0
  }
}

///|
fn install_dictionary(
  driver : @signal.SceneDriver,
  id : UInt32,
  port : @signal_desktop.WindowPort,
) -> Unit {
  driver.set_dictionary((text, x, y, face, size, menu) => {
    let v = FixedArray::make(14, 0.0)
    v[0] = x.to_double()
    v[1] = y.to_double()
    v[2] = face.to_double()
    v[3] = size.to_double()
    v[4] = text.length().to_double()
    port(id, 24, v, text + menu) |> ignore
  })
}
