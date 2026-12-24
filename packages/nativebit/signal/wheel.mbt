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
#derive(Eq, Debug)
pub(all) enum PinchPhase {
  Began
  Changed
  Ended
  Cancelled
  Smart
}

///|
/// Incremental magnification about a point in the node's own coordinates.
pub struct PinchEvent {
  phase : PinchPhase
  factor : Double
  x : Float
  y : Float
}

///|
/// Two reserved scroll modifier bits distinguish native magnification and smart zoom.
/// Native magnification carries its unscaled factor in dy.
const MAGNIFY : UInt32 = 0x8000U

///|
const SMART : UInt32 = 0x4000U

///|
priv struct WheelSlot {
  mut touch : (() -> Unit)?
  mut rotate : ((RotationEvent) -> Bool)?
  mut pressure : ((PressureEvent) -> Bool)?
  mut wheel : ((WheelEvent) -> Bool)?
  mut pinch : ((WheelEvent, Float) -> Bool)?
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
  nodes : Map[UInt64, WheelSlot]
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
  guard self.wheel_slot(node) is Some(slot) else { return false }
  slot.wheel = Some(handler)
  true
}

///|
/// The first node to accept Began owns the gesture. Smart is a standalone
/// two-finger double tap. Hosts with no phase report a complete gesture per
/// wheel sample, keeping the same target across a precise burst.
pub fn SceneDriver::on_pinch(
  self : SceneDriver,
  node : NodeHandle,
  handler : (PinchEvent) -> Bool,
) -> Bool {
  guard self.wheel_slot(node) is Some(slot) else { return false }
  let mut active = false
  slot.pinch = Some((e, raw) => {
    let send = (phase, factor) => handler({ phase, factor, x: e.x, y: e.y, })
    if (e.mods & SMART) != 0U {
      return send(Smart, 1.0)
    }
    let factor = if (e.mods & MAGNIFY) != 0U {
      raw.to_double()
    } else {
      @engine.wheel_factor(raw, e.precise)
    }
    guard factor > 0.0 &&
      factor.is_finite() &&
      e.x.is_finite() &&
      e.y.is_finite() else {
      return false
    }
    if !active && e.phase is (Ended | Cancelled) {
      return false
    }
    if !active || e.phase is Began {
      active = send(Began, 1.0)
      guard active else { return false }
    }
    if factor != 1.0 && !(e.phase is Cancelled) {
      send(Changed, factor) |> ignore
    }
    if e.phase is (Cancelled | Ended) ||
      e.momentum is Ended ||
      (e.phase is None && e.momentum is None) {
      active = false
      send(if e.phase is Cancelled { Cancelled } else { Ended }, 1.0) |> ignore
    }
    true
  })
  true
}

///|
pub fn SceneDriver::push_pinch(
  self : SceneDriver,
  x : Float,
  y : Float,
  factor : Double,
  phase : PinchPhase,
  now_ns~ : UInt64 = 0UL,
) -> Bool {
  guard x.is_finite() &&
    y.is_finite() &&
    Float::from_double(factor) > 0 &&
    Float::from_double(factor).is_finite() else {
    return false
  }
  let scroll : @engine.ScrollPhase = match phase {
    Smart => None
    Began => Began
    Changed => Changed
    Ended => Ended
    Cancelled => Cancelled
  }
  self.push_scroll(
    x,
    y,
    0,
    Float::from_double(factor),
    now_ns~,
    phase=scroll,
    precise=phase != Smart,
    mods=if phase == Smart { SMART } else { MAGNIFY },
  )
}

///|
fn SceneDriver::wheel_slot(self : SceneDriver, node : NodeHandle) -> WheelSlot? {
  guard self.owns_node(node) else { return None }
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
  if hook.nodes.get(key) is Some(slot) {
    return Some(slot)
  }
  let slot = WheelSlot::{
    touch: None,
    wheel: None,
    pinch: None,
    rotate: None,
    pressure: None,
  }
  hook.nodes[key] = slot
  node
  .scope()
  .on_cleanup(() => {
    hook.nodes.remove(key)
    self.drop_idle_wheel()
  })
  Some(slot)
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
  let nodes : Map[UInt64, WheelSlot] = Map([])
  let trackpad = self.trackpad(nodes)
  let scene = self.scene
  let mut mods = 0U
  let mut last = 0UL
  let zooms = (mods : UInt32) => {
    (mods & (MAGNIFY | SMART | @engine.mod_ctrl | self.primary_mod)) != 0U
  }
  let ask = (id : @engine.StableId, ev : WheelEvent) => {
    let took = Ref(false)
    if nodes.get(pack_id(id)) is Some(slot) &&
      self.pointer_ok(id) &&
      scene.accepted_node(id) is Some(at) {
      let (x, y) = at.local_point(ev.x, ev.y)
      let (sx, sy) = at.map.scale()
      let raw = ev.dy
      let ev = {
        ..ev,
        x,
        y,
        dx: ev.dx / Float::from_double(sx),
        dy: ev.dy / Float::from_double(sy),
      }
      if zooms(ev.mods) && slot.pinch is Some(pinch) {
        self.invoke_app(() => took.val = pinch(ev, raw))
      } else if (ev.mods & (MAGNIFY | SMART)) == 0U && slot.wheel is Some(wheel) {
        self.invoke_app(() => took.val = wheel(ev))
      }
    }
    took.val
  }
  let owner : Ref[WheelOwner] = Ref(Nobody)
  let first = (ev : WheelEvent) => {
    // A finger that only touches has not chosen yet.
    guard ev.dx != 0.0 || ev.dy != 0.0 || zooms(ev.mods) else {
      return WheelRoute::Plain
    }
    let zooms = zooms(ev.mods)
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
      if (ev.mods & (ROTATE | PRESSURE)) != 0U {
        return trackpad(ev)
      }
      // A stationary finger can stop snapping without claiming either axis.
      if ev.precise && ev.phase is Began && ev.mods == 0U {
        scene.offer_wheel_ext(ev.x, ev.y, id => {
          if nodes.get(pack_id(id)) is Some({ touch: Some(stop), .. }) {
            stop()
            return true
          }
          false
        })
      }
      let unmarked = ev.phase is None && ev.momentum is None
      let goes_on = if unmarked {
        ev.precise &&
        zooms(mods) == zooms(ev.mods) &&
        last > 0UL &&
        now >= last &&
        now - last < 150_000_000UL
      } else {
        ev.phase is (Changed | Ended | Cancelled) || !(ev.momentum is None)
      }
      last = if unmarked && ev.precise { now } else { 0UL }
      if !goes_on ||
        (
          owner.val is Nobody &&
          ev.phase is Changed &&
          (ev.mods & MAGNIFY) != 0U
        ) {
        owner.val = Nobody
        mods = ev.mods
        if nodes.is_empty() {
          self.wheel_hook = None
          return if zooms(mods) { Stays } else { Plain }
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
