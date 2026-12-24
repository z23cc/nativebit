///|
/// A pending request for the host to present a native popup context menu at a safe turn point.
/// Never assumes a `ContextMenuDismissed` event: the request is consumed once before popup,
/// active pointer capture is cancelled first, and any selection arrives asynchronously via
/// `HostCommand::MenuCommand`.
#derive(Eq, Debug)
pub(all) struct ContextMenuRequest {
  bytes : FixedArray[Byte]
  x_pt : Float
  y_pt : Float
  trigger_seq_id : UInt32
}

///|
/// Context menus. A Secondary press goes to the topmost node of the last accepted frame under
/// the pointer and bubbles up its ancestors, within that node's layer, to the nearest node with a
/// handler from `on_context_menu` / `on_context_menu_with_seq` that may take input now. It never
/// reaches a covered sibling and never leaves an overlay for the layers below. A press the layer
/// stack takes (outside a dismissible layer, or under a modal) opens no menu.
///
/// The menu takes the pointer: before its handler runs, the primary pointer's session ends with
/// `Cancel` (rule F), so a press held through the right click clicks nothing on release and an
/// open drag hears `Cancel`.
///
/// Built by the first context menu registration or request, so a driver without context menus
/// links none of it.
priv struct ContextHook {
  handlers : Map[UInt64, MenuHandler]
  /// The scope each registration lives in (rule J3): disposed when the node's scope or the
  /// registration's owner goes, or when a new registration replaces it, and removing only its own
  /// handler, so a late cleanup never takes away a newer binding on the same node.
  regs : Map[UInt64, Scope]
  /// The `seq_id` of the Secondary `Down` that triggered the most recent context menu handler.
  mut last_trigger_seq : UInt32
  /// Latest unconsumed native popup request staged for the host's next safe turn point.
  mut pending_popup : ContextMenuRequest?
  /// Runs the handler a Secondary press at the point reaches; whether one ran.
  open : (Float, Float, UInt32) -> Bool
}

///|
priv struct MenuHandler {
  scope : Scope
  /// Whether a press at the point is for this node. Otherwise it goes on to the ancestors.
  accepts : ((Float, Float) -> Bool)?
  run : (Float, Float, UInt32) -> Unit
}

///|
fn SceneDriver::ensure_context_hook(self : SceneDriver) -> ContextHook {
  match self.context_hook {
    Some(h) => h
    None => {
      let handlers = Map([])
      let h : ContextHook = {
        handlers,
        regs: Map([]),
        last_trigger_seq: 0U,
        pending_popup: None,
        open: (x, y, seq_id) => self.open_context_menu(handlers, x, y, seq_id),
      }
      self.context_hook = Some(h)
      // The hook holds the driver that holds it, which reference counting never frees.
      self.root_scope.on_cleanup(() => self.context_hook = None)
      h
    }
  }
}

///|
/// Calls `handler` with the pointer position when a Secondary press lands on `node` or inside
/// it and no nearer node takes it. The handler belongs to the node's `Scope` and, given an
/// `owner`, to that scope too: whichever goes first takes the handler away (rule J2). A new
/// registration on the node replaces this one. Refuses while a frame is in flight, for a node
/// that is not alive or not in this scene, and for a disposed owner or one of another graph.
///
/// `accepts` is asked with the same position first. Where it says no, on a control inside that
/// has its own use for the press say, the press goes on to the nodes around `node`.
pub fn SceneDriver::on_context_menu(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Float, Float) -> Unit,
  owner? : Scope,
  accepts? : (Float, Float) -> Bool,
) -> Bool {
  self.on_context_menu_with_seq(
    node,
    (x, y, _) => handler(x, y),
    owner?,
    accepts?,
  )
}

///|
/// Like `on_context_menu`, also delivering the triggering Secondary press's `trigger_seq_id`
/// so the app can pass it to `request_context_menu` / native `popup_context_menu` for strict
/// late Secondary `Up` suppression.
pub fn SceneDriver::on_context_menu_with_seq(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Float, Float, UInt32) -> Unit,
  owner? : Scope,
  accepts? : (Float, Float) -> Bool,
) -> Bool {
  guard !self.graph.is_write_gate_closed() &&
    physical_equal(node.scene(), self.scene) &&
    node.is_alive() else {
    return false
  }
  if owner is Some(o) &&
    (o.is_disposed() || !physical_equal(o.graph(), self.graph)) {
    return false
  }
  let hook = self.ensure_context_hook()
  let k = pack_id(node.id())
  let scope = node.scope()
  let bound : MenuHandler = { scope, accepts, run: handler, }
  let reg = scope.child()
  reg.on_cleanup(() => {
    if hook.handlers.get(k) is Some(b) && physical_equal(b, bound) {
      hook.handlers.remove(k)
      hook.regs.remove(k)
    }
  })
  if owner is Some(o) {
    let link = o.child()
    link.on_cleanup(() => reg.dispose())
    reg.on_cleanup(() => link.dispose())
  }
  let previous = hook.regs.get(k)
  hook.handlers[k] = bound
  hook.regs[k] = reg
  if previous is Some(p) {
    p.dispose()
  }
  true
}

///|
/// The `trigger_seq_id` of the Secondary `Down` that most recently invoked a context menu
/// handler, or `0` if none has.
pub fn SceneDriver::last_context_menu_seq(self : SceneDriver) -> UInt32 {
  match self.context_hook {
    Some(h) => h.last_trigger_seq
    None => 0U
  }
}

///|
/// Stages an encoded `NBMN` context menu popup for the host to present at the next safe turn
/// point (outside any frame in flight and after cancelling active pointer capture). When
/// `trigger_seq_id` is omitted, inherits `last_context_menu_seq()`. Replaces any earlier
/// unconsumed request; refuses an empty payload.
pub fn SceneDriver::request_context_menu(
  self : SceneDriver,
  bytes : FixedArray[Byte],
  x_pt : Float,
  y_pt : Float,
  trigger_seq_id? : UInt32,
) -> Bool {
  guard !bytes.is_empty() else { return false }
  let hook = self.ensure_context_hook()
  let seq = match trigger_seq_id {
    Some(s) => s
    None => hook.last_trigger_seq
  }
  hook.pending_popup = Some({ bytes, x_pt, y_pt, trigger_seq_id: seq, })
  true
}

///|
/// Takes the pending native context menu popup request at a safe turn point (write gate open
/// and not inside input consumption), cancelling active pointer capture first so the native
/// menu tracking loop never leaves a stuck press or drag behind. Never assumes a
/// `ContextMenuDismissed` event.
pub fn SceneDriver::take_context_menu_request(
  self : SceneDriver,
) -> ContextMenuRequest? {
  guard !self.graph.is_write_gate_closed() && !self.consuming else {
    return None
  }
  guard self.context_hook is Some(hook) && hook.pending_popup is Some(req) else {
    return None
  }
  hook.pending_popup = None
  self.cancel_pointer_capture() |> ignore
  Some(req)
}

///|
/// Runs the context menu handler a Secondary press at `(x, y)` reaches, if any.
fn SceneDriver::open_context_menu(
  self : SceneDriver,
  handlers : Map[UInt64, MenuHandler],
  x : Float,
  y : Float,
  seq_id : UInt32,
) -> Bool {
  let scene = self.scene
  let top = self.hit_accepted(x, y, false)
  guard top.is_present() &&
    scene.is_valid(top) &&
    scene.is_node_interactive_in_stack(top) else {
    return false
  }
  let layer = scene.layer_index_of(top)
  let found : Ref[(@engine.StableId, MenuHandler)?] = Ref(None)
  scene.ax_live_is_hidden(top, p => {
    let at = engine_unpack(p)
    if scene.layer_index_of(at) != layer {
      return true
    }
    match handlers.get(pack_id(at)) {
      // A disabled or hidden node passes the press on to its ancestors.
      Some(b) if self.native_available(at, b.scope) &&
        self.layer_ok(at) &&
        !(b.accepts is Some(ok) && !ok(x, y)) => {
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
  if self.context_hook is Some(hook) {
    hook.last_trigger_seq = seq_id
  }
  self.invoke_app(() => (b.run)(x, y, seq_id))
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
