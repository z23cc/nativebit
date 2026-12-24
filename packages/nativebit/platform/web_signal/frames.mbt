///|
fn new_frames(w : Int32, h : Int32) -> Int32 = "host" "frames_new"

///|
fn poll_frames(f : Int32) -> Int32 = "host" "frames_poll"

///|
fn place_frames(f : Int32, id : UInt32, gen : UInt32) -> Int32 = "host" "frames_place"

///|
fn close_frames(f : Int32) = "host" "frames_close"

///|
/// Offer VideoFrame or ImageBitmap through the owning connectVideo adapter.
pub fn web_frames(
  width : Int32,
  height : Int32,
  attach : (Int32) -> Unit,
) -> @signal.FrameSource {
  {
    width,
    height,
    open: _ => {
      let f = new_frames(width, height)
      guard f != 0 else { return None }
      attach(f)
      Some({
        ready: () => poll_frames(f) != 0,
        place: s => place_frames(f, s.id, s.gen) != 0,
        close: () => close_frames(f),
      })
    },
  }
}
