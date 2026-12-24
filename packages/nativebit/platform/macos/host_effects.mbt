///|
#borrow(source)
extern "C" fn nb_host_effect_open(
  app_handle : Int64,
  source : Bytes,
  len : Int32,
) -> UInt32 = "nb_host_effect_open"

///|
#borrow(reason)
extern "C" fn nb_host_effect_state(
  app_handle : Int64,
  id : UInt32,
  reason : FixedArray[Byte],
  cap : Int32,
) -> Int32 = "nb_host_effect_state"

///|
#borrow(block)
extern "C" fn nb_host_effect_draw(
  app_handle : Int64,
  id : UInt32,
  surface_id : UInt32,
  surface_gen : UInt32,
  block : FixedArray[Float],
  floats : Int32,
) -> Int32 = "nb_host_effect_draw"

///|
extern "C" fn nb_host_effect_close(app_handle : Int64, id : UInt32) = "nb_host_effect_close"

///|
/// Draws `@effect.Effect` programs with Metal (`docs/effects.md`).
struct MacosEffectPort {
  app : AppContext
  reason : FixedArray[Byte]
}

///|
pub fn MacosEffectPort::new(app : AppContext) -> MacosEffectPort {
  { app, reason: FixedArray::make(500, b'\x00'), }
}

///|
pub impl @engine.EffectPort for MacosEffectPort with fn open(self, source) {
  let bytes = @utf8.encode(source)
  nb_host_effect_open(self.app.handle, bytes, bytes.length())
}

///|
pub impl @engine.EffectPort for MacosEffectPort with fn state(self, id) {
  let cap = self.reason.length()
  match nb_host_effect_state(self.app.handle, id, self.reason, cap) {
    0 => Compiling
    1 => Ready
    code =>
      Refused(@utf8.decode_lossy(Bytes::makei(-1 - code, i => self.reason[i])))
  }
}

///|
pub impl @engine.EffectPort for MacosEffectPort with fn surface(self, w, h) {
  let s = MacosSurfacePort::new(self.app).create(w, h, storage=Private)
  if s.is_valid() {
    Some(s)
  } else {
    None
  }
}

///|
pub impl @engine.EffectPort for MacosEffectPort with fn draw(
  self,
  id,
  surface,
  block,
) {
  nb_host_effect_draw(
    self.app.handle,
    id,
    surface.id,
    surface.gen,
    block,
    block.length(),
  ) !=
  0
}

///|
pub impl @engine.EffectPort for MacosEffectPort with fn close(self, id) {
  nb_host_effect_close(self.app.handle, id)
}
