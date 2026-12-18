///|
/// A report of one primary-pointer drag on a node bound with `SceneDriver::on_drag`.
/// `phase` is `Down` (session start), `Move`, `Up` or `Cancel`; coordinates are logical window
/// points and `rect` is the node's absolute rect sampled at `Down`.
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
priv struct DragSession {
  id : @engine.StableId
  start_x : Float
  start_y : Float
  rect : @nb.Rect
  mut last_x : Float
  mut last_y : Float
}

///|
/// The drag machinery, reachable only through `SceneDriver::on_drag`: an app that never binds
/// a drag never links any of it, and the pointer and key paths just see a `None` hook.
priv struct DragHook {
  handlers : Map[UInt64, (DragEvent) -> Unit]
  session : Ref[DragSession?]
  down : (Float, Float) -> Unit
  moved : (Float, Float) -> Unit
  up : (Float, Float) -> Unit
  cancel : () -> Bool
  key : (KeyInput) -> Bool
  /// The settle stage: ends the session with `Cancel` once its node is gone, disabled or no
  /// longer in a layer that may take input on both sides. Whether it ended one.
  revalidate : () -> Bool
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
  let session : Ref[DragSession?] = Ref(None)
  // The handler bound now, if the node is still alive, shown, enabled and interactive, and its
  // layer may take input on both the current and the accepted side.
  let live = (id : @engine.StableId) => {
    guard self.scene.is_valid(id) &&
      !self.is_hidden(id) &&
      self.scene.is_node_interactive_in_stack(id) &&
      self.layer_ok(id) &&
      (self.scene.control_flags_of(id) & @engine.ctrl_disabled) == 0U else {
      return None
    }
    handlers.get(pack_id(id))
  }
  let deliver = (
    s : DragSession,
    phase : @engine.PointerPhase,
    h : (DragEvent) -> Unit,
  ) => {
    let ev = s.event(phase)
    self.invoke_app(() => h(ev))
  }
  let end = (phase : @engine.PointerPhase) => {
    guard session.val is Some(s) else { return false }
    session.val = None
    // A cancelled drag takes its press with it: the release that follows clicks nothing.
    if phase is Cancel {
      self.pressed = 0UL
    }
    match handlers.get(pack_id(s.id)) {
      Some(h) => deliver(s, phase, h)
      None => ()
    }
    true
  }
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
    session,
    down: (x, y) => {
      // A new press ends whatever session was still open.
      end(Cancel) |> ignore
      let id = hit_node(x, y)
      guard id.is_present() && live(id) is Some(h) else { return }
      let rect = self.scene.abs_rect(id).unwrap_or(@nb.Rect::zero())
      let s : DragSession = {
        id,
        start_x: x,
        start_y: y,
        rect,
        last_x: x,
        last_y: y,
      }
      session.val = Some(s)
      deliver(s, Down, h)
    },
    moved: (x, y) => {
      guard session.val is Some(s) else { return }
      guard live(s.id) is Some(h) else {
        end(Cancel) |> ignore
        return
      }
      s.last_x = x
      s.last_y = y
      deliver(s, Move, h)
    },
    up: (x, y) => {
      guard session.val is Some(s) else { return }
      if live(s.id) is Some(_) {
        s.last_x = x
        s.last_y = y
        end(Up) |> ignore
      } else {
        end(Cancel) |> ignore
      }
    },
    cancel: () => end(Cancel),
    key: ev => {
      guard session.val is Some(_) else { return false }
      let is_esc = ev.key_code == @engine.vk_escape && ev.mods == 0U
      let is_dot = ev.chars == "." && ev.mods == self.primary_mod
      guard is_esc || is_dot else { return false }
      end(Cancel) |> ignore
      true
    },
    revalidate: () => {
      guard session.val is Some(s) && live(s.id) is None else { return false }
      end(Cancel)
    },
  }
}

///|
/// Binds a single-node drag on `node`. A press on the node, or on a descendant that is not
/// itself a drag, opens a session that owns the pointer until it ends: `Move` and `Up` reach
/// `handler` wherever the pointer is, and every session ends with exactly one `Up` or `Cancel`.
/// `Cancel` comes from a pointer cancel (window focus loss), Esc or the primary modifier with
/// `.`, `SceneDriver::cancel_drag`, a new press, or the node being released, hidden, disabled
/// or covered by an overlay; the last three are found by the settle that ends the batch which made
/// them, or at the next pointer event. The handler runs through `invoke_app` and goes away with the node's
/// `Scope`. With `on_action` on the same node, a release inside reports `Up` and then the click;
/// after a `Cancel` the release clicks nothing.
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
  hook.handlers[key] = handler
  node.scope().on_cleanup(() => hook.handlers.remove(key))
  true
}

///|
/// Ends the open drag, if any, with `Cancel`. Returns whether a session was open.
pub fn SceneDriver::cancel_drag(self : SceneDriver) -> Bool {
  match self.drag_hook {
    Some(h) => (h.cancel)()
    None => false
  }
}

///|
/// Whether a drag session is open.
pub fn SceneDriver::dragging(self : SceneDriver) -> Bool {
  match self.drag_hook {
    Some(h) => h.session.val is Some(_)
    None => false
  }
}
