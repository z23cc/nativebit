///|
/// A wheel or trackpad scroll as a handler of `SceneDriver::on_wheel` gets it, in the points of its
/// own node, zoomed or not: the pointer from the node's top left corner, and the distance the
/// content should move by (`dy` above 0 goes down). `mods` are the modifiers held when the gesture
/// began. Browsers report a trackpad pinch as a scroll with `mod_ctrl`.
pub struct WheelEvent {
  x : Float
  y : Float
  dx : Float
  dy : Float
  mods : UInt32
  precise : Bool
  phase : @engine.ScrollPhase
  momentum : @engine.MomentumPhase
}

///|
/// Who gets a wheel event.
priv enum WheelRoute {
  /// A handler used it, or the one it belongs to is gone.
  Used
  /// This node scrolls, wherever the pointer is.
  Scrolls(@engine.StableId)
  /// Nobody claims it.
  Open
}

///|
/// Made by the first `on_wheel`.
priv struct WheelHook {
  nodes : Map[UInt64, (WheelEvent) -> Bool]
  take : (WheelEvent, UInt64) -> WheelRoute
  /// Scrolls the node named, wherever the pointer is.
  scroll : (WheelEvent, UInt64, @engine.StableId) -> Bool
}

///|
/// Gives `handler` the wheel over `node` before anything scrolls; it answers whether it used the
/// event. The closest handler around the pointer is asked, then the next one out. A plain wheel
/// over something that scrolls by itself inside the node goes there; with Ctrl or the primary
/// modifier held only handlers count. The handler goes with the node's `Scope`.
///
/// Whoever takes the first movement of a trackpad gesture, handler or scroller, keeps the gesture
/// to its end, momentum included. Browsers do not say where a gesture begins: there, precise
/// events less than 150 ms apart are one.
pub fn SceneDriver::on_wheel(
  self : SceneDriver,
  node : NodeHandle,
  handler : (WheelEvent) -> Bool,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let nodes = match self.wheel_hook {
    Some(h) => h.nodes
    None => {
      let h = self.make_wheel_hook()
      self.wheel_hook = Some(h)
      self.root_scope.on_cleanup(() => {
        self.wheel_hook = None
        h.nodes.clear()
      })
      h.nodes
    }
  }
  let key = pack_id(node.id())
  if !nodes.contains(key) {
    node.scope().on_cleanup(() => nodes.remove(key))
  }
  nodes[key] = handler
  true
}

///|
fn SceneDriver::make_wheel_hook(self : SceneDriver) -> WheelHook {
  let nodes : Map[UInt64, (WheelEvent) -> Bool] = Map([])
  let scene = self.scene
  let mut owner = @engine.StableId::invalid()
  let mut mods = 0U
  let mut last = 0UL
  let ask = (id : @engine.StableId, ev : WheelEvent) => {
    let took = Ref(false)
    if nodes.get(pack_id(id)) is Some(handler) && self.pointer_ok(id) {
      let m = scene.accepted_map(id)
      let at = self.shown_rect(id).unwrap_or(@nb.Rect::zero())
      let sx = Float::from_double(m.sx)
      let sy = Float::from_double(m.sy)
      let ev = {
        ..ev,
        x: (ev.x - at.x) / sx,
        y: (ev.y - at.y) / sy,
        dx: ev.dx / sx,
        dy: ev.dy / sy,
      }
      self.invoke_app(() => took.val = handler(ev))
    }
    took.val
  }
  {
    nodes,
    scroll: (ev, now, id) => {
      scene.apply_scroll_ext(
        now,
        ev.phase,
        ev.momentum,
        ev.precise,
        ev.x,
        ev.y,
        ev.dx,
        ev.dy,
        target=id,
      )
    },
    take: (ev, now) => {
      let unmarked = ev.phase is None && ev.momentum is None
      let goes_on = if unmarked {
        ev.precise && last > 0UL && now >= last && now - last < 150_000_000UL
      } else {
        ev.phase is (Changed | Ended | Cancelled) || !(ev.momentum is None)
      }
      last = if unmarked && ev.precise { now } else { 0UL }
      if !goes_on {
        owner = @engine.StableId::invalid()
        mods = ev.mods
      }
      let ev = { ..ev, mods, }
      if owner.is_present() {
        if nodes.contains(pack_id(owner)) {
          ask(owner, ev) |> ignore
          return Used
        }
        return if self.pointer_ok(owner) { Scrolls(owner) } else { Used }
      }
      // A finger that only touches has not chosen yet.
      guard ev.dx != 0.0 || ev.dy != 0.0 else { return Open }
      let zooms = (mods & (@engine.mod_ctrl | self.primary_mod)) != 0U
      for id in self.drop_path(ev.x, ev.y) {
        if ask(id, ev) {
          owner = id
          return Used
        }
        let (mx, my) = scene.scroll_limits(id)
        // What only scrolls the other way does not want it.
        let far = if ev.dx.abs() > ev.dy.abs() { mx } else { my }
        if !zooms && far > 0.0 {
          owner = id
          return Scrolls(id)
        }
      }
      Open
    },
  }
}
