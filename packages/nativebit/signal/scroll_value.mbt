///|
pub(all) enum ScrollSource {
  Offset
  Difference
  Progress(NodeHandle)
}

///|
pub(all) enum ScrollLinkError {
  InvalidLink
  LayoutDependency
  DuplicateSize
}

///|
struct ScrollValue {
  track : @engine.ScrollTrack
  mut writer : MotionValue?
  mut size : (@engine.StableId, Bool)?
  mut bound : Bool
  mut problem : ScrollLinkError?
  mut crossing : ((Double, Double) -> Unit)?
}

///|
pub fn ScrollValue::get(self : ScrollValue) -> Double {
  self.track.get()
}

///|
pub fn ScrollValue::error(self : ScrollValue) -> ScrollLinkError? {
  self.problem
}

///|
/// A crossing is delivered on the next visible frame after acceptance.
pub fn ScrollValue::on_cross(
  self : ScrollValue,
  threshold : Double,
  run : (Bool) -> Unit,
) -> Bool {
  guard threshold.is_finite() &&
    self.writer is Some(v) &&
    v.ext.motion is Some(m) else {
    return false
  }
  self.crossing = Some((a, b) => {
    if (a >= threshold) != (b >= threshold) {
      m.ready.push((v.owner, () => run(b >= threshold)))
    }
  })
  true
}

///|
/// A scroll value samples geometry even under reduced motion. It owns no timer.
pub fn WorkbenchExt::scroll_value(
  self : WorkbenchExt,
  owner : Scope,
  scroll : Scroll,
  source : ScrollSource,
  input~ : (Double, Double) = (0, 1),
  output~ : (Double, Double) = (0, 1),
  ease~ : @engine.Ease = Linear,
  vertical~ : Bool = true,
) -> Result[ScrollValue, ScrollLinkError] {
  let d = self.driver
  let s = d.scene
  guard physical_equal(scroll.driver, d) &&
    scroll.node.is_alive() &&
    d.owns_scope(owner) else {
    return Err(InvalidLink)
  }
  let subject = match source {
    Progress(node) => {
      guard physical_equal(node.scene(), s) && node.is_alive() else {
        return Err(InvalidLink)
      }
      Some(node.id())
    }
    _ => None
  }
  guard @engine.ScrollTrack::new(
      scroll.node.id(),
      subject,
      difference=source is Difference,
      vertical~,
      input~,
      output~,
      ease~,
    )
    is Some(track) else {
    return Err(InvalidLink)
  }
  let scope = owner.child()
  guard self.motion_value(scope, output.0) is Some(v) else {
    scope.dispose()
    return Err(InvalidLink)
  }
  let m = self.motion_book()
  if m.links.any(l => l.size is Some((id, _)) && !track.independent(s, id)) {
    scope.dispose()
    return Err(LayoutDependency)
  }
  let link = {
    track,
    writer: Some(v),
    size: None,
    bound: false,
    problem: None,
    crossing: None,
  }
  if m.link_frame is None {
    m.link_frame = Some(shaper => m.stage_scroll(d, shaper))
    self.attach(
      ExtPart::new(on_submit=res => {
        if res is Accepted {
          for l in m.links {
            let old = l.get()
            l.track.accept()
            if l.crossing is Some(f) {
              f(old, l.get())
            }
          }
        }
      }),
    )
  }
  m.links.push(link)
  m.wake = true
  scope.on_cleanup(() => {
    link.writer = None
    link.crossing = None
    forget(m.links, link)
  })
  Ok(link)
}

///|
pub fn ScrollValue::bind(
  self : ScrollValue,
  node : NodeHandle,
  prop : @engine.SpringProp,
) -> Bool {
  guard self.writer is Some(v) &&
    !(prop is (Bg | BorderColor | TextColor | OutlineColor | ShadowColor)) else {
    return false
  }
  let t = self.track
  guard v.add_binding(node, prop, (s, id, x) => {
    if !(prop is Opacity && t.clipped(id)) {
      s.apply_motion_scalar(id, prop, x)
    }
  }) else {
    return false
  }
  self.bound = true
  true
}

///|
/// Only absolute overlays disjoint from every source may change layout.
pub fn ScrollValue::bind_size(
  self : ScrollValue,
  node : NodeHandle,
  vertical~ : Bool = true,
) -> Result[Unit, ScrollLinkError] {
  guard self.writer is Some(v) &&
    v.ext.motion is Some(m) &&
    node.is_alive() &&
    physical_equal(v.ext.driver.scene, node.scene()) else {
    return Err(InvalidLink)
  }
  let id = node.id()
  if self.size is Some(_) || m.links.any(l => l.size == Some((id, vertical))) {
    return Err(DuplicateSize)
  }
  if m.links.any(l => !l.track.independent(node.scene(), id)) {
    return Err(LayoutDependency)
  }
  self.size = Some((id, vertical))
  self.bound = true
  m.wake = true
  Ok(())
}

///|
fn MotionBook::stage_scroll(
  self : MotionBook,
  d : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Unit {
  let s = d.scene
  let mut changed = false
  for i = self.links.length() - 1; i >= 0; i = i - 1 {
    let l = self.links[i]
    guard l.writer is Some(v) else { continue }
    if l.size is Some((id, _)) && !s.is_valid(id) {
      l.size = None
    }
    if l.bound && l.size is None && !v.bindings.any(b => s.is_valid(b.id)) {
      v.owner.dispose()
      continue
    }
    guard l.track.stage(s) is Some(x) else {
      l.problem = Some(InvalidLink)
      v.owner.dispose()
      continue
    }
    v.x = x
    if l.size is Some((id, vertical)) {
      if self.links.any(other => !other.track.independent(s, id)) {
        l.problem = Some(LayoutDependency)
        v.owner.dispose()
        continue
      }
      changed = s.set_scroll_size(id, vertical, x) || changed
    }
  }
  if changed {
    d.run_layout(shaper)
    if d.layer_ctl is Some(l) {
      l.place(d.vw, d.vh, shaper, 0) |> ignore
    }
  }
}
