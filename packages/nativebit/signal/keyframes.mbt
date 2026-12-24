///|
/// Play from the current position. Times in ms must strictly increase from zero.
/// Zero plays loops. Alternate reverses every other pass. False for an empty or
/// invalid sequence, negative delay or play count, or a dead value.
pub fn MotionValue::frames(
  self : MotionValue,
  stops : Array[(Int32, Double, @engine.Ease)],
  delay_ms~ : Int32 = 0,
  plays~ : Int32 = 1,
  alternate~ : Bool = false,
  max_fps? : Int32,
  done? : (MotionEnd) -> Unit,
) -> Bool {
  guard self.live && delay_ms >= 0 else { return false }
  let x = self.read().0
  guard @engine.MotionTrack::frames(x, stops, plays~, alternate~) is Some(track) else {
    return false
  }
  self.start_track(x, Some(track), delay_ms, done, max_fps)
}

///|
/// False for a non-color property, invalid ramp, dead owner or node,
/// foreign node or conflicting writer. Stops are values, not times.
pub fn MotionValue::bind_color(
  self : MotionValue,
  node : NodeHandle,
  prop : @engine.SpringProp,
  stops : Array[(Double, @nb.Color, @engine.Ease)],
) -> Bool {
  match prop {
    Bg | BorderColor | OutlineColor | ShadowColor | TextColor => ()
    _ => return false
  }
  guard @engine.MotionRamp::new(stops) is Some(ramp) else { return false }
  self.add_binding(node, prop, (scene, id, x) => {
    scene.apply_motion_color(id, prop, ramp.color(x))
  })
}
