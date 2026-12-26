///|
/// An open drag: the node bound with `SceneDriver::on_drag` that took the press, where the press
/// started, and the node's rect as its last accepted frame published it (rule G2), so a value read
/// from the rect matches what the user pointed at. `map` is how that frame put the node in the
/// window. It holds for the whole session, whatever moves the node meanwhile, and makes local
/// points of every pointer position as it comes in.
priv struct DragSession {
  id : @engine.StableId
  map : @engine.NodeMap
  start_x : Float
  start_y : Float
  rect : @nb.Rect
  /// The record that frame showed around the node.
  record : UInt64?
  mut last_x : Float
  mut last_y : Float
  mut window_x : Float
  mut window_y : Float
  /// The press's host event time, its number and modifiers.
  down_ns : UInt64
  press_no : UInt32
  mut mods : UInt32
  down_mods : UInt32
  /// Whether the release would click something.
  mut on_control : Bool
  /// Whether the handler took the press for itself, so that its release clicks nothing.
  mut claimed : Bool
}

///|
fn DragSession::move_to(self : DragSession, x : Float, y : Float) -> Unit {
  let (lx, ly) = self.map.unmap_point(x, y)
  self.last_x = lx
  self.last_y = ly
  self.window_x = x
  self.window_y = y
}

///|
/// An open text-selection drag (rule L3): the field a press landed in, the
/// exact shown text its accepted geometry was read from, and where the frame
/// of the press drew it. The session lives only while the buffer still shows
/// that text. A zoom or a layout change under a still pointer selects
/// nothing inside the field. Wheel and edge scrolling advance the text.
priv struct TextDragSession {
  id : @engine.StableId
  text : String
  /// `Scene::accepted_text` of that frame.
  mut at : @engine.NodeMap
  /// The frame `at` is from, by `accepted`.
  mut seen : Int32
  mut edge : Bool
}

///|
fn SceneDriver::text_drag(
  self : SceneDriver,
  id : @engine.StableId,
  text : String,
) -> TextDragSession? {
  self.scene
  .accepted_text(id)
  .map(at => { id, text, at, seen: self.accepted, edge: false, })
}

///|
/// The press geometry follows the wheel and the scrolling edge of a drag.
fn SceneDriver::text_drag_at(
  self : SceneDriver,
  ts : TextDragSession,
) -> @engine.NodeMap {
  if (
      (ts.edge && self.accepted > ts.seen) ||
      (self.wheeled >= ts.seen && self.accepted > self.wheeled)
    ) &&
    self.scene.accepted_text(ts.id) is Some(at) {
    ts.at = at
    ts.seen = self.accepted
  }
  ts.at
}

///|
/// The one session of the primary pointer (rule F1), held in `SceneDriver.pointer`; `None` is
/// Idle. A press arms `click`, the Click target under it, with `key`, the record key that node
/// published (rule G1), opens `drag` when a drag node took it, and opens `text` when it
/// landed in a plain text field without an explicit drag handler (rule L3). The session ends at Up, at
/// Cancel, at any new Down, or when a check finds its node no longer fit for input (rule F3).
priv struct PointerSession {
  click : @engine.StableId
  key : UInt64?
  drag : DragSession?
  text : TextDragSession?
}

///|
/// The primary press as the scene has it, from `Down` to whatever ends it. A press that opened no
/// session, on nothing or on a node that is only drawn pressed, is held here all the same.
priv struct ScenePress {
  /// The number the last press got. Each gets its own, never `0`, which the scene takes for none.
  mut last : UInt32
  /// The number of the press held now, `0` without one.
  mut seq : UInt32
  /// The host's number for it, `0` when unnumbered.
  mut host : UInt32
}

///|
fn ScenePress::new() -> ScenePress {
  { last: 0U, seq: 0U, host: 0U, }
}

///|
/// A move in the scene: what the pointer is over, and whether it is still over what it pressed.
fn SceneDriver::scene_move(self : SceneDriver, x : Float, y : Float) -> Unit {
  match self.ext {
    Some({ hover: Some(f), .. }) => f(x, y)
    _ => self.scene.apply_pointer(0U, Move, x, y) |> ignore
  }
}

///|
/// Gives a press to the scene, which draws what is pressed. Focus, clicks and text are the
/// driver's, and only a move hovers, so that a press out of nowhere opens no tooltip.
fn SceneDriver::press_scene(
  self : SceneDriver,
  x : Float,
  y : Float,
  host : UInt32,
) -> Unit {
  let press = self.press
  press.last += 1U
  if press.last == 0U {
    press.last = 1U
  }
  press.seq = press.last
  press.host = host
  self.scene.apply_pointer_ext(
    press.seq,
    Down,
    x,
    y,
    preserve_focus=true,
    hover=false,
  )
  |> ignore
  // A layer on its way out is still shown, but takes no press.
  let held = self.scene.captured_pointer()
  if held.is_present() && !self.layer_ok(held) {
    self.scene.apply_pointer_ext(press.seq, Cancel, x, y) |> ignore
  }
}

///|
/// Gives up what the scene holds of the press. Every end of a press comes here before application
/// code hears of it, so what that code reads or starts finds no old press. To the scene a release
/// is a cancel too: the click is the driver's.
fn SceneDriver::release_scene(self : SceneDriver) -> Unit {
  let seq = self.press.seq
  guard seq != 0U else { return }
  self.press.seq = 0U
  self.press.host = 0U
  self.scene.apply_pointer_ext(seq, Cancel, 0.0, 0.0) |> ignore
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
/// Ends the press and its session, if any, with `phase` (`Up` or `Cancel`); an open drag hears it
/// once, after the scene let go. Whether a session was open.
fn SceneDriver::end_pointer(
  self : SceneDriver,
  phase : @engine.PointerPhase,
) -> Bool {
  self.release_scene()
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
  if self.lock is Some(lock) && !self.pointer_ok(lock.owner) {
    (lock.finish)(Unmounted)
  }
  guard self.pointer is Some(s) else { return false }
  let ok = match s.text {
    Some(ts) =>
      self.pointer_ok(ts.id) &&
      self.input_focus() == ts.id &&
      (match self.fields.get(pack_id(ts.id)) {
        Some(Plain(b, _)) => b.state.text == ts.text
        _ => false
      })
    None =>
      match s.drag {
        Some(ds) =>
          self.pointer_ok(ds.id) &&
          self.drag_hook is Some(h) &&
          (h.bound)(ds.id)
        None => self.pointer_ok(s.click)
      }
  }
  !ok && self.end_pointer(Cancel)
}

///|
/// The caret offset the accepted frame's geometry for field `id`, drawn at
/// `at`, reads at viewport `(x, y)` (rule L3): the published glyphs of the last
/// `Accepted` frame, never the live layout, and only while the buffer
/// still shows the exact text those glyphs were shaped from.
fn SceneDriver::text_pointer_offset(
  self : SceneDriver,
  id : @engine.StableId,
  at : @engine.NodeMap,
  x : Float,
  y : Float,
) -> (Int32, @engine.CaretAffinity)? {
  guard self.publish is Some(p) && (p.text_geom)(id) is Some(g) else {
    return None
  }
  guard self.fields.get(pack_id(id)) is Some(Plain(b, _)) &&
    b.state.text == g.text else {
    return None
  }
  guard self.input_shaper is Some(shaper) else { return None }
  let (x, y) = at.unmap_point(x, y)
  @engine.hit_test_visual_text(shaper, g.text, g.shape, g.font_size, x, y)
}

///|
/// A press in the plain field `id` (rule L3), after focus — and with it
/// any handoff commit of the previous owner — is settled: fold the old
/// selection to the caret under the pointer and open the drag that
/// extends it. A click outside a live composition's marked range commits
/// the composition first, as the Elm runtime does; if that commit's
/// filter changes the text, the accepted offset no longer names this
/// text instance and the press positions nothing. Returns the session
/// the press opens, `None` when the press is not in a plain field or no
/// accepted geometry matches its text.
fn SceneDriver::press_text_field(
  self : SceneDriver,
  id : @engine.StableId,
  x : Float,
  y : Float,
) -> TextDragSession? {
  guard self.publish is Some(p) && (p.text_geom)(id) is Some(g) else {
    return None
  }
  guard self.fields.get(pack_id(id)) is Some(Plain(b, key)) &&
    b.state.text == g.text else {
    return None
  }
  guard self.text_drag(id, g.text) is Some(ts) &&
    self.text_pointer_offset(id, ts.at, x, y) is Some((off, aff)) else {
    return None
  }
  let st = b.state
  if st.has_marked() &&
    (off < st.marked_start || off > st.marked_start + st.marked_len) {
    // What the app makes of the commit, selection included, outranks the
    // press, as in Elm: a write after the commit's own ends it.
    let version = b.version.peek() + 1
    self.edit_field(Plain(b, key), _ => {
      b.unmark() |> ignore
      true
    })
    |> ignore
    guard b.version.peek() == version && b.state.text == g.text else {
      return None
    }
  }
  self.edit_field(Plain(b, key), _ => b.apply_pointer_caret(off, aff)) |> ignore
  Some({ ..ts, text: b.state.text, })
}

///|
/// A text drag at `(x, y)`: extend the selection from the anchor the
/// press folded, in the text as the press found it (rule L3).
fn SceneDriver::extend_text_selection(
  self : SceneDriver,
  ts : TextDragSession,
  x : Float,
  y : Float,
) -> Unit {
  guard self.fields.get(pack_id(ts.id)) is Some(Plain(b, key)) &&
    b.state.text == ts.text else {
    return
  }
  guard self.text_pointer_offset(ts.id, self.text_drag_at(ts), x, y)
    is Some((off, aff)) else {
    return
  }
  self.edit_field(Plain(b, key), _ => {
    b.apply_pointer_caret(off, aff, extend_selection=true)
  })
  |> ignore
}

///|
/// The pointer hit test of the driver: the extension's presented one when it
/// set `hit`, else the plain accepted-snapshot one.
fn SceneDriver::hit_accepted(
  self : SceneDriver,
  x : Float,
  y : Float,
  require_action : Bool,
) -> @engine.StableId {
  match self.ext {
    Some({ hit: Some(f), .. }) => f(x, y, require_action)
    _ => self.scene.hit_test_accepted(x, y, require_action~)
  }
}

///|
/// Primary pointer input after the layer hook and the outside-press handlers (§2.1).
fn SceneDriver::apply_pointer_inner(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button : @engine.PointerButton,
  now_ns : UInt64,
  seq_id : UInt32,
  mods : UInt32,
) -> Unit {
  guard button is Primary else { return }
  if self.painters is Some(_) && self.code is Some(hook) {
    for cf in hook.fields {
      if cf.hover_code is Some(hover) {
        hover(x, y, phase is Move && self.pointer is None)
      }
    }
  }
  match phase {
    Down => {
      // A press that moves focus commits a composing old owner first, inside `focus_node`
      // (rule L1), before anything here reads a text value.
      let top = self.hit_accepted(x, y, false)
      let target = if top.is_present() {
        self.focus_target(top)
      } else {
        @engine.StableId::invalid()
      }
      if target.is_present() && self.layer_ok(target) {
        self.focus_node(target, pointer=true) |> ignore
        if self.fields.get(pack_id(target)) is Some(Secret(s, _)) {
          s.selected = false
        }
      }
      // A press in a plain text field folds its selection to the pointer
      // caret unless the app explicitly captured this drag (rule F).
      let drag_asked = match self.drag_hook {
        Some(h) => (h.start)(x, y, now_ns, mods)
        None => None
      }
      let text_sess = if target.is_present() &&
        self.layer_ok(target) &&
        self.scene.focused_id() == target &&
        drag_asked is None {
        self.press_text_field(target, x, y)
      } else {
        None
      }
      let hit = self.hit_accepted(x, y, true)
      let click = if self.layer_ok(hit) && self.accepted_entry(hit) is Some(_) {
        hit
      } else {
        @engine.StableId::invalid()
      }
      let drag = drag_asked
      // A press on nothing takes the focus from a control, before a drag handler places it anew. A
      // field keeps it, and with it the composition (P2.7), and so does a view of the host.
      if !target.is_present() &&
        !click.is_present() &&
        drag is None &&
        !self.keeps_focus(self.scene.focused_id()) &&
        self.scene.blur_at(x, y) {
        self.sync_ime_owner() |> ignore
      }
      self.press_scene(x, y, seq_id)
      guard click.is_present() || drag is Some(_) || text_sess is Some(_) else {
        return
      }
      let key = match self.publish {
        Some(p) if click.is_present() => (p.key)(click)
        _ => None
      }
      // The press is in place before the drag hears Down, so a Cancel its handler causes ends
      // the press too (rule F4).
      self.pointer = Some({ click, key, drag, text: text_sess, })
      if drag is Some(ds) && self.drag_hook is Some(h) {
        ds.on_control = click.is_present()
        (h.deliver)(ds, Down)
      }
    }
    Move => {
      // A layered root tracks hover in its layer hook. A drag owns the pointer (rule F5).
      if self.layers is None && !self.dragging() {
        self.scene_move(x, y)
      }
      if self.pointer is Some({ text: Some(ts), .. }) {
        guard !self.check_pointer() else { return }
        self.extend_text_selection(ts, x, y)
        ts.edge = self.scene.accepted_node(ts.id) is Some(shown) &&
          !shown.contains(x, y)
        return
      }
      guard self.pointer is Some({ drag: Some(ds), .. }) &&
        self.drag_hook is Some(h) else {
        return
      }
      guard !self.check_pointer() else { return }
      ds.mods = mods
      ds.move_to(x, y)
      (h.deliver)(ds, Move)
    }
    Up => {
      guard self.pointer is Some(s) else {
        self.release_scene()
        return
      }
      guard !self.check_pointer() else { return }
      self.release_scene()
      if s.text is Some(ts) {
        self.extend_text_selection(ts, x, y)
      }
      if s.drag is Some(ds) {
        ds.mods = mods
        ds.move_to(x, y)
      }
      self.end_pointer(Up) |> ignore
      guard s.click.is_present() && !(s.drag is Some({ claimed: true, .. })) else {
        return
      }
      let hit = self.hit_accepted(x, y, true)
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
/// click, in the tree its client held for any AX request (rule G2). A row reads it to act on the
/// record the user saw, wherever that record is now. `None` outside such an activation, for keyboard input (which acts
/// on the current cursor) and for nodes without `bind_record_key`.
pub fn SceneDriver::input_record(self : SceneDriver) -> UInt64? {
  self.input_record
}

///|
/// What is shown at a window point, followed by its ancestors, closest first: for a drag, its
/// event's `window_x` and `window_y`.
pub fn SceneDriver::drop_path(
  self : SceneDriver,
  window_x : Float,
  window_y : Float,
) -> Array[@engine.StableId] {
  let top = self.hit_accepted(window_x, window_y, false)
  let path = []
  if top.is_present() && self.layer_ok(top) {
    self.scene.ax_live_is_hidden(top, p => {
      path.push(engine_unpack(p))
      false
    })
    |> ignore
  }
  path
}
