///|
fn host_effect_device() -> UInt32 = "host" "effect_device"

///|
fn host_effect_open(source : String) -> UInt32 = "host" "effect_open"

///|
fn host_effect_state(id : UInt32) -> Int32 = "host" "effect_state"

///|
fn host_effect_reason(id : UInt32) -> String = "host" "effect_reason"

///|
fn host_effect_draw(
  id : UInt32,
  surface : UInt32,
  gen : UInt32,
  block : String,
) -> Int32 = "host" "effect_draw"

///|
fn host_effect_close(id : UInt32) -> Unit = "host" "effect_close"

///|
/// Draws with WebGL 2, in the page's `effects.mjs`: an app that links this port needs
/// `connectEffects` in its `setup` (`docs/effects.md`).
struct WebEffectPort {
  pixels : WebPixelPort
}

///|
pub fn WebEffectPort::new() -> WebEffectPort {
  { pixels: WebPixelPort::new(), }
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn device_gen(_) {
  host_effect_device()
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn open(_, source) {
  host_effect_open(source)
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn state(_, id) {
  match host_effect_state(id) {
    0 => Compiling
    1 => Ready
    _ => Refused(host_effect_reason(id))
  }
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn surface(self, w, h) {
  @engine.PixelPort::create(self.pixels, w, h)
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn draw(
  _,
  id,
  surface,
  block,
) {
  let units = FixedArray::makei(2 * block.length(), i => {
    let bits = block[i / 2].reinterpret_as_uint()
    (if i % 2 == 0 { bits & 0xFFFFU } else { bits >> 16 }).to_uint16()
  })
  host_effect_draw(id, surface.id, surface.gen, raw_utf16(units)) != 0
}

///|
pub impl @engine.EffectPort for WebEffectPort with fn close(_, id) {
  host_effect_close(id)
}
