///|
extern "C" fn new_frames(app : Int64, w : Int32, h : Int32) -> Int64 = "nb_frames_new"

///|
extern "C" fn poll_frames(f : Int64) -> Int32 = "nb_frames_poll"

///|
extern "C" fn place_frames(f : Int64, id : UInt32, gen : UInt32) -> Int32 = "nb_frames_place"

///|
extern "C" fn close_frames(f : Int64) = "nb_frames_close"

///|
/// The handle is borrowed during attach. Native producers retain it until stopped.
pub fn native_frames(
  width : Int32,
  height : Int32,
  attach : (Int64) -> Unit,
) -> @signal.FrameSource {
  {
    width,
    height,
    open: app => {
      let f = new_frames(app, width, height)
      guard f != 0L else { return None }
      attach(f)
      Some({
        ready: () => poll_frames(f) != 0,
        place: s => place_frames(f, s.id, s.gen) != 0,
        close: () => close_frames(f),
      })
    },
  }
}
