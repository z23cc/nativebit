///|
let receivers : Map[Int64, (Float, Float, String) -> Bool] = Map([])

///|
extern "C" fn listen(
  window : Int64,
  cb : FuncRef[(Int64, Float, Float, Int64, Int32) -> Int32],
) = "nb_host_file_hover"

///|
#borrow(out)
extern "C" fn copy_types(ptr : Int64, out : FixedArray[Byte], count : Int32) = "nb_host_hover_bytes"

///|
fn hover(window : Int64, x : Float, y : Float, ptr : Int64, n : Int32) -> Int32 {
  guard receivers.get(window) is Some(cb) else { return 0 }
  let buf = FixedArray::make(n, b'\x00')
  if n > 0 {
    copy_types(ptr, buf, n)
  }
  let types = @utf8.decode(Bytes::from_array(buf)[:]) catch { _ => "" }
  if cb(x, y, types) {
    1
  } else {
    0
  }
}

///|
pub fn file_hover(
  window : Int64,
  cb : ((Float, Float, String) -> Bool)?,
) -> Unit {
  if cb is Some(f) {
    receivers[window] = f
    listen(window, fn(w, x, y, p, n) { hover(w, x, y, p, n) })
  } else {
    receivers.remove(window)
  }
}
