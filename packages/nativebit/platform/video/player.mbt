///|
#borrow(src)
extern "C" fn open_player(app : Int64, src : String, len : Int32) -> Int64 = "nb_video_open"

///|
extern "C" fn control(
  handle : Int64,
  play : Int32,
  volume : Double,
  rate : Double,
) = "nb_video_control"

///|
extern "C" fn seek(handle : Int64, n : Int32, t : Double) = "nb_video_seek"

///|
extern "C" fn changed(handle : Int64, delay : Int32) -> Int32 = "nb_video_changed"

///|
#borrow(out)
extern "C" fn sample(handle : Int64, out : FixedArray[Double]) -> Int32 = "nb_video_sample"

///|
extern "C" fn place(handle : Int64, id : UInt32, gen : UInt32) -> Int32 = "nb_video_place"

///|
extern "C" fn close(handle : Int64) = "nb_video_close"

///|
/// The desktop player's callbacks only update their own handle. Samples and
/// texture publication are pulled synchronously by that generation's owner.
pub fn native_video() -> @signal.MediaPort {
  media_port(open_player)
}

///|
#borrow(src)
extern "C" fn open_track(app : Int64, src : String, len : Int32) -> Int64 = "nb_track_open"

///|
pub fn native_track() -> @signal.MediaPort {
  media_port(open_track)
}

///|
fn media_port(open : (Int64, String, Int32) -> Int64) -> @signal.MediaPort {
  {
    base: Desktop(@env.current_dir().unwrap_or("")),
    open: (app, src, generation) => {
      let h = open(app, src, src.length())
      guard h != 0L else { return None }
      let out = FixedArray::make(8, 0.0)
      Some({
        control: (playing, v, r) => {
          control(h, if playing { 1 } else { 0 }, v, r)
        },
        seek: (n, t) => seek(h, n, t),
        changed: delay => changed(h, delay) != 0,
        sample: () => {
          let error = match sample(h, out) {
            0 => None
            1 => Some(@signal.MediaError::UnsupportedFormat)
            2 => Some(Network)
            5 => Some(LoadFailed)
            6 => Some(NoAudioDevice)
            _ => Some(MissingDecoder)
          }
          @signal.MediaSample::{
            generation,
            width: out[0].to_int(),
            height: out[1].to_int(),
            time: out[2],
            duration: out[3],
            completed: out[4].to_int(),
            picture: match out[5].to_int() {
              1 => New
              2 => Same
              _ => NoPicture
            },
            buffering: out[6] != 0.0,
            network_wait: out[6] == 2.0,
            ended: out[7] != 0.0,
            error,
          }
        },
        place: s => place(h, s.id, s.gen) != 0,
        close: () => close(h),
      })
    },
  }
}
