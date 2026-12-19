///|
/// A report of one primary-pointer drag on a node bound with `SceneDriver::on_drag`.
/// `phase` is `Down` (session start), `Move`, `Up` or `Cancel`; coordinates are logical window
/// points and `rect` is the node's absolute rect as the accepted frame the press landed on showed
/// it.
#derive(Eq, Debug)
pub(all) struct DragEvent {
  phase : @engine.PointerPhase
  x : Float
  y : Float
  start_x : Float
  start_y : Float
  rect : @nb.Rect
}

///|
/// The drag machinery, reachable only through `SceneDriver::on_drag`: an app that never binds
/// a drag never links any of it, and the pointer and key paths just see a `None` hook. The
/// session itself is the driver's pointer session (rule F1); the hook keeps the handlers.
priv struct DragHook {
  handlers : Map[UInt64, (DragEvent) -> Unit]
  /// The drag node a press at the point would start a session on, if it may take one now.
  start : (Float, Float) -> DragSession?
  /// Runs the node's handler, through `invoke_app`, if it is still bound.
  deliver : (DragSession, @engine.PointerPhase) -> Unit
  /// Whether the node still has a handler.
  bound : (@engine.StableId) -> Bool
  /// Whether the key cancels an open drag: Escape, or the primary modifier with `.`.
  cancels : (KeyInput) -> Bool
}

///|
fn DragSession::event(
  self : DragSession,
  phase : @engine.PointerPhase,
) -> DragEvent {
  {
    phase,
    x: self.last_x,
    y: self.last_y,
    start_x: self.start_x,
    start_y: self.start_y,
    rect: self.rect,
  }
}

///|
fn SceneDriver::make_drag_hook(self : SceneDriver) -> DragHook {
  let handlers : Map[UInt64, (DragEvent) -> Unit] = Map([])
  let hit_node = (x : Float, y : Float) => {
    let top = self.scene.hit_test_accepted(x, y, require_action=false)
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
        false
      }
    })
    |> ignore
    found.val
  }
  {
    handlers,
    start: (x, y) => {
      let id = hit_node(x, y)
      guard id.is_present() &&
        handlers.contains(pack_id(id)) &&
        self.pointer_ok(id) else {
        return None
      }
      // The rect the accepted frame showed (rule G2); a node staged but never accepted falls
      // back to its layout now.
      let published = match self.publish {
        Some(p) => (p.rect)(id)
        None => None
      }
      let rect = match published {
        Some(r) => r
        None => self.scene.abs_rect(id).unwrap_or(@nb.Rect::zero())
      }
      Some({ id, start_x: x, start_y: y, rect, last_x: x, last_y: y, })
    },
    deliver: (s, phase) => {
      if handlers.get(pack_id(s.id)) is Some(h) {
        let ev = s.event(phase)
        self.invoke_app(() => h(ev))
      }
    },
    bound: id => handlers.contains(pack_id(id)),
    cancels: ev => {
      (ev.key_code == @engine.vk_escape && ev.mods == 0U) ||
      (ev.chars == "." && ev.mods == self.primary_mod)
    },
  }
}

///|
/// Binds a single-node drag on `node`. A press on the node, or on a descendant that is not
/// itself a drag, opens a session that owns the pointer until it ends: `Move` and `Up` reach
/// `handler` wherever the pointer is, other nodes' hover stays as it was, and every session ends
/// with exactly one `Up` or `Cancel`. `Cancel` comes from a pointer cancel (window focus loss), Esc
/// or the primary modifier with `.`, `SceneDriver::cancel_drag` (also from inside the handler), a
/// new press (even one a layer or an outside-press handler takes), or the node being hidden,
/// disabled (it or its list), covered by an overlay or taken out of input by its layer; those are
/// found by the settle that ends the batch which made them, or at the next Move or Up. A node
/// released with its `Scope` ends the session without a report. The handler runs through
/// `invoke_app` and goes away with the node's `Scope`. With `on_action` on the same node, a release
/// inside reports `Up` and then the click; after a `Cancel` the release clicks nothing.
pub fn SceneDriver::on_drag(
  self : SceneDriver,
  node : NodeHandle,
  handler : (DragEvent) -> Unit,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = match self.drag_hook {
    Some(h) => h
    None => {
      let h = self.make_drag_hook()
      self.drag_hook = Some(h)
      h
    }
  }
  let key = pack_id(node.id())
  if !hook.handlers.contains(key) {
    node
    .scope()
    .on_cleanup(() => {
      hook.handlers.remove(key)
      // The session on this node ends with it; the owner is gone, so nothing hears it.
      if self.pointer is Some({ drag: Some(ds), .. }) && pack_id(ds.id) == key {
        self.pointer = None
      }
    })
  }
  hook.handlers[key] = handler
  self.publish_hook().publish_rect(node)
  true
}

///|
/// Ends the open drag, if any, with `Cancel`, and with it the press: the release clicks nothing.
/// Returns whether a drag was open.
pub fn SceneDriver::cancel_drag(self : SceneDriver) -> Bool {
  guard self.pointer is Some({ drag: Some(_), .. }) else { return false }
  self.end_pointer(Cancel)
}

///|
/// Whether a drag session is open.
pub fn SceneDriver::dragging(self : SceneDriver) -> Bool {
  self.pointer is Some({ drag: Some(_), .. })
}

///|
/// Track a drag container or drop zone without making it a drag source.
/// The reader returns its last accepted window rectangle while eligible.
pub fn SceneDriver::track_drag_bounds(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @nb.Rect? {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return () => None
  }
  let hook = self.publish_hook()
  hook.publish_rect(node)
  () => {
    if node.is_alive() && self.pointer_ok(node.id()) {
      (hook.rect)(node.id())
    } else {
      None
    }
  }
}
