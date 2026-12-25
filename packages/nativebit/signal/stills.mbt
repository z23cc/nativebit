///|
/// One picture out of a video, upright, opaque and with square pixels. `time` is the place the
/// system gave the picture for, `duration` that of the whole video. Both are in seconds, and a
/// length the system does not know is 0.
pub(all) struct Still {
  picture : @engine.PixelBuffer
  time : Double
  duration : Double
}

///|
/// One open video that is asked for one time after another. `poll` answers each `ask` once.
pub(all) struct StillReader {
  ask : (Double) -> Unit
  poll : () -> Result[Still, MediaError]?
  close : () -> Unit
}

///|
/// The host's way to pictures. `open` takes the host's handle, the source, the longest side in
/// pixels and whether the times are exact.
pub(all) struct StillPort {
  base : MediaBase
  open : (Int64, String, Int32, Bool) -> StillReader?
}

///|
/// Takes pictures out of the video at `src` without a player and without a sound. `on_still` gets
/// the index of each of the `times`, in their order and one at a time, with a picture or its
/// error. It is never called before this function returns.
///
/// Without `exact` the answer can be a key frame near the time, which is faster in a long video.
/// No side is longer than `longest_side` pixels, and a small video is not enlarged. A time before
/// the start counts as 0, one after the end gets the last picture.
///
/// The returned function cancels what is left, as the end of `scope` does. A hidden window waits,
/// and so does the fifth video at a time in a window.
pub fn SceneDriver::video_stills(
  self : SceneDriver,
  scope : Scope,
  port : StillPort,
  src : String,
  times : Array[Double],
  on_still : (Int32, Result[Still, MediaError]) -> Unit,
  longest_side~ : Int32 = 8192,
  exact~ : Bool = false,
) -> () -> Unit {
  let work = scope.child()
  let times = times.copy()
  let board = self.picture_board()
  let mut url = port.base.resolve(src)
  let mut error = MediaError::LoadFailed
  let mut reader : StillReader? = None
  let mut held = false
  let close = () => {
    let last = reader
    reader = None
    if last is Some(r) {
      (r.close)()
    }
    if held {
      held = false
      board.stills -= 1
      // One that is gone may not swallow the turn, so all of them look again.
      let queue = board.still_queue.copy()
      board.still_queue.clear()
      for look in queue {
        look()
      }
    }
  }
  work.on_cleanup(close)
  let mut next = 0
  let mut asked = false
  let mut wake = () => ()
  let limit = self.timer(work, () => {
    error = Network
    close()
    wake()
  })
  let tick = self.timer(work, () => {
    guard next < times.length() else { return work.dispose() }
    if url is Some(src) {
      if board.stills >= 4 {
        board.still_queue.push(() => if !work.is_disposed() { wake() })
        return
      }
      // The board has its host only after a frame.
      let app = if board.host is Some(h) { h.video_context } else { 0 }
      let side = longest_side.clamp(min=1, max=8192)
      url = None
      error = MissingDecoder
      held = true
      board.stills += 1
      reader = (port.open)(app, src, side, exact)
      if reader is None || work.is_disposed() {
        close()
      }
      guard !work.is_disposed() else { return }
    }
    let time = times[next]
    let answer = match reader {
      Some(r) if !time.is_nan() && !time.is_inf() => {
        if !asked {
          asked = true
          limit.start(30000)
          (r.ask)(time.max(0))
        }
        (r.poll)()
      }
      Some(_) => Some(Err(LoadFailed))
      None => Some(Err(error))
    }
    wake()
    guard answer is Some(result) else { return }
    let index = next
    next += 1
    asked = false
    limit.stop()
    if next == times.length() {
      work.dispose()
    }
    on_still(index, result)
  })
  wake = () => tick.start(16)
  wake()
  () => work.dispose()
}
