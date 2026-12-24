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
pub fn AppContext::window_port(self : AppContext) -> @signal_desktop.WindowPort {
  (id, op, v, text) => {
    self.handle != 0L &&
    v.length() == 13 &&
    window_op(self.handle, id, op, v, text, text.length()) != 0
  }
}
