///|
fn open_video(src : String) -> Int32 = "host" "video_open"

///|
fn video_control(h : Int32, play : Int32, v : Double, r : Double) = "host" "video_control"

///|
fn video_seek(h : Int32, n : Int32, t : Double) = "host" "video_seek"

///|
fn video_changed(h : Int32, delay : Int32) -> Int32 = "host" "video_changed"

///|
fn video_read(h : Int32, field : Int32) -> Double = "host" "video_read"

///|
fn video_place(h : Int32, id : UInt32, gen : UInt32) -> Int32 = "host" "video_place"

///|
fn video_close(h : Int32) = "host" "video_close"

///|
/// Requires `connectVideo` in the page setup and an entry with surfaces.
pub fn web_video() -> @signal.MediaPort {
  web_media(open_video)
}

///|
fn open_track(src : String) -> Int32 = "host" "track_open"

///|
/// Uses connectVideo's document, independent of a canvas or visibility changes.
pub fn web_track() -> @signal.MediaPort {
  web_media(open_track)
}

///|
fn web_media(open : (String) -> Int32) -> @signal.MediaPort {
  {
    base: Page,
    open: (_, src, generation) => {
      let h = open(src)
      guard h != 0 else { return None }
      Some({
        control: (playing, v, r) => {
          video_control(h, if playing { 1 } else { 0 }, v, r)
        },
        seek: (n, t) => video_seek(h, n, t),
        changed: delay => video_changed(h, delay) != 0,
        sample: () => {
          let error = match video_read(h, 8).to_int() {
            0 => None
            1 => Some(@signal.MediaError::UnsupportedFormat)
            2 => Some(Network)
            3 => Some(AutoplayBlocked)
            5 => Some(LoadFailed)
            _ => Some(MissingDecoder)
          }
          let wait = video_read(h, 6)
          @signal.MediaSample::{
            generation,
            width: video_read(h, 0).to_int(),
            height: video_read(h, 1).to_int(),
            time: video_read(h, 2),
            duration: video_read(h, 3),
            completed: video_read(h, 4).to_int(),
            picture: match video_read(h, 5).to_int() {
              1 => New
              2 => Same
              _ => NoPicture
            },
            buffering: wait != 0.0,
            network_wait: wait == 2.0,
            ended: video_read(h, 7) != 0.0,
            error,
          }
        },
        place: s => video_place(h, s.id, s.gen) != 0,
        close: () => video_close(h),
      })
    },
  }
}
