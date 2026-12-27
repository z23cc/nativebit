///|
/// A report of one primary-pointer drag on a node bound with `SceneDriver::on_drag`.
/// `phase` is `Down` (session start), `Move`, `Up` or `Cancel`; `x`, `y`, `start_x` and `start_y`
/// are in the coordinates the node was laid out in, like its absolute rect `rect` in the accepted
/// frame the press landed on. Inside a transform those are not the window's: a distance is one of
/// the node's own points, at any zoom. `window_x` and `window_y` are the pointer in the window, to
/// find or place something else (`drop_path`, `track_window_bounds`).
///
/// `record` is the record key that frame published for the node, or else for the closest node
/// around it with one (`bind_record_key`): the record the user meant, wherever it is now. `None`
/// when no such node has one.
#derive(Eq, Debug)
pub(all) struct DragEvent {
  mods : UInt32
  phase : @engine.PointerPhase
  x : Float
  y : Float
  start_x : Float
  start_y : Float
  window_x : Float
  window_y : Float
  rect : @nb.Rect
  record : UInt64?
  press : DragPress
}

///|
/// The press a drag began with. `time_ns` is on the host's event clock, 0 when it sent none.
/// `number` counts the presses of the window, so that a double click can tell whether something
/// else took one in between. `on_control` is whether the release would click something.
#derive(Eq, Debug)
pub(all) struct DragPress {
  time_ns : UInt64
  number : UInt32
  on_control : Bool
}

///|
/// The drag machinery, reachable only through `SceneDriver::on_drag`: an app that never binds
/// a drag never links any of it, and the pointer and key paths just see a `None` hook. The
/// session itself is the driver's pointer session (rule F1); the hook keeps the handlers.
priv struct DragHook {
  handlers : Map[UInt64, ((DragEvent) -> Unit, Int32)]
  /// What else a node's session needs to go on, when its binder says.
  guards : Map[UInt64, () -> Bool]
  /// The field beside a drag node that a press in the node focuses (`SceneDriver::doc_view`).
  fields : Map[UInt64, @engine.StableId]
  /// The drag node a press at the point would start a session on, if it may take one now.
  start : (Float, Float, UInt64, UInt32) -> DragSession?
  /// Runs the node's handler, through `invoke_app`, if it is still bound.
  deliver : (DragSession, @engine.PointerPhase) -> Unit
  /// Whether the node still has a handler.
  bound : (@engine.StableId) -> Bool
  /// Whether the key cancels an open drag: Escape, or the primary modifier with `.`.
  cancels : (KeyInput) -> Bool
  /// The session whose handler is running; at `Up` and `Cancel` the driver holds it no more.
  mut running : DragSession?
}

///|
fn DragSession::event(
  self : DragSession,
  phase : @engine.PointerPhase,
) -> DragEvent {
  {
    phase,
    mods: self.mods,
    x: self.last_x,
    y: self.last_y,
    start_x: self.start_x,
    start_y: self.start_y,
    window_x: self.window_x,
    window_y: self.window_y,
    rect: self.rect,
    record: self.record,
    press: {
      time_ns: self.down_ns,
      number: self.press_no,
      on_control: self.on_control,
    },
  }
}

///|
/// Whether `id` is a text field that takes a press for itself, so that no drag around it hears of
/// one. A code field's own box selects its text, by a drag binding.
fn SceneDriver::field_claims(self : SceneDriver, id : @engine.StableId) -> Bool {
  self.fields.contains(pack_id(id)) &&
  !(self.code is Some(h) && h.fields.iter().any(f => f.id == id))
}

///|
/// The record key the accepted frame published for `id` or the closest node around it.
fn SceneDriver::record_around(
  self : SceneDriver,
  id : @engine.StableId,
) -> UInt64? {
  guard self.publish is Some(p) else { return None }
  let found : Ref[UInt64?] = Ref(None)
  self.scene.ax_live_is_hidden(id, at => {
    found.val = (p.key)(engine_unpack(at))
    found.val is Some(_)
  })
  |> ignore
  found.val
}

///|
fn SceneDriver::make_drag_hook(self : SceneDriver) -> DragHook {
  let handlers : Map[UInt64, ((DragEvent) -> Unit, Int32)] = Map([])
  let guards : Map[UInt64, () -> Bool] = Map([])
  let hit_node = (x : Float, y : Float) => {
    let top = self.hit_accepted(x, y, false)
    guard top.is_present() else { return @engine.StableId::invalid() }
    let found = Ref(@engine.StableId::invalid())
    self.scene.ax_live_is_hidden(top, p => {
      let cand = engine_unpack(p)
      if (self.scene.control_flags_of(cand) & @engine.ctrl_disabled) != 0U {
        true
      } else if handlers.contains(pack_id(cand)) {
        found.val = cand
        true
      } else {
        self.field_claims(cand)
      }
    })
    |> ignore
    found.val
  }
  {
    handlers,
    guards,
    fields: Map([]),
    running: None,
    start: (x, y, ns, mods) => {
      let id = hit_node(x, y)
      guard id.is_present() &&
        handlers.contains(pack_id(id)) &&
        self.pointer_ok(id) else {
        return None
      }
      // As the accepted frame showed it (rule G2).
      guard self.scene.accepted_node(id) is Some(at) else { return None }
      let (start_x, start_y) = at.map.unmap_point(x, y)
      Some({
        id,
        map: at.map,
        start_x,
        start_y,
        rect: at.layout_rect,
        record: self.record_around(id),
        last_x: start_x,
        last_y: start_y,
        window_x: x,
        window_y: y,
        down_ns: ns,
        press_no: self.presses,
        on_control: false,
        mods,
        down_mods: mods,
        claimed: false,
      })
    },
    deliver: (s, phase) => {
      if handlers.get(pack_id(s.id)) is Some((h, _)) &&
        self.drag_hook is Some(hook) {
        let ev = s.event(phase)
        // A handler may end another session, whose own handler then runs inside this one.
        let around = hook.running
        hook.running = Some(s)
        self.invoke_app(() => h(ev))
        hook.running = around
      }
    },
    bound: id => {
      let k = pack_id(id)
      handlers.contains(k) &&
      (match guards.get(k) {
        Some(ok) => ok()
        None => true
      })
    },
    cancels: ev => {
      (ev.key_code == @engine.vk_escape && ev.mods == 0U) ||
      (ev.chars == "." && ev.mods == self.primary_mod)
    },
  }
}

///|
/// Binds a single-node drag on `node`. The closest claimant takes a press: one on the node, or on
/// a descendant that is neither a drag itself nor a text field, where the press selects text,
/// opens a session that owns the pointer until it ends: `Move` and `Up` reach
/// `handler` wherever the pointer is, other nodes' hover stays as it was, and every session ends
/// with exactly one `Up` or `Cancel`. `Cancel` comes from a pointer cancel, the window losing key
/// focus, Esc or the primary modifier with `.`, Tab moving focus on, `SceneDriver::cancel_drag`
/// (also from inside the handler), a new press (even one a layer or an outside-press handler takes), or the node being hidden,
/// disabled (it or its list), covered by an overlay or taken out of input by its layer; those are
/// found by the settle that ends the batch which made them, or at the next Move or Up. A node
/// released with its `Scope` ends the session without a report. The handler runs through
/// `invoke_app` and goes away with the node's `Scope`. With `on_action` on the same node, a release
/// inside reports `Up` and then the click, as it does with an action on a descendant that was
/// pressed; after `SceneDriver::claim_drag` or a `Cancel` the release clicks nothing.
/// On a touchscreen, reserve the axes that should drag instead of scrolling.
/// The stronger axis at the movement threshold decides for the entire gesture.
pub fn SceneDriver::on_drag(
  self : SceneDriver,
  node : NodeHandle,
  handler : (DragEvent) -> Unit,
  touch_x~ : Bool = false,
  touch_y~ : Bool = false,
) -> Bool {
  guard self.owns_node(node) else { return false }
  let hook = match self.drag_hook {
    Some(h) => h
    None => {
      let h = self.make_drag_hook()
      self.drag_hook = Some(h)
      // The hook holds the driver that holds it, which reference counting never frees.
      self.root_scope.on_cleanup(() => self.drag_hook = None)
      h
    }
  }
  let key = pack_id(node.id())
  if !hook.handlers.contains(key) {
    node
    .scope()
    .on_cleanup(() => {
      hook.handlers.remove(key)
      hook.guards.remove(key)
      // The session on this node ends with it; the owner is gone, so nothing hears it.
      if self.pointer is Some({ drag: Some(ds), .. }) && pack_id(ds.id) == key {
        self.release_scene()
        self.pointer = None
      }
    })
  }
  hook.handlers[key] = (handler, touch_x.to_int() | (touch_y.to_int() << 1))
  true
}

///|
/// Makes a session on the drag node `node` also need `ok()`: the settle that
/// finds it false, or the next `Move` or `Up`, ends it with `Cancel` (rule F3).
fn SceneDriver::guard_drag(
  self : SceneDriver,
  node : NodeHandle,
  ok : () -> Bool,
) -> Unit {
  if self.drag_hook is Some(h) && h.handlers.contains(pack_id(node.id())) {
    h.guards[pack_id(node.id())] = ok
  }
}

///|
/// Ends the open drag, if any, with `Cancel`, and with it the press: the release clicks nothing.
/// Returns whether a drag was open.
pub fn SceneDriver::cancel_drag(self : SceneDriver) -> Bool {
  guard self.pointer is Some({ drag: Some(_), .. }) else { return false }
  self.end_pointer(Cancel)
}

///|
/// Makes the open press the drag's alone: its release clicks nothing, neither the drag node nor
/// what in it was pressed. Call it once the press has turned out to be a drag, from the `on_drag`
/// handler, `Up` included, or from a timer while the session is open. Returns whether a session was
/// there to claim.
pub fn SceneDriver::claim_drag(self : SceneDriver) -> Bool {
  let session = match self.drag_hook {
    Some({ running: Some(s), .. }) => Some(s)
    _ =>
      match self.pointer {
        Some({ drag, .. }) => drag
        None => None
      }
  }
  guard session is Some(s) else { return false }
  s.claimed = true
  true
}

///|
/// Whether a drag session is open.
pub fn SceneDriver::dragging(self : SceneDriver) -> Bool {
  self.pointer is Some({ drag: Some(_), .. })
}

///|
/// Track a drag container without making it a drag source. The reader returns its box in the
/// accepted frame while eligible, in the coordinates it was laid out in: those of `x`, `y` and
/// `rect` of a drag on a node in it. For the pointer in the window there is `track_window_bounds`.
pub fn SceneDriver::track_drag_bounds(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @nb.Rect? {
  let shown = self.track_window_bounds(node)
  () => shown().map(at => at.layout_rect)
}

///|
/// Track a drop zone without making it a drag source. The reader returns how the accepted frame
/// shows it while eligible: `contains` says whether a drag's `window_x` and `window_y` are on it, and
/// `local_point` makes them the zone's own points.
pub fn SceneDriver::track_window_bounds(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @engine.ShownNode? {
  guard self.owns_node(node) else { return () => None }
  () => {
    if node.is_alive() && self.pointer_ok(node.id()) {
      self.scene.accepted_node(node.id())
    } else {
      None
    }
  }
}

///|
/// Identity of the displayed content that would receive a touch. A reused row
/// can retain its node ID while changing the record its action would affect.
#derive(Eq, Debug)
pub struct TouchTarget {
  axes : Int32
  defer_press : Bool
  priv top : @engine.StableId
  priv action : @engine.StableId
  priv action_key : UInt64?
  priv drag : @engine.StableId
  priv record : UInt64?
}

///|
pub fn SceneDriver::touch_target(
  self : SceneDriver,
  x : Float,
  y : Float,
) -> TouchTarget {
  let top = self.hit_accepted(x, y, false)
  let action = self.hit_accepted(x, y, true)
  let action_key = match self.publish {
    Some(p) if action.is_present() => (p.key)(action)
    _ => None
  }
  let field = top.is_present() && self.field_claims(self.focus_target(top))
  if self.drag_hook is Some(hook) &&
    (hook.start)(x, y, 0UL, 0U) is Some(s) &&
    hook.handlers.get(pack_id(s.id)) is Some((_, axes)) {
    return {
      axes,
      defer_press: true,
      top,
      action,
      action_key,
      drag: s.id,
      record: s.record,
    }
  }
  {
    axes: 0,
    defer_press: field || self.ime_owner_id() is Some(_),
    top,
    action,
    action_key,
    drag: @engine.StableId::invalid(),
    record: if top.is_present() {
      self.record_around(top)
    } else {
      None
    },
  }
}

///|
/// The touch axes of the innermost eligible drag at the press point, in
/// window coordinates (bit 0 horizontal, bit 1 vertical). No press is sent.
pub fn SceneDriver::touch_axes(
  self : SceneDriver,
  x : Float,
  y : Float,
) -> Int32 {
  guard self.drag_hook is Some(hook) &&
    (hook.start)(x, y, 0UL, 0U) is Some(s) &&
    hook.handlers.get(pack_id(s.id)) is Some((_, axes)) else {
    return 0
  }
  axes
}
