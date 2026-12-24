///|
/// Reserve the rotation channel for a complete pose sampled before encoding.
pub fn MotionValue::bind_pose(
  self : MotionValue,
  node : NodeHandle,
  pose : (Double) -> @engine.Pose,
) -> Bool {
  let ext = self.ext
  let mut previous : @engine.Pose? = None
  let mut fade : (UInt64, @engine.Pose)? = None
  guard self.add_binding(node, Rotate, (s, id, x) => {
    let next = pose(x)
    let still = ext.reduced_motion()
    let now = (ext.clock)()
    if still && previous is Some(old) && next != old {
      fade = Some((now, old))
    }
    previous = Some(next)
    if still &&
      fade is Some((start, old)) &&
      now >= start &&
      now - start < 100000000UL {
      let t = (now - start).to_double() / 100000000
      let back = (p : @engine.Pose) => {
        let away = (d : Double) => (d.abs() + 90) % 360 > 180
        !p.show_back && away(p.x) != away(p.y)
      }
      let (p, a) = if back(old) {
        (next, t)
      } else if back(next) {
        (old, 1.0 - t)
      } else {
        (if t < 0.5 { old } else { next }, (2.0 * t - 1).abs())
      }
      s.set_pose(id, Some(p)) |> ignore
      s.apply_motion_scalar(id, Opacity, a)
      if ext.motion is Some(m) {
        m.wake = true
      }
    } else {
      fade = None
      s.set_pose(id, Some(next)) |> ignore
    }
  }) else {
    return false
  }
  self.owner.on_cleanup(() => node.scene().set_pose(node.id(), None) |> ignore)
  true
}

///|
pub fn ScrollValue::bind_pose(
  self : ScrollValue,
  node : NodeHandle,
  pose : (Double) -> @engine.Pose,
) -> Bool {
  guard self.writer is Some(v) &&
    v.add_binding(node, Rotate, (s, id, x) => {
      s.set_pose(id, Some(pose(x))) |> ignore
    }) else {
    return false
  }
  self.bound = true
  true
}
