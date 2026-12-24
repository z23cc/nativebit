///|
extern "C" fn bell() -> Int32 = "nb_sound_alert"

///|
/// Opt in only in the live entry point. Never construct this in a snapshot or replay.
pub fn desktop() -> @api.Port {
  @api.Port::new(
    () => if bell() == 1 { Ok(()) } else { Err(Unsupported) },
    clips~,
  )
}
