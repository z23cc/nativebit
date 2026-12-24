///|
/// All dwell times in the window share one wake-up at the earliest deadline.
priv struct Visibility {
  timer : Timer
  entries : Array[() -> Bool]
  mut epoch : Int32
}

///|
fn SceneDriver::visibility(self : SceneDriver) -> Visibility {
  let ctl = self.watch_ctl()
  if ctl.visibility is Some(v) {
    return v
  }
  let v : Visibility = {
    timer: self.timer(self.root_scope, () => {
      self.scene.mark_dirty(@engine.dirty_view)
    }),
    entries: [],
    epoch: 0,
  }
  ctl.visibility = Some(v)
  ctl.layouts.push(() => {
    v.timer.stop()
    sync_watches(v.entries)
  })
  v
}

///|
/// Read (visible fraction, continuously above the requested threshold for dwell_ms).
pub fn SceneDriver::watch_visibility(
  self : SceneDriver,
  node : NodeHandle,
  ancestor? : NodeHandle,
  margin~ : Float = 0,
  threshold~ : Float = 0,
  dwell_ms~ : Int32 = 0,
) -> () -> (Float, Bool) {
  let gone = (0.0F, false)
  guard self.owns_node(node) &&
    threshold.is_finite() &&
    margin.is_finite() &&
    !(ancestor is Some(a) && !self.owns_node(a)) else {
    return () => gone
  }
  let v = self.visibility()
  let root = ancestor.map(a => a.id())
  let value = node.scope().signal(gone)
  let mut start : UInt64? = None
  let mut epoch = v.epoch
  let update = () => {
    let now = self.frame_ms()
    let ratio = self.scene.visible_fraction(
      node.id(),
      @nb.Rect::new(0, 0, self.vw, self.vh),
      root,
      margin,
    )
    if epoch != v.epoch {
      start = None
      epoch = v.epoch
    }
    let mut seen = false
    if ratio > 0 && ratio >= threshold.clamp(min=0, max=1) {
      let began = start.unwrap_or(now).min(now)
      start = Some(began)
      let due = began + dwell_ms.max(0).to_uint64()
      seen = due <= now
      if !seen {
        let earliest = if v.timer.state is Due(old) {
          old.min(due)
        } else {
          due
        }
        v.timer.state = Due(earliest)
      }
    } else {
      start = None
    }
    value.set_if_changed((ratio, seen))
  }
  v.entries.push(update)
  self.scene.mark_dirty(@engine.dirty_view)
  node
  .scope()
  .on_cleanup(() => {
    forget(v.entries, update)
    if v.entries.is_empty() {
      v.timer.stop()
    }
    value.set_if_changed(gone) |> ignore
  })
  () => if node.is_alive() { value.get() } else { gone }
}
