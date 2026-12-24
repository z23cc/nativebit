///|
#derive(Eq, Debug)
pub(all) enum MaterialStatus {
  Active
  Hidden
  Unsupported
  Unavailable
  Limit
}

///|
priv struct RegionBinding {
  node : @signal.NodeHandle
  radius : Float
  status : @signal.Signal[MaterialStatus]
  mut style : WindowMaterial?
  mut last : FixedArray[Double]?
  mut previous : FixedArray[Double]?
}

///|
fn region_packet(i : Int32) -> FixedArray[Double] {
  let v = FixedArray::make(14, 0.0)
  v[13] = i.to_double()
  v
}

///|
fn RegionBinding::packet(
  self : RegionBinding,
  i : Int32,
  w : Float,
  h : Float,
) -> FixedArray[Double] raise WindowError {
  let v = region_packet(i)
  guard self.style is Some(m) &&
    self.node.is_alive() &&
    self.node.scene().submission_node(self.node.id(), w, h) is Some(n) &&
    n.visible_rect() is Some(c) else {
    return v
  }
  encode_material({ ..m, region: Some(n.window_rect()), }, v)
  v[8] = c.x.to_double()
  v[9] = c.y.to_double()
  v[10] = c.w.to_double()
  v[11] = c.h.to_double()
  v[12] = self.radius.to_double()
  v
}

///|
/// Up to eight bindings per window. The node replaces the explicit rectangle.
/// Paint an opaque fallback unless the returned status is Active.
pub fn SignalWindowManager::bind_material_region(
  self : SignalWindowManager,
  id : UInt32,
  node : @signal.NodeHandle,
  read : () -> WindowMaterial?,
  radius~ : Float = 0,
) -> () -> MaterialStatus {
  guard self.group.live(id) is Some(e) &&
    node.is_alive() &&
    physical_equal(node.scene(), e.sig.host().driver().scene()) &&
    radius >= 0 &&
    radius <= 1000000 else {
    return () => Unavailable
  }
  guard self.group.window_port is Some(port) &&
    port(id, 25, region_packet(-1), "") else {
    return () => Unsupported
  }
  let slots = e.regions
  let mut slot = 0
  while slot < slots.length() && slots[slot] is Some(_) {
    slot += 1
  }
  guard slot < 8 else { return () => Limit }
  if slot == slots.length() {
    slots.push(None)
  }
  let index = slot
  let scope = node.scope()
  let status = scope.signal(Hidden)
  let binding : RegionBinding = {
    node,
    radius,
    status,
    style: None,
    last: None,
    previous: None,
  }
  slots[index] = Some(binding)
  scope.effect(() => {
    binding.style = read()
    node.scene().mark_dirty(@engine.dirty_paint)
  })
  e.sig.set_backdrop_sync(
    Some((w, h, undo) => {
      for i, item in slots {
        guard item is Some(r) else { continue }
        let mut state = Hidden
        let v = if undo {
          r.previous.unwrap_or_else(() => region_packet(i))
        } else {
          r.previous = r.last
          r.packet(i, w, h) catch {
            _ => {
              state = Unavailable
              region_packet(i)
            }
          }
        }
        if (r.last is Some(old) && old == v) || port(id, 25, v, "") {
          r.last = Some(v)
          if v[0] != 0 {
            state = Active
          }
        } else {
          ignore(port(id, 25, region_packet(i), ""))
          r.last = None
          state = Unavailable
        }
        ignore(r.status.set_if_changed(state))
      }
    }),
  )
  scope.on_cleanup(() => {
    slots[index] = None
    ignore(port(id, 25, region_packet(index), ""))
    if !slots.any(x => x is Some(_)) {
      e.sig.set_backdrop_sync(None)
    }
  })
  () => status.get()
}
