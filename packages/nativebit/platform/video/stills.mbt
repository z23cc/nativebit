///|
#borrow(src)
extern "C" fn stills_open(
  app : Int64,
  src : String,
  len : Int32,
  side : Int32,
  exact : Int32,
) -> Int64 = "nb_stills_open"

///|
extern "C" fn stills_ask(h : Int64, t : Double) = "nb_stills_ask"

///|
/// -1 while busy, else a media error code or 0 with width, height, time and duration.
#borrow(out)
extern "C" fn stills_poll(h : Int64, out : FixedArray[Double]) -> Int32 = "nb_stills_poll"

///|
#borrow(out)
extern "C" fn stills_copy(h : Int64, out : FixedArray[Byte]) = "nb_stills_copy"

///|
extern "C" fn stills_close(h : Int64) = "nb_stills_close"

///|
/// Pictures out of a file or an HTTPS address for `video_stills`, from the system's own decoder.
pub fn native_stills() -> @signal.StillPort {
  {
    base: Desktop(@env.current_dir().unwrap_or("")),
    open: (app, src, side, exact) => {
      let precise = if exact { 1 } else { 0 }
      let h = stills_open(app, src, src.length(), side, precise)
      guard h != 0L else { return None }
      let out = FixedArray::make(4, 0.0)
      Some({
        ask: t => stills_ask(h, t),
        poll: () => {
          match stills_poll(h, out) {
            -1 => None
            0 => {
              guard @engine.PixelBuffer::new(out[0].to_int(), out[1].to_int())
                is Some(picture) else {
                return Some(Err(LoadFailed))
              }
              stills_copy(h, picture.pixels)
              Some(Ok({ picture, time: out[2], duration: out[3], }))
            }
            1 => Some(Err(UnsupportedFormat))
            2 => Some(Err(Network))
            3 => Some(Err(MissingDecoder))
            _ => Some(Err(LoadFailed))
          }
        },
        close: () => stills_close(h),
      })
    },
  }
}
