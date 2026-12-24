///|
let receivers : Map[Int64, (Float, Float, String) -> Bool] = Map([])

///|
let promises : Ref[((UInt32, Float, Float, Int64, Int32) -> Bool)?] = Ref(None)

///|
/// Used by the desktop promises adapter to replace the process-wide hover listener.
pub fn listen_promises(
  cb : ((UInt32, Float, Float, Int64, Int32) -> Bool)?,
) -> Unit {
  promises.val = cb
}

///|
extern "C" fn owner(window : Int64) -> UInt32 = "nb_host_window_id"

///|
#borrow(id, point)
extern "C" fn peer_point(
  window : Int64,
  mode : Int32,
  x : Float,
  y : Float,
  id : FixedArray[UInt32],
  point : FixedArray[Float],
) -> Int32 = "nb_host_peer_point"

///|
pub fn drag_picker(
  window : Int64,
) -> (Int32, Float, Float) -> (Int32, UInt32, Float, Float) {
  let id = FixedArray::make(1, 0U)
  let point = FixedArray::make(2, 0.0F)
  (mode, x, y) => {
    id[0] = 0U
    let status = peer_point(window, mode, x, y, id, point)
    (status, id[0], point[0], point[1])
  }
}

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
  if n < 0 {
    return if promises.val is Some(f) && f(owner(window), x, y, ptr, n) {
      1
    } else {
      0
    }
  }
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
