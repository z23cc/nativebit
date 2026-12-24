///|
#derive(Eq, Debug)
pub(all) enum Haptic {
  Alignment
  LevelChange
  Generic
}

///|
/// True if a host accepted the request. Hardware and user preferences decide whether it is felt.
pub fn SceneDriver::haptic(self : SceneDriver, pattern : Haptic) -> Bool {
  self.haptic_output is Some(f) && f(pattern)
}

///|
pub fn SceneDriver::set_haptic_output(
  self : SceneDriver,
  output : (Haptic) -> Bool,
) -> Unit {
  self.haptic_output = Some(output)
}
