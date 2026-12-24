///|
extern "C" fn watch(app : Int64, win : UInt32) -> Int64 = "nb_camera_watch"

///|
#borrow(id)
extern "C" fn camera_open(
  c : Int64,
  id : String,
  len : Int32,
  w : Int32,
  h : Int32,
  fps : Int32,
  hide : Int32,
) = "nb_camera_open"

///|
extern "C" fn camera_read(c : Int64, i : Int32) -> Int32 = "nb_camera_read"

///|
#borrow(buf)
extern "C" fn camera_text(
  c : Int64,
  i : Int32,
  buf : FixedArray[Byte],
  size : Int32,
) -> Int32 = "nb_camera_text"

///|
extern "C" fn camera_attach(c : Int64, f : Int64) = "nb_camera_attach"

///|
extern "C" fn camera_stop(c : Int64) = "nb_camera_stop"

///|
extern "C" fn camera_close(c : Int64) = "nb_camera_close"

///|
pub fn native_camera() -> @signal.CameraPort {
  {
    watch: (app, win) => {
      let c = watch(app, win)
      guard c != 0L else { return None }
      let live = Ref(true)
      Some({
        open: (id, w, h, rate, hide) => {
          camera_open(c, id, id.length(), w, h, rate, if hide { 1 } else { 0 })
        },
        changed: () => camera_read(c, -1) != 0,
        read: i => camera_read(c, i),
        text: i => {
          let n = camera_text(c, i, [], 0)
          let buf = FixedArray::make(n, b'\x00')
          camera_text(c, i, buf, n) |> ignore
          @utf8.decode_lossy(Bytes::makei(n, j => buf[j]))
        },
        source: (w, h) => {
          native_frames(w, h, f => if live.val { camera_attach(c, f) })
        },
        stop: () => camera_stop(c),
        close: () => {
          live.val = false
          camera_close(c)
        },
      })
    },
  }
}
