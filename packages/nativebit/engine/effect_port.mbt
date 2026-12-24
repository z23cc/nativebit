///|
#derive(Eq, Debug)
pub(all) enum EffectState {
  Compiling
  Ready
  /// The device takes no such program, now or later, and this is what its compiler says.
  Refused(String)
}

///|
/// Draws the programs of `@effect.Effect` into surfaces, on the UI thread. The window that has one
/// opens each source once and closes what it no longer needs.
pub(open) trait EffectPort {
  /// Moves when the device is lost and when it is back, which wakes the window: every program is
  /// gone then. 0 where `PixelPort::device_gen` tells as much.
  fn device_gen(Self) -> UInt32 = _
  /// Starts to compile a source aside and answers its id. 0 is no device, which is asked again only
  /// for another device. The window is woken when the state of a program changes.
  fn open(Self, String) -> UInt32
  fn state(Self, UInt32) -> EffectState
  /// A surface `draw` can fill. `PixelPort` resizes and releases it.
  fn surface(Self, Int32, Int32) -> SurfaceRef?
  /// Fills the surface with straight alpha. `false` when nothing was drawn, as while every buffer
  /// of it is on its way to the screen.
  fn draw(Self, UInt32, SurfaceRef, FixedArray[Float]) -> Bool
  /// Also while it compiles.
  fn close(Self, UInt32) -> Unit
}

///|
impl EffectPort with fn device_gen(_) {
  0U
}
