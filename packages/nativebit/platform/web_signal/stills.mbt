///|
fn stills_open(src : String, side : Int32, exact : Int32) -> Int32 = "host" "stills_open"

///|
fn stills_ask(h : Int32, t : Double) = "host" "stills_ask"

///|
fn stills_poll(h : Int32) -> Int32 = "host" "stills_poll"

///|
fn stills_read(h : Int32, field : Int32) -> Double = "host" "stills_read"

///|
/// The rows as BGRA8, two bytes in each code unit.
fn stills_pixels(h : Int32) -> String = "host" "stills_pixels"

///|
fn stills_close(h : Int32) = "host" "stills_close"

///|
/// Pictures out of a video for `video_stills`. Requires `connectVideo` in the page setup.
pub fn web_stills() -> @signal.StillPort {
  {
    base: Page,
    open: (_, src, side, exact) => {
      let h = stills_open(src, side, if exact { 1 } else { 0 })
      guard h != 0 else { return None }
      Some({
        ask: t => stills_ask(h, t),
        poll: () => {
          match stills_poll(h) {
            -1 => None
            0 => {
              let width = stills_read(h, 0).to_int()
              let height = stills_read(h, 1).to_int()
              guard @engine.PixelBuffer::new(width, height) is Some(picture) else {
                return Some(Err(LoadFailed))
              }
              let packed = stills_pixels(h)
              for i in 0..<packed.length() {
                let unit = packed.code_unit_at(i).to_int()
                picture.pixels[i * 2] = unit.to_byte()
                picture.pixels[i * 2 + 1] = (unit >> 8).to_byte()
              }
              let time = stills_read(h, 2)
              Some(Ok({ picture, time, duration: stills_read(h, 3), }))
            }
            1 => Some(Err(UnsupportedFormat))
            2 => Some(Err(Network))
            _ => Some(Err(LoadFailed))
          }
        },
        close: () => stills_close(h),
      })
    },
  }
}
