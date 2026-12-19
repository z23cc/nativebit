///|
/// An open drag: the node bound with `SceneDriver::on_drag` that took the press, where the press
/// started, and the node's rect as its last accepted frame published it (rule G2), so a value read
/// from the rect matches what the user pointed at.
priv struct DragSession {
  id : @engine.StableId
  start_x : Float
  start_y : Float
  rect : @nb.Rect
  mut last_x : Float
  mut last_y : Float
}

///|
/// The one session of the primary pointer (rule F1), held in `SceneDriver.pointer`; `None` is
/// Idle. A press arms `click`, the Click target under it, with `key`, the record key that node
/// published (rule G1), and opens `drag` when a drag node took it. The session ends at Up, at
/// Cancel, at any new Down, or when a check finds its node no longer fit for input (rule F3).
priv struct PointerSession {
  mut click : @engine.StableId
  key : UInt64?
  drag : DragSession?
}

///|
/// Rule F3: whether pointer input may still go to `id`, read now: the node is alive in its
/// generation, neither it nor its list is disabled, it is shown and interactive, its layer may take
/// input on both sides, and the root is still mounted.
fn SceneDriver::pointer_ok(self : SceneDriver, id : @engine.StableId) -> Bool {
  self.has_live_root() &&
  self.scene.is_valid(id) &&
  !self.control_disabled(id) &&
  !self.is_hidden(id) &&
  self.scene.is_node_interactive_in_stack(id) &&
  self.layer_ok(id)
}

///|
/// Ends the session, if any, with `phase` (`Up` or `Cancel`); an open drag hears it once. Whether
/// a session was open.
fn SceneDriver::end_pointer(
  self : SceneDriver,
  phase : @engine.PointerPhase,
) -> Bool {
  guard self.pointer is Some(s) else { return false }
  self.pointer = None
  if s.drag is Some(ds) && self.drag_hook is Some(h) {
    (h.deliver)(ds, phase)
  }
  true
}

///|
/// The one check of rule F3, run as settle step 3.3 and before each Move and Up: a session whose
/// node is no longer fit for input ends, an open drag with Cancel, and its press clicks nothing.
/// Whether it ended one.
fn SceneDriver::check_pointer(self : SceneDriver) -> Bool {
  guard self.pointer is Some(s) else { return false }
  let ok = match s.drag {
    Some(ds) =>
      self.pointer_ok(ds.id) && self.drag_hook is Some(h) && (h.bound)(ds.id)
    None => self.pointer_ok(s.click)
  }
  !ok && self.end_pointer(Cancel)
}

///|
/// Primary pointer input after the layer hook and the outside-press handlers (§2.1).
fn SceneDriver::apply_pointer_inner(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button : @engine.PointerButton,
) -> Unit {
  guard button is Primary else { return }
  match phase {
    Down => {
      // A press with nothing focusable under it leaves focus, and so the
      // composition, alone (P2.7: the IME is discarded only when focus leaves
      // the field).
      let top = self.scene.hit_test_accepted(x, y, require_action=false)
      if top.is_present() {
        let target = self.focus_target(top)
        if target.is_present() && self.layer_ok(target) {
          self.focus_node(target) |> ignore
        }
      }
      let hit = self.scene.hit_test_accepted(x, y, require_action=true)
      let click = if self.layer_ok(hit) && self.accepted_entry(hit) is Some(_) {
        hit
      } else {
        @engine.StableId::invalid()
      }
      let drag = match self.drag_hook {
        Some(h) => (h.start)(x, y)
        None => None
      }
      guard click.is_present() || drag is Some(_) else { return }
      let key = match self.publish {
        Some(p) if click.is_present() => (p.key)(click)
        _ => None
      }
      // The press is in place before the drag hears Down, so a Cancel its handler causes ends
      // the press too (rule F4).
      self.pointer = Some({ click, key, drag, })
      if drag is Some(ds) && self.drag_hook is Some(h) {
        (h.deliver)(ds, Down)
      }
    }
    Move => {
      guard self.pointer is Some({ drag: Some(ds), .. }) &&
        self.drag_hook is Some(h) else {
        return
      }
      guard !self.check_pointer() else { return }
      ds.last_x = x
      ds.last_y = y
      (h.deliver)(ds, Move)
    }
    Up => {
      guard self.pointer is Some(s) else { return }
      guard !self.check_pointer() else { return }
      if s.drag is Some(ds) {
        ds.last_x = x
        ds.last_y = y
      }
      self.end_pointer(Up) |> ignore
      guard s.click.is_present() else { return }
      let hit = self.scene.hit_test_accepted(x, y, require_action=true)
      if pack_id(hit) == pack_id(s.click) &&
        self.layer_ok(hit) &&
        self.accepted_entry(hit) is Some(e) {
        self.input_record = s.key
        self.invoke(e, hit)
        self.input_record = None
      }
    }
    Cancel => self.end_pointer(Cancel) |> ignore
  }
}

///|
/// The record key the node being activated published when this input found it: at Down for a
/// click, at the request for AX Press (rule G2). A row reads it to act on the record the user saw,
/// wherever that record is now. `None` outside such an activation, for keyboard input (which acts
/// on the current cursor) and for nodes without `bind_record_key`.
pub fn SceneDriver::input_record(self : SceneDriver) -> UInt64? {
  self.input_record
}
