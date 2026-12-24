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
/// Whose a gesture is, from the first movement to the end of its momentum.
priv enum WheelOwner {
  Nobody
  /// The handler bound to this node.
  Handler(@engine.StableId)
  /// This node, which scrolls by itself. It can have a handler too, one that declined.
  Scroller(@engine.StableId)
  /// The scene, as without handlers: what is under the pointer scrolls.
  Plain
}

///|
/// Where one event goes.
priv enum WheelRoute {
  /// A handler used it, or the one it belongs to is gone.
  Used
  /// Nothing wants it and nothing may scroll. The scene hears its phase only.
  Stays
  /// This node scrolls, wherever the pointer is.
  Scrolls(@engine.StableId)
  /// The scene decides, as without handlers.
  Plain
}

///|
/// Made by the first `on_wheel`, gone with the last handler and its gesture.
priv struct WheelHook {
  nodes : Map[UInt64, (WheelEvent) -> Bool]
  owner : Ref[WheelOwner]
  take : (WheelEvent, UInt64) -> WheelRoute
  /// Scrolls the node named, wherever the pointer is.
  scroll : (WheelEvent, UInt64, @engine.StableId) -> Bool
}

///|
/// Gives `handler` the wheel over `node` before anything scrolls; it answers whether it used the
/// event. The closest handler around the pointer is asked, then the next one out, within the
/// topmost layer there. A plain wheel over something that scrolls by itself inside the node goes
/// there; with Ctrl or the primary modifier held only handlers count, and nothing scrolls. The
/// handler goes with the node's `Scope`.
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
  let hook = match self.wheel_hook {
    Some(h) => h
    None => {
      let h = self.make_wheel_hook()
      self.wheel_hook = Some(h)
      self.root_scope.on_cleanup(() => {
        self.wheel_hook = None
        h.nodes.clear()
      })
      h
    }
  }
  let key = pack_id(node.id())
  if !hook.nodes.contains(key) {
    node
    .scope()
    .on_cleanup(() => {
      hook.nodes.remove(key)
      self.drop_idle_wheel()
    })
  }
  hook.nodes[key] = handler
  true
}

///|
/// Without a handler and an open gesture, the wheel goes the way it goes in an app that never had
/// any.
fn SceneDriver::drop_idle_wheel(self : SceneDriver) -> Unit {
  if self.wheel_hook is Some({ owner: { val: Nobody, }, nodes, .. }) &&
    nodes.is_empty() {
    self.wheel_hook = None
  }
}

///|
fn SceneDriver::make_wheel_hook(self : SceneDriver) -> WheelHook {
  let nodes : Map[UInt64, (WheelEvent) -> Bool] = Map([])
  let scene = self.scene
  let mut mods = 0U
  let mut last = 0UL
  let ask = (id : @engine.StableId, ev : WheelEvent) => {
    let took = Ref(false)
    if nodes.get(pack_id(id)) is Some(handler) &&
      self.pointer_ok(id) &&
      scene.accepted_node(id) is Some(at) {
      let (x, y) = at.local_point(ev.x, ev.y)
      let (sx, sy) = at.map.scale()
      let ev = {
        ..ev,
        x,
        y,
        dx: ev.dx / Float::from_double(sx),
        dy: ev.dy / Float::from_double(sy),
      }
      self.invoke_app(() => took.val = handler(ev))
    }
    took.val
  }
  let owner : Ref[WheelOwner] = Ref(Nobody)
  let first = (ev : WheelEvent) => {
    // A finger that only touches has not chosen yet.
    guard ev.dx != 0.0 || ev.dy != 0.0 else { return WheelRoute::Plain }
    let zooms = (ev.mods & (@engine.mod_ctrl | self.primary_mod)) != 0U
    let route = Ref(if zooms { WheelRoute::Stays } else { Plain })
    scene.offer_wheel_ext(ev.x, ev.y, id => {
      if ask(id, ev) {
        owner.val = Handler(id)
        route.val = Used
        return true
      }
      let (mx, my) = scene.scroll_limits(id)
      // What only scrolls the other way does not want it.
      let far = if ev.dx.abs() > ev.dy.abs() { mx } else { my }
      guard !zooms && far > 0.0 else { return false }
      owner.val = Scroller(id)
      route.val = Scrolls(id)
      true
    })
    route.val
  }
  {
    nodes,
    owner,
    scroll: (ev, now, id) => {
      // One that is gone or takes no input stays where it is, but the scene has to hear the
      // gesture end.
      let ok = self.pointer_ok(id)
      scene.apply_scroll_ext(
        now,
        ev.phase,
        ev.momentum,
        ev.precise,
        ev.x,
        ev.y,
        if ok {
          ev.dx
        } else {
          0.0
        },
        if ok {
          ev.dy
        } else {
          0.0
        },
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
        owner.val = Nobody
        mods = ev.mods
        if nodes.is_empty() {
          self.wheel_hook = None
          return Plain
        }
      }
      let ev = { ..ev, mods, }
      let route = match owner.val {
        Nobody => first(ev)
        Handler(id) => {
          ask(id, ev) |> ignore
          Used
        }
        Scroller(id) => Scrolls(id)
        Plain => Plain
      }
      // A click of a wheel is a gesture of its own.
      if ev.momentum is Ended ||
        ev.phase is Cancelled ||
        (unmarked && !ev.precise) {
        owner.val = Nobody
        self.drop_idle_wheel()
      }
      route
    },
  }
}
