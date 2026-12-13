///|
/// Primary-pointer drag report delivered to `Element::on_drag` handlers.
/// `phase` is `Down` (session start), `Move`, `Up` (session end) or `Cancel`.
/// Coordinates are logical window points. `rect` is the bound node's absolute
/// rect sampled at `Down` and stays fixed for the whole session.
#derive(Eq, Debug)
pub(all) struct DragEvent {
  phase : @engine.PointerPhase
  x_pt : Float
  y_pt : Float
  start_x_pt : Float
  start_y_pt : Float
  rect : @nb.Rect
}

///|
/// Bind a primary-pointer drag handler. A session lives exactly as long as the
/// runtime's pointer capture of this node: a `Down` captured against the accepted frame
/// opens it (only if the live view still binds `on_drag` on an enabled, interactive node),
/// `Move` and `Up` for that pointer sequence are delivered even outside the node, and every
/// session ends with exactly one `Up` or `Cancel`. `Cancel` comes from a host cancel, Esc /
/// `Cmd+.` (consumed by the runtime), `Runtime::cancel_pointer_capture`, a new `Down`, or a
/// reconcile that ends the capture (a modal opening, the node vanishing, becoming disabled
/// or dropping `on_drag`). `rect` is the captured hit rect from the accepted frame.
/// With `on_click` on the same node, a release inside reports `Up` and then the click.
/// `Runtime::dispose` drops a session silently.
pub fn[Msg] Element::on_drag(
  self : Element[Msg],
  handler : (DragEvent) -> Msg,
) -> Element[Msg] {
  self.assert_unsealed()
  self.action = match self.action {
    Some(a) => Some({ ..a, drag: Some(handler), })
    None => Some({ ..ActionEntry::empty(), drag: Some(handler), })
  }
  self
}

///|
fn[Msg] ActionTable::drag_handler(
  self : ActionTable[Msg],
  scope : Int32,
  slot : Int32,
) -> ((DragEvent) -> Msg)? {
  if scope != 0 || slot < 0 || slot >= self.entries.length() {
    return None
  }
  self.entries[slot].drag
}

///|
priv struct DragSession[Msg] {
  seq_id : UInt32
  id : @engine.StableId
  start_x : Float
  start_y : Float
  rect : @nb.Rect
  mut last_x : Float
  mut last_y : Float
  mut handler : (DragEvent) -> Msg
}

///|
fn[Msg] DragSession::event(
  self : DragSession[Msg],
  phase : @engine.PointerPhase,
) -> DragEvent {
  {
    phase,
    x_pt: self.last_x,
    y_pt: self.last_y,
    start_x_pt: self.start_x,
    start_y_pt: self.start_y,
    rect: self.rect,
  }
}

///|
/// Live drag binding of `id` while it still holds the pointer capture, is interactive in the
/// layer stack, is enabled and its latest lowered action binds `on_drag`.
fn[State, Msg] Runtime::live_drag_handler(
  self : Runtime[State, Msg],
  id : @engine.StableId,
) -> ((DragEvent) -> Msg)? {
  guard self.scene.captured_pointer() == id &&
    self.scene.is_node_interactive_in_stack(id) &&
    (self.scene.control_flags_of(id) & @engine.ctrl_disabled) == 0U else {
    return None
  }
  match self.scene.action_ref(id) {
    Some((scope, slot)) => self.pending_actions.drag_handler(scope, slot)
    None => None
  }
}

///|
/// Open a session for a freshly captured node. Callers reconcile any pending view first so
/// the live binding, not a stale one, decides whether the drag starts.
fn[State, Msg] Runtime::begin_drag(
  self : Runtime[State, Msg],
  id : @engine.StableId,
  seq_id : UInt32,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  guard self.live_drag_handler(id) is Some(handler) else { return false }
  let session : DragSession[Msg] = {
    seq_id,
    id,
    start_x: x_pt,
    start_y: y_pt,
    rect: self.scene.captured_rect(),
    last_x: x_pt,
    last_y: y_pt,
    handler,
  }
  self.drag = Some(session)
  self.dispatch_msg(handler(session.event(Down)))
  true
}

///|
/// Deliver `Move` / `Up` / `Cancel` for the active session when `seq_id` matches.
fn[State, Msg] Runtime::drag_pointer(
  self : Runtime[State, Msg],
  seq_id : UInt32,
  phase : @engine.PointerPhase,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  guard self.drag is Some(d) && d.seq_id == seq_id && !(phase is Down) else {
    return false
  }
  // Host cancels may carry no meaningful position; keep the last reported one.
  if !(phase is Cancel) {
    d.last_x = x_pt
    d.last_y = y_pt
  }
  if !(phase is Move) {
    self.drag = None
  }
  self.dispatch_msg((d.handler)(d.event(phase)))
  true
}

///|
/// End the active session with `Cancel` at the last reported pointer position.
fn[State, Msg] Runtime::cancel_drag(self : Runtime[State, Msg]) -> Bool {
  guard self.drag is Some(d) else { return false }
  self.drag = None
  self.dispatch_msg((d.handler)(d.event(Cancel)))
  true
}

///|
/// After a reconcile, follow the live handler or cancel when the capture ended or the node
/// vanished, became disabled or stopped binding `on_drag`.
fn[State, Msg] Runtime::revalidate_drag(self : Runtime[State, Msg]) -> Bool {
  guard self.drag is Some(d) else { return false }
  match self.live_drag_handler(d.id) {
    Some(h) => {
      d.handler = h
      false
    }
    None => self.cancel_drag()
  }
}
