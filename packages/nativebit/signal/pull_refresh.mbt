///|
/// (Pull progress from zero to one, refreshing). Only a phased, precise
/// gesture can arm the action. Invoke done on completion or failure.
pub fn Scroll::pull_refresh(
  self : Scroll,
  threshold~ : Double = 64,
  refresh : (() -> Unit) -> Unit,
) -> () -> (Double, Bool) {
  let idle = (0.0, false)
  guard threshold.is_finite() && threshold > 0 && self.node.is_alive() else {
    return () => idle
  }
  let state = self.node.scope().signal(idle)
  let mut distance = 0.0
  let mut tracking = false
  self.driver.on_wheel(self.node, e => {
    guard e.precise &&
      e.mods == 0U &&
      e.momentum is None &&
      !(e.phase is None) &&
      !state.peek().1 else {
      return false
    }
    if e.phase is Began {
      tracking = false
    }
    if !tracking {
      guard e.phase is (Began | Changed) &&
        e.dy < 0 &&
        e.dy.abs() > e.dx.abs() &&
        self.driver.scene.scroll_offset_d(self.node.id()) is Some((_, y)) &&
        y <= 0 else {
        return false
      }
      tracking = true
      distance = 0
    }
    distance = (distance - e.dy.to_double()).max(0)
    if e.phase is (Ended | Cancelled) || !distance.is_finite() {
      tracking = false
      if e.phase is Ended && distance.is_finite() && distance >= threshold {
        state.set((1.0, true))
        let mut live = true
        refresh(() => {
          if live && self.node.is_alive() {
            state.set(idle)
          }
          live = false
        })
      } else {
        state.set(idle)
      }
    } else {
      state.set_if_changed(((distance / threshold).min(1), false)) |> ignore
    }
    true
  })
  |> ignore
  () => if self.node.is_alive() { state.get() } else { idle }
}
