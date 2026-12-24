///|
extern "C" fn perform_haptic(pattern : Int32) -> Int32 = "nb_perform_haptic"

///|
fn haptic(pattern : @signal.Haptic) -> Bool {
  perform_haptic(
    match pattern {
      Alignment => 0
      LevelChange => 1
      Generic => 2
    },
  ) !=
  0
}
