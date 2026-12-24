///|
extern "C" fn bell() -> Int32 = "nb_sound_alert"

///|
/// Opt in only in the live entry point. Never construct this in a snapshot or replay.
pub fn desktop() -> @api.Port {
  @api.Port::new(
    () => if bell() == 1 { Ok(()) } else { Err(Unsupported) },
    clips~,
    decoder~,
  )
}

///|
#borrow(bytes)
extern "C" fn pcm_open(bytes : Bytes, n : Int32) -> Int64 = "nb_pcm_open"

///|
extern "C" fn pcm_info(h : Int64, op : Int32) -> Int64 = "nb_pcm_info"

///|
#borrow(bytes)
extern "C" fn pcm_read(h : Int64, bytes : Bytes, n : Int32) -> Int32 = "nb_pcm_read"

///|
fn decoder(bytes : Bytes) -> @api.PcmSource? {
  let h = pcm_open(bytes, bytes.length())
  guard h != 0 else { return None }
  Some(
    @api.PcmSource::new(op => pcm_info(h, op), n => {
      let b = Bytes::make(n, 0)
      if pcm_read(h, b, n) == 1 {
        b
      } else {
        b""
      }
    }),
  )
}
