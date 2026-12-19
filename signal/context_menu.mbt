///|
/// Context menus. A Secondary press goes to the topmost node of the last accepted frame under
/// the pointer and bubbles up its ancestors, within that node's layer, to the nearest node with a
/// handler from `on_context_menu` that may take input now. It never reaches a covered sibling and
/// never leaves an overlay for the layers below. A press the layer stack takes (outside a
/// dismissible layer, or under a modal) opens no menu.
///
/// The menu takes the pointer: before its handler runs, the primary pointer's session ends with
/// `Cancel` (rule F), so a press held through the right click clicks nothing on release and an
/// open drag hears `Cancel`.
///
/// Built by the first `on_context_menu`, so a driver without context menus links none of it.
priv struct ContextHook {
  handlers : Map[UInt64, Bound[(Float, Float) -> Unit]]
  /// Runs the handler a Secondary press at the point reaches; whether one ran.
  open : (Float, Float) -> Bool
}

///|
/// Calls `handler` with the pointer position when a Secondary press lands on `node` or inside
/// it and no nearer node takes it. The handler belongs to the node's `Scope`. Refuses while a
/// frame is in flight and for a node that is not alive or not in this scene.
pub fn SceneDriver::on_context_menu(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Float, Float) -> Unit,
) -> Bool {
  guard !self.graph.is_write_gate_closed() &&
    physical_equal(node.scene(), self.scene) &&
    node.is_alive() else {
    return false
  }
  let hook = match self.context_hook {
    Some(h) => h
    None => {
      let handlers = Map([])
      let h : ContextHook = {
        handlers,
        open: (x, y) => self.open_context_menu(handlers, x, y),
      }
      self.context_hook = Some(h)
      h
    }
  }
  let k = pack_id(node.id())
  let scope = node.scope()
  if !hook.handlers.contains(k) {
    scope.on_cleanup(() => hook.handlers.remove(k))
  }
  hook.handlers[k] = { scope, run: handler, }
  true
}

///|
/// Runs the context menu handler a Secondary press at `(x, y)` reaches, if any.
fn SceneDriver::open_context_menu(
  self : SceneDriver,
  handlers : Map[UInt64, Bound[(Float, Float) -> Unit]],
  x : Float,
  y : Float,
) -> Bool {
  let scene = self.scene
  let top = scene.hit_test_accepted(x, y)
  guard top.is_present() &&
    scene.is_valid(top) &&
    scene.is_node_interactive_in_stack(top) else {
    return false
  }
  let layer = scene.layer_index_of(top)
  let found : Ref[(@engine.StableId, Bound[(Float, Float) -> Unit])?] = Ref(
    None,
  )
  scene.ax_live_is_hidden(top, p => {
    let at = engine_unpack(p)
    if scene.layer_index_of(at) != layer {
      return true
    }
    match handlers.get(pack_id(at)) {
      // A disabled or hidden node passes the press on to its ancestors.
      Some(b) if self.native_available(at, b.scope) && self.layer_ok(at) => {
        found.val = Some((at, b))
        true
      }
      _ => false
    }
  })
  |> ignore
  guard found.val is Some((at, b)) else { return false }
  // The Cancel runs app code (a drag's handler) and the settle after it applies what that code
  // did; the handler runs only if its node, its registration and their fitness all survived.
  self.release_pointer()
  self.settle(true) |> ignore
  guard handlers.get(pack_id(at)) is Some(now) &&
    physical_equal(now, b) &&
    scene.is_node_interactive_in_stack(at) &&
    self.native_available(at, b.scope) &&
    self.layer_ok(at) else {
    return false
  }
  self.invoke_app(() => (b.run)(x, y))
  true
}

///|
/// Ends the primary pointer's session with `Cancel` and drops hover and the engine's capture,
/// as a host must before it shows a native popup menu that takes the pointer: the release of
/// a press held meanwhile clicks nothing, an open drag hears `Cancel`, and a press sequence the
/// layer stack was swallowing ends. Returns whether a press or drag was open. While a frame is
/// in flight the same work waits in line with the other input and `false` is returned.
pub fn SceneDriver::cancel_pointer_capture(self : SceneDriver) -> Bool {
  guard self.begin_consume(Deliver(() => self.apply_cancel_capture() |> ignore)) else {
    return false
  }
  let open = self.apply_cancel_capture()
  self.end_consume()
  open
}

///|
/// `cancel_pointer_capture`, delivered now or from the input queue.
fn SceneDriver::apply_cancel_capture(self : SceneDriver) -> Bool {
  let open = self.pointer is Some(_)
  self.release_pointer()
  // Hover moved: the tooltip pick is derived from it (rule A).
  self.settle(true) |> ignore
  open
}

///|
/// The pointer side of `cancel_pointer_capture`, without the settle.
fn SceneDriver::release_pointer(self : SceneDriver) -> Unit {
  // A primary Cancel ends the session and any sequence the layer stack swallows.
  if self.layers is Some(l) {
    l.pointer(0.0, 0.0, Cancel, Primary) |> ignore
  }
  self.end_pointer(Cancel) |> ignore
  self.scene.cancel_active_pointer_and_hover() |> ignore
}
