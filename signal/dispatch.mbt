///|
/// Discrete input on the `SceneDriver`: pointer, wheel, keys, IME and AX.
///
/// Two rules shape every entry point here.
///
/// 1. *Nothing reaches application code on the hot path.* A wheel event
///    scrolls the scene and pulls every tracked `VirtualList` window along in
///    place; typing and composing edit a managed `TextBuffer`. Neither produces
///    a `HostAction`.
/// 2. *A discrete action is resolved against what the user saw.* Clicks, Space,
///    AX presses and keymap commands are looked up in the action table that was
///    promoted with the last `Accepted` frame, never in the live tree. The
///    result is queued as a `HostAction` for the outer host to take.
///
/// Input that arrives while a frame is in flight is queued whole and replayed,
/// in order, the moment the write gate reopens: scrolling or editing a
/// submitted tree would change what a `Retry` resends.

///|
/// The action scope every driver-registered action is written with, so the
/// hit table and keymap publication see a well-formed `(scope, slot)` pair.
let driver_action_scope : Int32 = 0

///|
/// One row of the action table.
priv struct ActionEntry {
  action_id : Int32
  payload : String
  node_key : UInt64
}

///|
/// A discrete result for the outer host. Hot-path input never produces one.
#derive(Eq, Debug)
pub(all) enum HostAction {
  /// `(action_id, payload, node_key)`: a registered action fired on a node of
  /// the last accepted frame. `payload` is whatever the registration bound,
  /// e.g. a list row's stable key.
  Invoke(Int32, String, UInt64)
  /// `(command, action_scope, action_slot)` from the accepted keymap.
  Command(UInt32, Int32, Int32)
  /// Text the host should place on the system clipboard.
  ClipboardWrite(String)
  /// The committed text of the field with this node key changed.
  TextEdited(UInt64)
  /// The host must discard the composition of this IME session.
  DiscardIme(UInt32)
}

///|
/// A registered editable field.
priv enum FieldRef {
  Plain(TextBuffer, UInt64)
  Secret(SecretBuffer, UInt64)
}

///|
priv enum PendingInput {
  Pointer(Float, Float, @engine.PointerPhase, @engine.PointerButton)
  Scroll(
    UInt64,
    @engine.ScrollPhase,
    @engine.MomentumPhase,
    Bool,
    Float,
    Float,
    Float,
    Float,
  )
  Key(KeyInput)
  ImeMarked(String, Int32, Int32, Array[@engine.MarkedClause])
  ImeCommit(String)
  ImeUnmark
  Paste(String)
  Ax(Int32, UInt64, String)
}

///|
/// What the host's IME model channel needs for the focused field.
#derive(Eq, Debug)
pub(all) struct ImeModel {
  /// `false` for a secret field: composition is refused there.
  active : Bool
  session : UInt32
  /// The displayed text. A secret field reports only its mask.
  text : String
  sel_start : Int32
  sel_len : Int32
  marked_start : Int32
  marked_len : Int32
}

///|
fn pack_id(id : @engine.StableId) -> UInt64 {
  (id.idx.reinterpret_as_uint().to_uint64() << 32) | id.gen.to_uint64()
}

///|
fn copy_actions(src : Map[UInt64, ActionEntry]) -> Map[UInt64, ActionEntry] {
  let out : Map[UInt64, ActionEntry] = Map([])
  for k, v in src {
    out[k] = v
  }
  out
}

///|
/// Freezes the live action table into the packet being staged. Called from
/// `begin_frame` right before the frame goes into flight.
fn SceneDriver::stage_actions(self : SceneDriver) -> Unit {
  if self.staged_actions_rev != self.live_actions_rev {
    self.staged_actions = copy_actions(self.live_actions)
    self.staged_actions_rev = self.live_actions_rev
  }
}

///|
/// The modifier that means "command" for clipboard chords: `mod_meta` on
/// Apple platforms (the default), `mod_ctrl` elsewhere.
pub fn SceneDriver::set_primary_mod(self : SceneDriver, mods : UInt32) -> Unit {
  self.primary_mod = mods
}

///|
pub fn SceneDriver::dispatch_log(self : SceneDriver) -> DispatchLog {
  self.log
}

///|
/// Input events waiting for the write gate to reopen.
pub fn SceneDriver::pending_input(self : SceneDriver) -> Int32 {
  self.pending_input.length()
}

///|
/// Window commits the wheel path performed, summed over every tracked list.
pub fn SceneDriver::scroll_converges(self : SceneDriver) -> Int32 {
  self.scroll_converges
}

///|
/// Actions registered in the live tree.
pub fn SceneDriver::live_action_count(self : SceneDriver) -> Int32 {
  self.live_actions.length()
}

///|
/// Actions in the last accepted snapshot.
pub fn SceneDriver::accepted_action_count(self : SceneDriver) -> Int32 {
  self.accepted_actions.length()
}

///|
/// Takes every `HostAction` produced since the last call, in order.
pub fn SceneDriver::take_actions(self : SceneDriver) -> Array[HostAction] {
  let out = self.outbox
  self.outbox = []
  out
}

///|
/// Registers `action_id` on `node`. `payload` is read inside an effect owned by
/// the node's scope, so a payload derived from reactive data follows it, and
/// the entry leaves the table when the scope is disposed.
///
/// Refuses while a frame is in flight, for a dead node, a node of another
/// scene, or a negative id.
pub fn SceneDriver::register_action(
  self : SceneDriver,
  node : NodeHandle,
  action_id : Int32,
  payload~ : () -> String = () => "",
) -> Bool {
  guard !self.graph.is_write_gate_closed() else { return false }
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  guard action_id >= 0 else { return false }
  let id = node.id()
  let k = pack_id(id)
  let node_key = node.key()
  self.scene.set_action(id, driver_action_scope, action_id) |> ignore
  let scope = node.scope()
  scope.effect(() => {
    let p = payload()
    self.live_actions[k] = { action_id, payload: p, node_key, }
    self.live_actions_rev = self.live_actions_rev + 1
  })
  scope.on_cleanup(() => {
    if self.live_actions.contains(k) {
      self.live_actions.remove(k)
      self.live_actions_rev = self.live_actions_rev + 1
    }
  })
  true
}

///|
fn SceneDriver::field_flags() -> UInt32 {
  @engine.ctrl_focusable | @engine.ctrl_text_input | @engine.ctrl_editable_text
}

///|
fn SceneDriver::adopt_field(
  self : SceneDriver,
  parent : NodeHandle,
  node : NodeHandle,
  field : FieldRef,
) -> NodeHandle? {
  self.scene.set_control_flags(node.id(), SceneDriver::field_flags()) |> ignore
  if !parent.append(node) {
    node.scope().dispose()
    return None
  }
  let k = pack_id(node.id())
  self.fields[k] = field
  // Only the focused field can compose, so disposing a composing field is
  // focus leaving it: the platform must drop the session's marked text.
  node
  .scope()
  .on_cleanup(() => {
    if self.fields.get(k) is Some(f) {
      self.release_composition(Some(f))
      self.fields.remove(k)
    }
  })
  Some(node)
}

///|
/// Mounts a managed text field under `parent`. The node shows the buffer's
/// display text through one binding; edits never leave MoonBit. The field
/// gets its own child scope of `scope`, so disposing it releases the node,
/// the binding and the registration together.
pub fn SceneDriver::mount_text_field(
  self : SceneDriver,
  scope : Scope,
  parent : NodeHandle,
  key : UInt64,
  buffer : TextBuffer,
  style~ : @engine.TextStyle = @engine.TextStyle::default(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : @engine.PaintStyle,
) -> NodeHandle? {
  guard !self.graph.is_write_gate_closed() else { return None }
  guard physical_equal(parent.scene(), self.scene) && parent.is_alive() else {
    return None
  }
  let sc = scope.child()
  let node = NodeHandle::text(
    sc,
    self.scene,
    key,
    self.graph.untrack(() => buffer.display()),
    style~,
    layout~,
    paint?,
  )
  node.bind_text(() => buffer.display())
  self.adopt_field(parent, node, Plain(buffer, key))
}

///|
/// Mounts a secret field. The scene, the AX tree and the IME model only ever
/// see its mask.
pub fn SceneDriver::mount_secret_field(
  self : SceneDriver,
  scope : Scope,
  parent : NodeHandle,
  key : UInt64,
  buffer : SecretBuffer,
  style~ : @engine.TextStyle = @engine.TextStyle::default(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : @engine.PaintStyle,
) -> NodeHandle? {
  guard !self.graph.is_write_gate_closed() else { return None }
  guard physical_equal(parent.scene(), self.scene) && parent.is_alive() else {
    return None
  }
  let sc = scope.child()
  let node = NodeHandle::text(
    sc,
    self.scene,
    key,
    self.graph.untrack(() => buffer.masked_display()),
    style~,
    layout~,
    paint?,
  )
  node.bind_text(() => buffer.masked_display())
  self.adopt_field(parent, node, Secret(buffer, key))
}

///|
fn SceneDriver::focused_field(self : SceneDriver) -> FieldRef? {
  let f = self.scene.focused_id()
  if !f.is_present() {
    return None
  }
  self.fields.get(pack_id(f))
}

///|
fn SceneDriver::focused_list(self : SceneDriver) -> VirtualListHandle? {
  let f = self.scene.focused_id()
  if !f.is_present() {
    return None
  }
  for l in self.lists {
    if l.id() == f {
      return Some(l)
    }
  }
  None
}

///|
/// Ends a live composition in the focused field because focus is about to
/// leave it. This is the one place `DiscardIme` comes from.
fn SceneDriver::release_composition(
  self : SceneDriver,
  field : FieldRef?,
) -> Unit {
  if field is Some(Plain(buf, _)) && buf.cancel_composition() is Some(session) {
    self.outbox.push(DiscardIme(session))
  }
}

///|
/// Moves focus to `id` when it is focusable. A composition in the field that
/// loses focus is discarded only once focus has actually moved.
fn SceneDriver::focus_node(self : SceneDriver, id : @engine.StableId) -> Bool {
  guard id.is_present() && self.scene.is_valid(id) else { return false }
  if self.scene.focused_id() == id {
    return true
  }
  guard (self.scene.control_flags_of(id) & @engine.ctrl_focusable) != 0U else {
    return false
  }
  let previous = self.focused_field()
  guard self.scene.try_restore_focus(id, self.vw, self.vh) else { return false }
  self.release_composition(previous)
  true
}

///|
fn SceneDriver::accepted_entry(
  self : SceneDriver,
  id : @engine.StableId,
) -> ActionEntry? {
  if !id.is_present() {
    return None
  }
  self.accepted_actions.get(pack_id(id))
}

///|
fn SceneDriver::invoke(self : SceneDriver, e : ActionEntry) -> Unit {
  self.outbox.push(Invoke(e.action_id, e.payload, e.node_key))
}

///|
fn SceneDriver::replay_pending_input(self : SceneDriver) -> Unit {
  if self.pending_input.is_empty() {
    return
  }
  let queue = self.pending_input
  self.pending_input = []
  for input in queue {
    if self.graph.is_write_gate_closed() {
      self.pending_input.push(input)
      continue
    }
    match input {
      Pointer(x, y, phase, button) => self.apply_pointer(x, y, phase, button)
      Scroll(now, phase, momentum, precise, x, y, dx, dy) =>
        self.apply_scroll(now, phase, momentum, precise, x, y, dx, dy) |> ignore
      Key(ev) => self.apply_key(ev) |> ignore
      ImeMarked(text, s, l, clauses) =>
        self.apply_ime_marked(text, s, l, clauses) |> ignore
      ImeCommit(text) => self.apply_ime_commit(text) |> ignore
      ImeUnmark => self.apply_ime_unmark() |> ignore
      Paste(text) => self.apply_paste(text) |> ignore
      Ax(kind, key, value) => self.apply_ax(kind, key, value) |> ignore
    }
  }
}

///|
fn SceneDriver::defer_input(self : SceneDriver, input : PendingInput) -> Bool {
  if self.graph.is_write_gate_closed() {
    self.pending_input.push(input)
    true
  } else {
    false
  }
}

///|
/// A pointer event. `Down` focuses a focusable target and arms the press;
/// `Up` on the same accepted action node fires it once.
pub fn SceneDriver::push_pointer(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button~ : @engine.PointerButton = Primary,
) -> Unit {
  if self.defer_input(Pointer(x, y, phase, button)) {
    return
  }
  self.apply_pointer(x, y, phase, button)
}

///|
fn SceneDriver::apply_pointer(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button : @engine.PointerButton,
) -> Unit {
  guard button is Primary else { return }
  match phase {
    Down => {
      let top = self.scene.hit_test_accepted(x, y, require_action=false)
      // A press on something that cannot take focus leaves the composition
      // alone (P2.7: the IME is discarded only when focus leaves the field).
      if top.is_present() {
        self.focus_node(top) |> ignore
      }
      let hit = self.scene.hit_test_accepted(x, y, require_action=true)
      self.pressed = if self.accepted_entry(hit) is Some(_) {
        pack_id(hit)
      } else {
        0UL
      }
    }
    Up => {
      let armed = self.pressed
      self.pressed = 0UL
      if armed == 0UL {
        return
      }
      let hit = self.scene.hit_test_accepted(x, y, require_action=true)
      if hit.is_present() && pack_id(hit) == armed {
        if self.accepted_entry(hit) is Some(e) {
          self.invoke(e)
        }
      }
    }
    Cancel => self.pressed = 0UL
    Move => ()
  }
}

///|
/// A wheel or trackpad event. Scrolls the scene and converges every tracked
/// `VirtualList` in place: rows are reused or built in MoonBit and no
/// `HostAction` is produced. Returns whether a scroll offset moved; `false`
/// also when the event was queued behind a frame in flight.
pub fn SceneDriver::push_scroll(
  self : SceneDriver,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  now_ns~ : UInt64 = 0UL,
  phase~ : @engine.ScrollPhase = None,
  momentum~ : @engine.MomentumPhase = None,
  precise~ : Bool = true,
) -> Bool {
  if self.defer_input(Scroll(now_ns, phase, momentum, precise, x, y, dx, dy)) {
    return false
  }
  self.apply_scroll(now_ns, phase, momentum, precise, x, y, dx, dy)
}

///|
fn SceneDriver::apply_scroll(
  self : SceneDriver,
  now_ns : UInt64,
  phase : @engine.ScrollPhase,
  momentum : @engine.MomentumPhase,
  precise : Bool,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Bool {
  let moved = self.scene.apply_scroll(
    now_ns, phase, momentum, precise, x, y, dx, dy,
  )
  for list in self.lists {
    self.scroll_converges = self.scroll_converges + list.converge()
  }
  moved
}

///|
/// Arbitrates one key-down through `L0 → L1 → L1a → L1 → L2 → L2.5 → L3 → L4`.
///
/// While the focused field composes, or the host marked the event IME-only,
/// `L1` consumes it outright: no command tier runs and nothing asks the host
/// to discard the composition.
pub fn SceneDriver::push_key(self : SceneDriver, ev : KeyInput) -> KeyTier {
  if self.defer_input(Key(ev)) {
    return Queued
  }
  self.apply_key(ev)
}

///|
fn SceneDriver::edit_field(
  self : SceneDriver,
  field : FieldRef,
  f : (FieldRef) -> Bool,
) -> Bool {
  let before = field_value_rev(field)
  let handled = f(field)
  let key = match field {
    Plain(_, k) | Secret(_, k) => k
  }
  if handled && field_value_rev(field) != before {
    self.outbox.push(TextEdited(key))
  }
  handled
}

///|
/// Identifies the committed value: the text of a plain field, the edit
/// revision of a secret one (its text is not for comparing here).
fn field_value_rev(field : FieldRef) -> String {
  match field {
    Plain(b, _) => b.text()
    Secret(s, _) => s.version.peek().to_string()
  }
}

///|
fn SceneDriver::apply_key(self : SceneDriver, ev : KeyInput) -> KeyTier {
  let scene = self.scene
  // L0: there must be an accepted frame to arbitrate against.
  if scene.accepted_frame_id() == 0U {
    return L0
  }
  let field = self.focused_field()
  // L1, composing: consume unconditionally.
  let composing = match field {
    Some(Plain(b, _)) => b.is_composing()
    _ => false
  }
  if composing || ev.synthetic_ime {
    self.log.record(L1)
    return L1
  }
  // L1a: active-descendant pre-scan on a focused list.
  let up = ev.selector == @engine.sel_move_up ||
    (ev.selector == 0U && ev.key_code == @engine.vk_up)
  let down = ev.selector == @engine.sel_move_down ||
    (ev.selector == 0U && ev.key_code == @engine.vk_down)
  if (up || down) && self.focused_list() is Some(list) {
    self.log.record(L1a)
    let total = list.total_rows()
    if total > 0 {
      let k = pack_id(list.id())
      let cur = self.list_cursor.get(k).unwrap_or(-1)
      let next = (cur + (if down { 1 } else { -1 })).clamp(min=0, max=total - 1)
      self.list_cursor[k] = next
      list.reveal_row(next) |> ignore
    }
    return L1a
  }
  // L1, not composing: text and editing selectors belong to the field.
  if field is Some(f) {
    // Shift and Option both produce real text on macOS; only a command or
    // control chord is not typing.
    let plain_mods = (ev.mods & (@engine.mod_meta | @engine.mod_ctrl)) == 0U
    if ev.selector == 0U && !ev.chars.is_empty() && plain_mods {
      self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => b.insert_text(ev.chars)
          Secret(s, _) => s.insert_text(ev.chars)
        }
      })
      |> ignore
      self.log.edits = self.log.edits + 1
      self.log.record(L1)
      return L1
    }
    if ev.selector != 0U {
      let owned = self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => b.apply_selector(ev.selector)
          Secret(s, _) => s.apply_selector(ev.selector)
        }
      })
      if owned {
        self.log.edits = self.log.edits + 1
        self.log.record(L1)
        return L1
      }
    }
  }
  // L2: clipboard. A secret field never yields its value.
  if (ev.mods & self.primary_mod) != 0U &&
    (ev.chars == "c" || ev.chars == "x" || ev.chars == "v") {
    if field is Some(Plain(b, k)) && ev.chars != "v" {
      let sel = b.selected_text()
      if !sel.is_empty() {
        self.outbox.push(ClipboardWrite(sel))
        if ev.chars == "x" && b.delete_selection() {
          self.outbox.push(TextEdited(k))
        }
      }
    }
    self.log.record(L2)
    return L2
  }
  // L2.5: Space activates the focused control; on a focused list, Space or
  // Return activates the cursor row.
  let space = ev.key_code == @engine.vk_space && ev.mods == 0U
  let enter = (
      ev.key_code == @engine.vk_return ||
      ev.selector == @engine.sel_insert_newline
    ) &&
    ev.mods == 0U
  if space || enter {
    match self.focused_list() {
      Some(list) => {
        let cur = self.list_cursor.get(pack_id(list.id())).unwrap_or(-1)
        if cur >= 0 &&
          list.row_id(cur) is Some(rid) &&
          self.accepted_entry(rid) is Some(e) {
          self.invoke(e)
        }
        self.log.record(L2_5)
        return L2_5
      }
      None =>
        if space {
          if self.accepted_entry(scene.focused_id()) is Some(e) {
            self.invoke(e)
          }
          self.log.record(L2_5)
          return L2_5
        }
    }
  }
  // L3: keymap bubbling against the accepted keymap.
  let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
  match scene.resolve_keymap_dispatch(chord) {
    Command(_, scope, slot, cmd) => {
      self.outbox.push(Command(cmd, scope, slot))
      self.log.record(L3)
      return L3
    }
    Dismiss(_, _, _) => {
      self.log.record(L3)
      return L3
    }
    NoMatch => ()
  }
  // L4: Tab traversal inside the active focus scope.
  if ev.key_code == @engine.vk_tab ||
    ev.selector == @engine.sel_insert_tab ||
    ev.selector == @engine.sel_insert_backtab {
    let backwards = (ev.mods & @engine.mod_shift) != 0U ||
      ev.selector == @engine.sel_insert_backtab
    scene.apply_tab_in_scope(backwards, self.vw, self.vh) |> ignore
    self.log.record(L4)
    return L4
  }
  Unhandled
}

///|
/// The host started or changed a composition in the focused field. Returns
/// `false` when no plain field is focused (a secret field refuses IME).
pub fn SceneDriver::push_ime_marked(
  self : SceneDriver,
  text : String,
  sel_start~ : Int32 = -1,
  sel_len~ : Int32 = 0,
  clauses~ : Array[@engine.MarkedClause] = [],
) -> Bool {
  if self.defer_input(ImeMarked(text, sel_start, sel_len, clauses)) {
    return true
  }
  self.apply_ime_marked(text, sel_start, sel_len, clauses)
}

///|
fn SceneDriver::apply_ime_marked(
  self : SceneDriver,
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clauses : Array[@engine.MarkedClause],
) -> Bool {
  match self.focused_field() {
    Some(Plain(b, _)) => {
      b.set_marked(text, sel_start~, sel_len~, clauses~) |> ignore
      true
    }
    _ => false
  }
}

///|
/// The host committed text: a finished composition, or a character the IME
/// inserted directly.
pub fn SceneDriver::push_ime_commit(self : SceneDriver, text : String) -> Bool {
  if self.defer_input(ImeCommit(text)) {
    return true
  }
  self.apply_ime_commit(text)
}

///|
fn SceneDriver::apply_ime_commit(self : SceneDriver, text : String) -> Bool {
  match self.focused_field() {
    Some(f) =>
      self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => {
            b.commit(text) |> ignore
            true
          }
          Secret(s, _) => {
            s.insert_text(text) |> ignore
            true
          }
        }
      })
    None => false
  }
}

///|
/// The host ended the composition in place.
pub fn SceneDriver::push_ime_unmark(self : SceneDriver) -> Bool {
  if self.defer_input(ImeUnmark) {
    return true
  }
  self.apply_ime_unmark()
}

///|
fn SceneDriver::apply_ime_unmark(self : SceneDriver) -> Bool {
  match self.focused_field() {
    Some(Plain(_, _) as f) =>
      self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => {
            b.unmark() |> ignore
            true
          }
          Secret(_, _) => false
        }
      })
    _ => false
  }
}

///|
/// Clipboard text the host read for a paste.
pub fn SceneDriver::push_paste(self : SceneDriver, text : String) -> Bool {
  if self.defer_input(Paste(text)) {
    return true
  }
  self.apply_paste(text)
}

///|
fn SceneDriver::apply_paste(self : SceneDriver, text : String) -> Bool {
  match self.focused_field() {
    Some(f) =>
      self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => b.insert_text(text)
          Secret(s, _) => s.insert_text(text)
        }
      })
    None => false
  }
}

///|
/// An assistive-technology request on the node with scene key `node_key`:
/// `1` press, `2` focus, `3` set value. A press resolves against the accepted
/// action table, like a click.
pub fn SceneDriver::push_ax_action(
  self : SceneDriver,
  kind : Int32,
  node_key : UInt64,
  value~ : String = "",
) -> Bool {
  if self.defer_input(Ax(kind, node_key, value)) {
    return true
  }
  self.apply_ax(kind, node_key, value)
}

///|
fn SceneDriver::apply_ax(
  self : SceneDriver,
  kind : Int32,
  node_key : UInt64,
  value : String,
) -> Bool {
  let id = self.scene.find_by_key(node_key)
  guard id.is_present() && self.scene.is_valid(id) else { return false }
  match kind {
    1 =>
      match self.accepted_entry(id) {
        Some(e) => {
          self.invoke(e)
          true
        }
        None => false
      }
    2 => self.focus_node(id)
    3 =>
      match self.fields.get(pack_id(id)) {
        Some(f) =>
          self.edit_field(f, fr => {
            match fr {
              Plain(b, _) => {
                b.set_text(value, dirty=true) |> ignore
                true
              }
              Secret(s, _) => {
                s.clear()
                s.insert_text(value) |> ignore
                true
              }
            }
          })
        None => false
      }
    _ => false
  }
}

///|
/// The IME model of the focused field, for the host's model channel; `None`
/// when no field is focused.
pub fn SceneDriver::ime_model(self : SceneDriver) -> ImeModel? {
  match self.focused_field() {
    Some(Plain(b, _)) => {
      let st = b.state()
      let (s, e) = st.selection_range()
      Some({
        active: true,
        session: b.session(),
        text: st.text,
        sel_start: s,
        sel_len: e - s,
        marked_start: if st.has_marked() {
          st.marked_start
        } else {
          -1
        },
        marked_len: if st.has_marked() {
          st.marked_len
        } else {
          0
        },
      })
    }
    Some(Secret(s, _)) =>
      Some({
        active: false,
        session: 0U,
        text: self.graph.untrack(() => s.masked_display()),
        sel_start: s.caret(),
        sel_len: 0,
        marked_start: -1,
        marked_len: 0,
      })
    None => None
  }
}

///|
/// Where the host should anchor the candidate window: the caret's UTF-16
/// offset and the focused field's rect in the last laid-out tree.
pub fn SceneDriver::ime_caret_rect(self : SceneDriver) -> (Int32, @nb.Rect)? {
  let f = self.scene.focused_id()
  guard f.is_present() && self.fields.get(pack_id(f)) is Some(field) else {
    return None
  }
  let caret = match field {
    Plain(b, _) => b.selection().1
    Secret(s, _) => s.caret()
  }
  match self.scene.abs_rect(f) {
    Some(r) => Some((caret, r))
    None => None
  }
}
