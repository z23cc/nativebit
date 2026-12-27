///|
/// Discrete input on the `SceneDriver`: pointer, wheel, keys, IME and AX.
///
/// Three rules shape every entry point here.
///
/// 1. *Nothing reaches application code on the hot path.* A wheel event
///    scrolls the scene and pulls every tracked `VirtualList` window along in
///    place; typing and composing edit a managed `TextBuffer`. Neither produces
///    a `HostAction`.
/// 2. *A discrete action is resolved against what the user saw.* Clicks, Space,
///    AX presses and keymap commands are looked up in the action table that was
///    promoted with the last `Accepted` frame, never in the live tree. The
///    result is queued as a `HostAction` for the outer host to take.
/// 3. *One IME owner, one session.* The field with input focus owns the IME,
///    and the driver keeps a single session number for it. The number moves
///    whenever the owner changes — by click, Tab, AX, a focus scope, hiding or
///    disposal — and whenever the owner's text is replaced under a live
///    composition. Every IME event quotes the session it was composed in, so
///    one that arrives late for an earlier owner is dropped instead of landing
///    in whichever field holds focus now. `sync_ime_owner` is the only place
///    the owner changes.
///
/// Input that arrives inside a frame is queued whole and lands, in order, the
/// moment the window has answered: scrolling or editing a tree that is being
/// laid out or handed over would show half of it.

///|
/// The action scope every driver-registered action is written with, so the
/// hit table and keymap publication see a well-formed `(scope, slot)` pair.
let driver_action_scope : Int32 = 0

///|
/// Who answers an action: the script host, which gets a `HostAction`, or a closure of the
/// application (`native_actions.mbt`), which runs in the process.
#derive(Eq)
priv enum Source {
  Host
  Native
}

///|
/// One row of the action table.
#derive(Eq)
priv struct ActionEntry {
  action_id : Int32
  payload : String
  node_key : UInt64
  source : Source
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
  /// Text and its HTML, which the host places there as one.
  ClipboardWriteRich(Clip)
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
  Doc(TextTarget, UInt64)
}

///|
priv enum PendingInput {
  Pointer(
    Float,
    Float,
    @engine.PointerPhase,
    @engine.PointerButton,
    UInt64,
    UInt32,
    UInt32,
  )
  Scroll(
    UInt64,
    @engine.ScrollPhase,
    @engine.MomentumPhase,
    Bool,
    Float,
    Float,
    Float,
    Float,
    UInt32,
  )
  Key(KeyInput, @engine.StableId?)
  ImeMarked(
    String,
    Int32,
    Int32,
    Array[@engine.MarkedClause],
    UInt32,
    Int32,
    Int32,
  )
  ImeCommit(String, UInt32, Int32, Int32)
  ImeUnmark(UInt32)
  Paste(Clip, Bool, UInt32)
  Ax(AxRequest)
  /// A driver-delivered completion (a file dialog result), queued like any input.
  Deliver(() -> Unit)
}

///|
/// What the host's IME model channel needs for the focused field.
#derive(Eq, Debug)
pub(all) struct ImeModel {
  /// `false` for a secret field: composition is refused there.
  active : Bool
  /// The session every IME event for this field must quote.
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
/// The engine's own packing, `(gen << 32) | idx`, which its ancestor walk
/// hands to a predicate.
fn engine_pack(id : @engine.StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
}

///|
fn engine_unpack(packed : UInt64) -> @engine.StableId {
  {
    idx: (packed & 0xFFFFFFFFUL).to_uint().reinterpret_as_int(),
    gen: (packed >> 32).to_uint(),
  }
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
/// Freezes the live action table and the native keys into the packet being
/// staged, right before the window gets it.
fn SceneDriver::stage_actions(self : SceneDriver) -> Unit {
  if self.staged_actions_rev != self.live_actions_rev {
    self.staged_actions = copy_actions(self.live_actions)
    if self.native is Some(h) {
      (h.stage)()
    }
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
/// The modifier `set_primary_mod` installed, `mod_meta` until it is called.
pub fn SceneDriver::primary_mod(self : SceneDriver) -> UInt32 {
  self.primary_mod
}

///|
/// Installs the synchronous clipboard read primary-mod `V` pastes from. A host
/// without one (the Web) leaves it unset and delivers pastes through
/// `push_paste`. `rich` reads the text and its HTML in one call, for a field that takes both.
/// `data` is queried first when the field registered for attachments.
pub fn SceneDriver::set_clipboard_reader(
  self : SceneDriver,
  reader : (() -> String)?,
  rich? : () -> Clip,
  data? : () -> ClipData?,
) -> Unit {
  self.clipboard_reader = reader
  self.clipboard_rich = rich
  self.clipboard_data = data
}

///|
pub fn SceneDriver::dispatch_log(self : SceneDriver) -> DispatchLog {
  self.log
}

///|
/// Input events waiting for what is in progress to end (`begin_consume`).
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
/// The current IME session. The host learns it from `ime_model` and quotes it
/// back on every IME event.
pub fn SceneDriver::ime_session(self : SceneDriver) -> UInt32 {
  self.ime_session
}

///|
/// The field that owns the IME session, `None` when no field does.
pub fn SceneDriver::ime_owner_id(self : SceneDriver) -> @engine.StableId? {
  if self.ime_owner == 0UL {
    None
  } else {
    Some(unpack_id(self.ime_owner))
  }
}

///|
/// Checks queued actions without consuming them or changing their order.
pub fn SceneDriver::has_pending_action(
  self : SceneDriver,
  matches : (HostAction) -> Bool,
) -> Bool {
  self.outbox.iter().any(matches)
}

///|
/// Takes every `HostAction` produced since the last call, in order.
pub fn SceneDriver::take_actions(self : SceneDriver) -> Array[HostAction] {
  let out = self.outbox
  self.outbox = []
  out
}

///|
/// Whether the host owes this driver a step: input or actions waiting, effects
/// queued, an action table newer than the one staged, or a scene with work
/// left, which a packet the window did not take leaves behind.
pub fn SceneDriver::needs_frame(self : SceneDriver) -> Bool {
  // A hidden window is sent nothing, so only work that runs without a packet is
  // owed (rule I).
  if self.occluded {
    return !self.pending_input.is_empty() ||
      !self.outbox.is_empty() ||
      (
        self.has_live_root() &&
        (self.frame_work_ready() || self.graph.pending_effects() > 0)
      )
  }
  (self.layer_ctl is Some(l) && l.pending()) ||
  !self.pending_input.is_empty() ||
  !self.outbox.is_empty() ||
  (
    self.has_live_root() &&
    (
      self.frame_work_ready() ||
      (self.watch is Some(w) && !self.halted && w.timers_ready()) ||
      self.reveal_due() ||
      self.graph.pending_effects() > 0 ||
      self.staged_actions_rev != self.live_actions_rev ||
      self.scene.needs_layout() ||
      (self.scene.dirty_flags() & self.restage_mask()) != 0U ||
      self.inertia_live()
    )
  )
}

///|
/// Registers `action_id` on `node`. `payload` is read inside an effect owned by
/// the node's scope, so a payload derived from reactive data follows it, and
/// the entry leaves the table when the scope is disposed.
///
/// Refuses a dead node, a node of another scene, and a negative id.
pub fn SceneDriver::register_action(
  self : SceneDriver,
  node : NodeHandle,
  action_id : Int32,
  payload~ : () -> String = () => "",
) -> Bool {
  guard self.owns_node(node) else { return false }
  guard action_id >= 0 else { return false }
  // The host holds the node before any slot or effect is written.
  guard self.graph.claim_node(
    self.scene,
    node.scope(),
    pack_id(node.id()),
    false,
  ) else {
    return false
  }
  let node_key = node.key()
  self.scene.set_action(node.id(), driver_action_scope, action_id) |> ignore
  self.watch_action(node, () => {
    action_id,
    payload: payload(),
    node_key,
    source: Host,
  })
  true
}

///|
/// Keeps the live action row of `node` equal to `entry()`, read in an effect of the node's scope,
/// and drops the row with the scope.
fn SceneDriver::watch_action(
  self : SceneDriver,
  node : NodeHandle,
  entry : () -> ActionEntry,
) -> Unit {
  let k = pack_id(node.id())
  let scope = node.scope()
  scope.effect(() => {
    let e = entry()
    if self.live_actions.get(k) != Some(e) {
      self.live_actions[k] = e
      self.live_actions_rev = self.live_actions_rev + 1
    }
  })
  scope.on_cleanup(() => {
    if self.live_actions.contains(k) {
      self.live_actions.remove(k)
      self.live_actions_rev = self.live_actions_rev + 1
    }
  })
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
  node.lock_clip()
  if !parent.append(node) {
    node.scope().dispose()
    return None
  }
  self.register_field(node, field)
  Some(node)
}

///|
fn SceneDriver::register_field(
  self : SceneDriver,
  node : NodeHandle,
  field : FieldRef,
) -> Unit {
  let k = pack_id(node.id())
  self.fields[k] = field
  let plain = field is Plain(_, _)
  if plain {
    self.text_fields += 1
    // Pointer positioning reads only the accepted frame's geometry (rule
    // L3), so a plain field's text is published like a drag rect.
    self.publish_hook().publish_text(node)
  }
  node
  .scope()
  .on_cleanup(() => {
    if self.fields.contains(k) {
      // Disposing the owner is focus leaving it: the platform drops the
      // session's marked text, and no event of that session may land again.
      if k == self.ime_owner {
        self.release_owner()
      }
      self.fields.remove(k)
      if self.field_styles is Some(styles) {
        styles.remove(k)
      }
      if plain {
        self.text_fields -= 1
        if self.text_fields == 0 {
          self.input_shaper = None
        }
      }
    }
  })
}

///|
pub fn SceneDriver::style_field(
  self : SceneDriver,
  field : NodeHandle,
  style : @engine.TextOverlayStyle,
) -> Unit {
  if self.owns_node(field) {
    let key = pack_id(field.id())
    guard self.fields.contains(key) else { return }
    match self.field_styles {
      Some(styles) => styles[key] = style
      None => self.field_styles = Some(Map([(key, style)]))
    }
    self.scene.mark_dirty(@engine.dirty_paint)
  }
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
  guard self.owns_node(parent) else { return None }
  let sc = scope.child()
  let node = NodeHandle::text(
    sc,
    self.scene,
    key,
    self.graph.untrack(() => buffer.display()),
    style~,
    layout={ ..layout, overflow: Clip, },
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
  guard self.owns_node(parent) else { return None }
  let sc = scope.child()
  let node = NodeHandle::text(
    sc,
    self.scene,
    key,
    self.graph.untrack(() => buffer.masked_display()),
    style~,
    layout={ ..layout, overflow: Clip, },
    paint?,
  )
  node.bind_text(() => buffer.masked_display())
  self.adopt_field(parent, node, Secret(buffer, key))
}

///|
/// Hides or shows the subtree under `node` for input: nothing in a hidden
/// subtree takes focus, keys, IME, clipboard or AX writes, and a field in it
/// that owned the IME stops owning it at once. Painting is the caller's
/// business.
pub fn SceneDriver::set_hidden(
  self : SceneDriver,
  node : NodeHandle,
  hidden : Bool,
) -> Bool {
  guard self.owns_node(node) else { return false }
  let k = engine_pack(node.id())
  if !self.hidden.contains(k) {
    node
    .scope()
    .on_cleanup(() => {
      self.hidden.remove(k)
      self.scene.set_focus_hidden(node.id(), false)
    })
  }
  self.scene.set_focus_hidden(node.id(), hidden)
  self.hidden[k] = hidden
  self.graph.tell_texts()
  self.sync_ime_owner() |> ignore
  true
}

///|
/// Whether `id` lies in a hidden subtree.
pub fn SceneDriver::is_hidden(
  self : SceneDriver,
  id : @engine.StableId,
) -> Bool {
  if self.hidden.is_empty() {
    return false
  }
  self.scene.ax_live_is_hidden(id, p => self.hidden.get(p) == Some(true))
}

///|
/// The focused node unless it is hidden: the node that owns the IME session.
fn SceneDriver::owner_focus(self : SceneDriver) -> @engine.StableId {
  let f = self.scene.focused_id()
  if !f.is_present() || !self.scene.is_valid(f) || self.is_hidden(f) {
    @engine.StableId::invalid()
  } else {
    f
  }
}

///|
/// Whether the layers let input reach `id` (R3); never while nothing is mounted.
fn SceneDriver::layer_ok(self : SceneDriver, id : @engine.StableId) -> Bool {
  match self.layer_ctl {
    Some(l) => l.eligible(id)
    None => false
  }
}

///|
/// The node input goes to: the focused node, unless it is hidden or its layer may not
/// take input.
fn SceneDriver::input_focus(self : SceneDriver) -> @engine.StableId {
  let f = self.owner_focus()
  if f.is_present() && self.layer_ok(f) {
    f
  } else {
    @engine.StableId::invalid()
  }
}

///|
fn SceneDriver::focused_field(self : SceneDriver) -> FieldRef? {
  let f = self.input_focus()
  if !f.is_present() {
    return None
  }
  self.fields.get(pack_id(f))
}

///|
fn SceneDriver::focused_list(self : SceneDriver) -> VirtualListHandle? {
  let f = self.input_focus()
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
/// Ends the current owner's IME session: a live composition is discarded on
/// the host under the session it was composed in, and the session moves on.
fn SceneDriver::release_owner(self : SceneDriver) -> Unit {
  let cancelled = match self.fields.get(self.ime_owner) {
    Some(Secret(s, _)) => {
      s.selected = false
      false
    }
    Some(Plain(b, _)) if b.cancel_composition() => {
      if self.code is Some(h) {
        (h.cancelled)(b)
      }
      true
    }
    Some(Doc(t, _)) if (t.is_composing)() => {
      (t.finish)(false)
      true
    }
    _ => false
  }
  if cancelled {
    self.outbox.push(DiscardIme(self.ime_session))
  }
  self.ime_owner = 0UL
  self.ime_session = self.ime_session + 1U
}

///|
/// Brings the IME owner in line with input focus. Returns whether it moved.
/// This is the one place a change of owner is recognised, so every path that
/// moves focus — click, Tab, AX, a settling focus scope — resolves the
/// composition it leaves exactly once (rule L1).
///
/// A valid handoff commits the composition: the old field is still mounted,
/// shown and editable, so what was being composed is kept as typed, then
/// the host session ends under its old number and the session moves on,
/// which is also what makes a late host commit for the old owner stale. A
/// field that lost its layer to a modal is such a handoff too, as is window
/// blur (whose caller has already committed, so nothing is composing here).
/// Only a field that is hidden, disabled or not mounted at all keeps the
/// discard: hiding, disabling and disposal are not handoffs, and disposal
/// never gets here — its cleanup released the owner already.
fn SceneDriver::sync_ime_owner(self : SceneDriver) -> Bool {
  let f = self.window_text_focus()
  let next = if f.is_present() && self.fields.contains(pack_id(f)) {
    pack_id(f)
  } else {
    0UL
  }
  if next == self.ime_owner {
    return false
  }
  if self.ime_owner != 0UL {
    let old = unpack_id(self.ime_owner)
    match self.fields.get(self.ime_owner) {
      Some(field) if self.scene.is_valid(old) &&
        !self.is_hidden(old) &&
        (self.scene.control_flags_of(old) & @engine.ctrl_disabled) == 0U &&
        field_composing(field) => {
        self.keep_composition(field)
        self.ime_owner = 0UL
        self.ime_session = self.ime_session + 1U
      }
      _ => self.release_owner()
    }
  } else {
    self.ime_session = self.ime_session + 1U
  }
  self.ime_owner = next
  // Capture the starting caret before the first edit of this session, even
  // if the field was absent from the previous frame.
  if self.fields.get(next) is Some(Plain(buffer, _)) {
    self.overlay_revision = Some(
      Activated(f, buffer.version.peek(), buffer.state.focus),
    )
  }
  // A field has a selection of its own.
  if next != 0UL && self.selecting is Some(h) {
    (h.end)()
  }
  true
}

///|
/// Inside a frame's convergence loop: when focus has left an IME owner that is still
/// mounted but lost its layer to a modal, commit what it was composing (as Elm does) and
/// end the host composition, without moving the owner or the session. The committed text
/// can change what the application declares, so the loop runs again; the owner then moves
/// once, to the settled focus (`sync_ime_owner`), and focus stops in between open no
/// session of their own. Returns whether it committed anything.
fn SceneDriver::commit_lost_composition(self : SceneDriver) -> Bool {
  guard self.layer_ctl is Some(l) && self.ime_owner != 0UL else { return false }
  let f = self.owner_focus()
  guard !f.is_present() || pack_id(f) != self.ime_owner else { return false }
  let old = unpack_id(self.ime_owner)
  match self.fields.get(self.ime_owner) {
    Some(field) if self.scene.is_valid(old) &&
      !l.eligible(old) &&
      field_composing(field) => {
      self.keep_composition(field)
      true
    }
    _ => false
  }
}

///|
/// The owner's composition is about to be overwritten by `buffer`'s new text:
/// discard it on the host and start a new session, so no event composed
/// against the old text can land on the new one.
fn SceneDriver::invalidate_composition(
  self : SceneDriver,
  buffer : TextBuffer,
) -> Unit {
  if self.fields.get(self.ime_owner) is Some(Plain(b, _)) &&
    physical_equal(b, buffer) &&
    b.cancel_composition() {
    self.discard_session()
  }
}

///|
/// Replaces a field's text from its source of truth (a form reload). The
/// draft is left clean, and a composition over the old text is discarded on
/// the host first. Returns whether the text changed.
pub fn SceneDriver::reload_text(
  self : SceneDriver,
  buffer : TextBuffer,
  text : String,
) -> Bool {
  self.invalidate_composition(buffer)
  buffer.set_text(text)
}

///|
/// The focus target of a press on `id`: the nearest focusable ancestor,
/// itself included. A disabled node on the way blocks focus-through, as the
/// engine's own pointer path does.
fn SceneDriver::focus_target(
  self : SceneDriver,
  id : @engine.StableId,
) -> @engine.StableId {
  let found = Ref(@engine.StableId::invalid())
  self.scene.ax_live_is_hidden(id, p => {
    let cand = engine_unpack(p)
    let flags = self.scene.control_flags_of(cand)
    if (flags & @engine.ctrl_disabled) != 0U {
      true
    } else if (flags & @engine.ctrl_focusable) != 0U {
      found.val = cand
      true
    } else if self.drag_hook is Some(h) &&
      h.fields.get(pack_id(cand)) is Some(field) {
      found.val = field
      true
    } else {
      false
    }
  })
  |> ignore
  found.val
}

///|
/// Moves focus to `id` when it is focusable and not hidden, then lets the IME
/// owner follow.
fn SceneDriver::focus_node(
  self : SceneDriver,
  id : @engine.StableId,
  pointer~ : Bool = false,
) -> Bool {
  guard id.is_present() && self.scene.is_valid(id) && !self.is_hidden(id) else {
    return false
  }
  // A press draws no keyboard ring, not on the control that had the focus already either. A field
  // is marked however it got the focus.
  let ringless = pointer && !self.keeps_focus(id)
  if self.scene.focused_id() == id {
    if ringless {
      self.scene.hide_focus_ring()
    }
    self.sync_ime_owner() |> ignore
    return true
  }
  guard (self.scene.control_flags_of(id) & @engine.ctrl_focusable) != 0U else {
    return false
  }
  let ok = if pointer {
    self.scene.try_restore_focus(id, self.vw, self.vh, reveal=false)
  } else {
    self.scene.focus_id(id, self.vw, self.vh)
  }
  guard ok else { return false }
  self.remember_row(pointer~)
  if ringless {
    self.scene.hide_focus_ring()
  }
  self.sync_ime_owner() |> ignore
  if !pointer {
    self.select_on_entry()
  }
  true
}

///|
/// Whether the node is one that types: a text field or a view of the host.
fn SceneDriver::keeps_focus(self : SceneDriver, id : @engine.StableId) -> Bool {
  (
    self.scene.control_flags_of(id) &
    (@engine.ctrl_text_input | @engine.ctrl_host_view)
  ) !=
  0U
}

///|
fn SceneDriver::select_on_entry(self : SceneDriver) -> Unit {
  if self.fields.get(self.ime_owner) is Some(Plain(b, _)) &&
    b.select_on_entry &&
    !b.is_composing() {
    b.select_all() |> ignore
  }
}

///|
fn SceneDriver::accepted_entry(
  self : SceneDriver,
  id : @engine.StableId,
) -> ActionEntry? {
  if !self.scene.is_valid(id) || self.control_disabled(id) {
    return None
  }
  self.accepted_actions.get(pack_id(id))
}

///|
fn SceneDriver::control_disabled(
  self : SceneDriver,
  id : @engine.StableId,
) -> Bool {
  (self.scene.control_flags_of(id) & @engine.ctrl_disabled) != 0U
}

///|
/// Carries out the action `e` of the accepted frame on `id`. A host action is queued as it was
/// published. A native one runs the handler registered now, and is dropped when there is none: the
/// frame saw a binding that has since left, which is no reason to ask the host for something else.
fn SceneDriver::invoke(
  self : SceneDriver,
  e : ActionEntry,
  id : @engine.StableId,
) -> Unit {
  match e.source {
    Host => self.outbox.push(Invoke(e.action_id, e.payload, e.node_key))
    Native =>
      match self.native {
        Some(h) => (h.run_click)(id, None) |> ignore
        None => ()
      }
  }
}

///|
/// A pointer event. `Down` focuses the nearest focusable ancestor of the
/// target and arms the press; `Up` on the same accepted action node fires it
/// once. `now_ns` is the host's event time, `seq_id` the host's number for the
/// press sequence (`0`: unnumbered) and `mods` the modifiers held. A primary
/// `Move`, `Up` or `Cancel` numbered differently from the press that is held
/// is not part of it and is dropped: it neither moves nor ends it.
pub fn SceneDriver::push_pointer(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button~ : @engine.PointerButton = Primary,
  now_ns~ : UInt64 = 0UL,
  seq_id~ : UInt32 = 0U,
  mods~ : UInt32 = 0U,
) -> Unit {
  guard self.begin_consume(Pointer(x, y, phase, button, now_ns, seq_id, mods)) else {
    return
  }
  self.apply_pointer(x, y, phase, button, now_ns, seq_id, mods)
  self.end_consume()
}

///|
fn SceneDriver::apply_pointer(
  self : SceneDriver,
  x : Float,
  y : Float,
  phase : @engine.PointerPhase,
  button : @engine.PointerButton,
  now_ns : UInt64,
  seq_id : UInt32,
  mods : UInt32,
) -> Unit {
  if self.lock is Some(l) && (l.pointer)(x, y, phase, button, seq_id, mods) {
    return
  }
  if (mods & 0x8000U) != 0U {
    return
  }
  if button is Primary &&
    !(phase is Down) &&
    seq_id != 0U &&
    self.press.host != 0U &&
    self.press.host != seq_id {
    return
  }
  if self.trace is Some(t) {
    (t.pointer)(phase, button, x, y)
  }
  self.pointer_at = if phase is Cancel { None } else { Some((x, y)) }
  if self.watch is Some(w) {
    w.pointer()
  }
  if phase is Down {
    self.presses = self.presses + 1U
    self.note_press()
  }
  // Entry order (input-batch-rules §2.1): the layer stack hook, then outside-press handlers, then
  // focus and press. Any new press first ends the session before it, even one that a layer or
  // an outside-press handler then takes (rule F2).
  if button is Primary && phase is Down {
    self.end_pointer(Cancel) |> ignore
  }
  if self.layer_ctl is Some(l) && l.pointer(x, y, phase, button) {
    return
  }
  if button is Secondary && phase is Down {
    if self.context_hook is Some(h) && (h.open)(x, y, seq_id) {
      return
    }
    if self.dictionary_action(x, y) is Some(show) {
      show(true)
      return
    }
    if self.context_hook is Some(_) {
      return
    }
  }
  if self.focus_hook is Some(h) && button is Primary {
    if !(phase is Down && (h.press_outside)(x, y)) {
      self.apply_pointer_inner(x, y, phase, button, now_ns, seq_id, mods)
    }
    h.sync_focus()
  } else {
    self.apply_pointer_inner(x, y, phase, button, now_ns, seq_id, mods)
  }
}

///|
/// A wheel or trackpad event. Scrolls the scene and converges every tracked
/// `VirtualList` in place: rows are reused or built in MoonBit and no
/// `HostAction` is produced. Returns whether a scroll offset moved; `false`
/// also when the event was queued behind other input. A handler bound
/// with `on_wheel` hears it first.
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
  mods~ : UInt32 = 0U,
) -> Bool {
  guard self.begin_consume(
    Scroll(now_ns, phase, momentum, precise, x, y, dx, dy, mods),
  ) else {
    return false
  }
  let result = self.apply_scroll(
    now_ns, phase, momentum, precise, x, y, dx, dy, mods,
  )
  self.end_consume()
  result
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
  mods : UInt32,
) -> Bool {
  if mods == 0x0800U {
    if self.lock is None && self.dictionary_action(x, y) is Some(show) {
      show(false)
    }
    return true
  }
  if self.lock is Some(lock) && (lock.wheel)(dx, dy) {
    return true
  }
  if self.layer_ctl is Some(l) {
    // By the layer the window shows there, not by the box: a list may have dropped that row since,
    // and the wheel finds what still scrolls around it.
    guard self.scene.wheel_layer(x, y) is Some(layer) && l.eligible(layer) else {
      // A gesture that began before ends here, or its momentum would keep hover off for good.
      if !(phase is None && momentum is None) {
        self.scene.apply_scroll(
          now_ns,
          Cancelled,
          None,
          false,
          0.0,
          0.0,
          0.0,
          0.0,
        )
        |> ignore
        self.drop_scroll_settled()
      }
      return false
    }
  }
  if self.trace is Some(t) {
    (t.node)(Wheel, self.hit_accepted(x, y, false))
  }
  let plain = (dx : Float, dy : Float) => {
    match self.ext {
      Some({ scroll: Some(f), .. }) =>
        f(now_ns, phase, momentum, precise, x, y, dx, dy)
      _ =>
        self.scene.apply_scroll(now_ns, phase, momentum, precise, x, y, dx, dy)
    }
  }
  let moved = match self.wheel_hook {
    None =>
      if (mods & (MAGNIFY | SMART | ROTATE | PRESSURE | @engine.mod_ctrl)) != 0U {
        false
      } else {
        plain(dx, dy)
      }
    Some(h) => {
      let ev : WheelEvent = { x, y, dx, dy, mods, precise, phase, momentum, }
      match (h.take)(ev, now_ns) {
        Used => return true
        Stays => plain(0.0, 0.0)
        Scrolls(id) => (h.scroll)(ev, now_ns, id)
        Plain => {
          let moved = plain(dx, dy)
          if moved {
            h.owner.val = Plain
          }
          moved
        }
      }
    }
  }
  if moved {
    self.wheeled = self.accepted
    if self.scroll_hook is Some(h) {
      (h.wheeled)()
    }
  }
  self.drop_scroll_settled()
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
/// to discard the composition. An IME key stamped with an earlier session is
/// dropped at `L0`.
///
/// A key meant for one node names it as `target`: unless input goes to that node when the key's
/// turn comes, nothing takes it.
pub fn SceneDriver::push_key(
  self : SceneDriver,
  ev : KeyInput,
  target? : @engine.StableId,
) -> KeyTier {
  guard self.begin_consume(Key(ev, target)) else { return Queued }
  let result = self.apply_key_to(ev, target)
  self.end_consume()
  result
}

///|
fn SceneDriver::apply_key_to(
  self : SceneDriver,
  ev : KeyInput,
  target : @engine.StableId?,
) -> KeyTier {
  let tier = match target {
    Some(id) if !id.is_present() || self.input_focus() != id => Unhandled
    _ => self.apply_key(ev)
  }
  // Across rows the destination may only exist after the next layout.
  if ev.is_tab() &&
    self.focus_hook is Some({ rows: Some(rows), .. }) &&
    !(rows.crossing)() &&
    self.check_row_focus() {
    self.settle(true)
  }
  tier
}

///|
fn SceneDriver::edit_field(
  self : SceneDriver,
  field : FieldRef,
  f : (FieldRef) -> Bool,
) -> Bool {
  match self.code {
    Some(h) => (h.edit)(field, f)
    None => self.apply_edit(field, f)
  }
}

///|
/// Runs one user edit `f` of `field`: the host hears a change of the committed value, and a change
/// of value or composition settles what it woke.
fn SceneDriver::apply_edit(
  self : SceneDriver,
  field : FieldRef,
  f : (FieldRef) -> Bool,
) -> Bool {
  let before = field_value_rev(field)
  if field is Plain(b, _) && b.history is Some(h) {
    if self.frame_ns - h.time > 750000000UL {
      h.stack = h.stack.checkpoint()
    }
    h.time = self.frame_ns
  }
  let composing = field_composing(field)
  let told = self.outbox.length()
  let handled = f(field)
  let key = match field {
    Plain(_, k) | Secret(_, k) | Doc(_, k) => k
  }
  let changed = field_value_rev(field) != before
  // `composition_ended` may have said it.
  if handled &&
    changed &&
    !(self.outbox.length() > told &&
    self.outbox.last() is Some(TextEdited(k)) &&
    k == key) {
    self.outbox.push(TextEdited(key))
  }
  // An edit that changed the value or started or ended a composition settles what it woke
  // before it returns, as `invoke_app` does for a native handler, so the next input reads it
  // (N5). A caret or selection move keeps the old timing. Inside a frame the frame pipeline
  // settles it.
  if !self.in_frame && (changed || field_composing(field) != composing) {
    self.invoke_app(() => ())
  }
  handled
}

///|
fn field_composing(field : FieldRef) -> Bool {
  match field {
    Plain(b, _) => b.is_composing()
    Secret(_, _) => false
    Doc(t, _) => (t.is_composing)()
  }
}

///|
/// Identifies the committed value: the text of a plain field, the edit
/// revision of a secret one (its text is not for comparing here) and of one
/// that keeps its own text.
fn field_value_rev(field : FieldRef) -> String {
  match field {
    Plain(b, _) => b.text()
    Secret(s, _) => s.version.peek().to_string()
    Doc(t, _) => (t.revision)().to_string()
  }
}

///|
/// `L2`: primary-mod `A`, `C`, `X` and `V` on a focused field, matched as
/// exact chords — with Shift or Option added they belong to the keymap. A
/// secret field can select its mask but never yields its value.
fn SceneDriver::apply_clipboard_chord(
  self : SceneDriver,
  field : FieldRef,
  ev : KeyInput,
  origin : KeyOrigin,
) -> Bool {
  if origin.paste is Some((_, _, Some(deliver))) &&
    (origin.batch == 0UL || origin.batch != self.keys.clip_batch) {
    deliver()
    return true
  }
  if field is Doc(t, k) {
    return self.target_chord(t, k, ev, origin)
  }
  let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
  let pm = self.primary_mod
  if field is Plain(b, _) && b.history is Some(_) {
    let undo = chord == @engine.chord_char(pm, 'z')
    if undo ||
      chord == @engine.chord_char(pm | @engine.mod_shift, 'z') ||
      chord == @engine.chord_char(@engine.mod_ctrl, 'y') {
      self.edit_field(field, _ => b.restore(!undo)) |> ignore
      return true
    }
  }
  if chord == @engine.chord_char(pm, 'a') {
    if field is Plain(b, _) {
      b.select_all() |> ignore
    } else if field is Secret(s, _) {
      s.caret = s.chars.length()
      s.selected = s.caret > 0
    }
    true
  } else if chord == @engine.chord_char(pm, 'c') ||
    chord == @engine.chord_char(pm, 'x') {
    if field is Plain(b, _) && !b.selected_text().is_empty() {
      let text = if self.code is Some(h) &&
        h.fields.search_by(cf => cf.id == self.input_focus()) is Some(i) &&
        h.fields[i].commands is Some(cmd) {
        (cmd.copy)().unwrap_or(b.selected_text())
      } else {
        b.selected_text()
      }
      self.write_clipboard(origin, Clip::text(text))
      if chord == @engine.chord_char(pm, 'x') {
        self.intend(Cut)
        self.edit_field(field, _ => b.delete_selection()) |> ignore
      }
    }
    true
  } else if chord == @engine.chord_char(pm, 'v') {
    if self.clipboard_reader is Some(read) {
      let clip = self.pasted(origin, read)
      if !clip.text.is_empty() {
        self.apply_paste(clip, false) |> ignore
      }
    }
    true
  } else {
    false
  }
}

///|
fn SceneDriver::apply_field_selector(
  self : SceneDriver,
  buffer : TextBuffer,
  ev : KeyInput,
) -> Bool {
  let sel = ev.selector
  let shift = (ev.mods & @engine.mod_shift) != 0U
  guard (
      @engine.is_visual_line_selector(sel) ||
      (self.writing is Some(_) && is_navigation_selector(sel))
    ) &&
    self.input_shaper is Some(shaper) else {
    return buffer.apply_unshaped_selector(sel, shift~)
  }
  let id = self.input_focus()
  if self.graph.pending_effects() > 0 {
    self.graph.flush() |> ignore
  }
  guard self.scene.is_valid(id) && self.input_focus() == id else {
    return false
  }
  let text = buffer.state.text
  let epoch = shaper.font_epoch()
  let mut laid_out = self.scene.laid_out_text_shape(id, text, epoch)
  if self.scene.needs_layout() || laid_out is None {
    // Input runs between frames. Lay out live nodes only; the next frame still
    // owns overlays, encoding, and publishing the result.
    if !self.scene.needs_layout() {
      self.scene.mark_dirty(@engine.dirty_layout)
    }
    self.scene.mark_dirty(@engine.dirty_paint)
    if !self.layout_for_input(shaper) {
      return true
    }
    laid_out = self.scene.laid_out_text_shape(id, text, epoch)
  }
  match laid_out {
    Some((shape, size)) =>
      if self.writing is Some(w) &&
        (w.navigate)(shaper, id, buffer.state, sel, shift) is Some(next) {
        buffer.install(next) |> ignore
        true
      } else if @engine.is_visual_line_selector(sel) {
        buffer.apply_shaped_selector(sel, shaper, Some(shape), size)
      } else {
        buffer.apply_unshaped_selector(sel, shift~)
      }
    // An invalidated font epoch must not turn a display-line deletion into
    // a hard-line deletion while a font table is being rebuilt.
    None => true
  }
}

///|
fn SceneDriver::dispatch_keymap(self : SceneDriver, ev : KeyInput) -> Bool {
  // With native bindings in play the chain is walked once, native and host alike.
  if self.native is Some(h) {
    return (h.keys_bubble)(ev)
  }
  ev.match_binding(chord => {
    match self.scene.resolve_keymap_dispatch(chord) {
      Command(_, scope, slot, cmd) => {
        self.outbox.push(Command(cmd, scope, slot))
        self.log.record(L3)
        true
      }
      Dismiss(_, _, _) => {
        self.log.record(L3)
        true
      }
      NoMatch => false
    }
  })
}

///|
fn SceneDriver::apply_key(
  self : SceneDriver,
  ev : KeyInput,
  origin~ : KeyOrigin = plain_key,
) -> KeyTier {
  self.note_press()
  self.keys.active = Some(ev)
  let tier = self.apply_key_inner(ev, origin)
  self.keys.active = None
  if self.focus_hook is Some(h) {
    h.sync_focus(
      backwards=if tier is L4 {
        Some(
          (ev.mods & @engine.mod_shift) != 0U ||
          ev.selector == @engine.sel_insert_backtab,
        )
      } else {
        None
      },
    )
  }
  tier
}

///|
fn SceneDriver::apply_key_inner(
  self : SceneDriver,
  ev : KeyInput,
  origin : KeyOrigin,
) -> KeyTier {
  let scene = self.scene
  if ev.key_code == @engine.vk_escape && self.lock is Some(lock) {
    (lock.finish)(Escape)
    self.log.record(L3)
    return L3
  }
  // Before anything below reads the focus, which the cancel may move.
  self.check_wait() |> ignore
  // L0: there must be an accepted frame to arbitrate against, and an IME key
  // must belong to the current IME session. A plain key stamped with an
  // earlier session still routes: the host stamps every key, and one typed
  // right after a Tab or click in the same batch belongs to the new focus.
  if scene.accepted_frame_id() == 0U {
    return L0
  }
  self.sync_ime_owner() |> ignore
  if !self.typed_while_focused(ev.ime_session) {
    return L0
  }
  if ev.synthetic_ime &&
    ev.ime_session != 0U &&
    ev.ime_session != self.ime_session {
    self.log.stale_ime = self.log.stale_ime + 1
    return L0
  }
  if self.trace is Some(t) {
    (t.node)(Key, self.input_focus())
  }
  let field = self.focused_field()
  // L1, composing: consume unconditionally.
  let composing = match field {
    Some(f) => field_composing(f)
    None => false
  }
  // Explicit submit fields commit marked text in their Return handler.
  if composing &&
    !ev.synthetic_ime &&
    ev.key_code == @engine.vk_return &&
    field is Some(Plain(b, _)) &&
    b.submit_composition &&
    self.dispatch_keymap(ev) {
    return L3
  }
  // Tab hands off focus, whose IME owner commits the composition.
  let tab_key = ev.is_tab()
  if (composing && !tab_key) || ev.synthetic_ime {
    self.log.record(L1)
    return L1
  }
  if self.focus_hook is Some({ wait: Some(w), .. }) && self.place_ok(w.place) {
    if !ev.repeat {
      let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
      // Modifier positions are contiguous from MetaRight through Fn. Older Web
      // hosts sent UNKNOWN_KEY without text for the same press.
      if ev.key_code == @engine.vk_escape {
        self.end_wait(w, None)
      } else if chord != 0U &&
        !(ev.key_code >= 54U && ev.key_code <= 63U) &&
        !(ev.key_code == 0x100U && ev.chars.is_empty()) {
        self.end_wait(w, Some(ev))
      }
    }
    self.log.record(L3)
    return L3
  }
  // An open drag takes its cancel keys after L0 and L1 and before the Cancel route (rule F6).
  if self.pointer is Some({ drag: Some(_), .. }) &&
    self.drag_hook is Some(h) &&
    (h.cancels)(ev) {
    self.end_pointer(Cancel) |> ignore
    self.log.record(L1)
    return L1
  }
  if self.layer_ctl is Some(l) {
    // A host may deliver Cmd+. as a plain chord with no selector.
    let chord = @engine.normalize_chord(ev.key_code, ev.mods, ev.chars)
    let cancel = !ev.repeat &&
      (
        ev.selector == @engine.sel_cancel_operation ||
        @engine.is_cancel_chord(chord)
      )
    if cancel && l.cancel(chord) {
      self.log.record(L3)
      return L3
    }
    let f = self.owner_focus()
    if l.keys_blocked() || (f.is_present() && !l.eligible(f)) {
      return L0
    }
  }
  if self.native is Some(h) && (h.capture)(ev) {
    return L3
  }
  // L1a: active-descendant pre-scan on a focused list. Like Elm's L2.5, a plain
  // key moves the cursor only without modifiers, so Meta+Down and the like leave
  // the active row alone; the platform's move selectors (Ctrl+N/P) keep their
  // meaning. PageUp/PageDown step by the rows the list shows.
  let plain = ev.mods == 0U
  let up = (
      ev.selector == @engine.sel_move_up &&
      (plain || ev.key_code != @engine.vk_up)
    ) ||
    (plain && ev.selector == 0U && ev.key_code == @engine.vk_up)
  let down = (
      ev.selector == @engine.sel_move_down &&
      (plain || ev.key_code != @engine.vk_down)
    ) ||
    (plain && ev.selector == 0U && ev.key_code == @engine.vk_down)
  let page_up = plain && ev.selector == 0U && ev.key_code == @engine.vk_page_up
  let page_down = plain &&
    ev.selector == 0U &&
    ev.key_code == @engine.vk_page_down
  if (up || down || page_up || page_down) && self.focused_list() is Some(list) {
    // A binding of the page keys on the list or an ancestor keeps them, as it
    // did when the app owned paging (a grid's own PageUp/PageDown); the shared
    // step below is only the fallback when no binding matches.
    if (page_up || page_down) && self.dispatch_keymap(ev) {
      return L3
    }
    self.log.record(L1a)
    let total = list.total_rows()
    if total > 0 && self.cursor_rec(list) is Some(rec) {
      let cur = self.graph.untrack(() => rec.row())
      let step = if down {
        1
      } else if page_down || page_up {
        let h = match scene.abs_rect(list.id()) {
          Some(r) if r.h > 0.0 => r.h.to_double()
          _ => list.viewport_h
        }
        let page = if list.row_h > 0.0 && h > 0.0 {
          (h / list.row_h).floor().to_int().max(1)
        } else {
          1
        }
        if page_up {
          -page
        } else {
          page
        }
      } else {
        -1
      }
      let next = if cur < 0 {
        0
      } else {
        (cur + step).clamp(min=0, max=total - 1)
      }
      // The app hears the move through the cursor signal, inside this one batch. It may release
      // the list or move the cursor again; the settle that ends the batch reveals whatever
      // record is left afterwards.
      self.invoke_app(() => write_cursor(rec, next))
    }
    return L1a
  }
  if field is Some(f) {
    if self.code is Some(h) && (h.key)(ev) {
      self.log.record(L1)
      return L1
    }
    // A palette's scoped navigation takes precedence, but an ordinary field
    // still owns the vertical selector when no binding matches.
    if is_vertical_navigation_selector(ev.selector) &&
      (match f {
        Plain(buffer, _) => !buffer.multiline
        Secret(_, _) => true
        Doc(_, _) => false
      }) &&
      self.dispatch_keymap(ev) {
      return L3
    }
    // A document can take raw Option chords. Host InsertText carries
    // only Shift here, including text produced by AltGr.
    if f is Doc(t, _) && (t.chord)(ev) is Some(act) {
      self.edit_field(f, _ => {
        act()
        true
      })
      |> ignore
      self.log.record(L3)
      return L3
    }
    // L1, not composing: text and editing selectors belong to the field.
    // Shift and Option both produce real text on macOS; only a command or
    // control chord is not typing.
    let plain_mods = (ev.mods & (@engine.mod_meta | @engine.mod_ctrl)) == 0U
    if origin.types &&
      ev.selector == 0U &&
      !ev.chars.is_empty() &&
      plain_mods &&
      !(f is Doc(t, _) && (t.is_read_only)()) {
      if self.code is Some(h) {
        h.replacing.val = true
      }
      if f is Doc(t, k) {
        self.target_edit(t, k, -1, 0, Insert(ev.chars)) |> ignore
      } else {
        self.edit_field(f, fr => {
          match fr {
            Plain(b, _) => b.insert_text(ev.chars)
            Secret(s, _) => s.insert_text(ev.chars)
            Doc(_, _) => false
          }
        })
        |> ignore
      }
      self.log.edits = self.log.edits + 1
      self.log.record(L1)
      return L1
    }
    if ev.selector != 0U {
      let before = field_value_rev(f)
      let owned = self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => self.apply_field_selector(b, ev)
          Secret(s, _) => s.apply_selector(ev.selector)
          Doc(t, _) => (t.key)(ev)
        }
      })
      if owned {
        // A deletion with nothing to delete goes to the field's own key binding, if it has one: a
        // tag input removes its last tag that way. No ancestor hears it.
        if is_delete_selector(ev.selector) &&
          field_value_rev(f) == before &&
          self.native is Some(h) &&
          (h.keys_focused)(ev) {
          return L3
        }
        self.log.edits = self.log.edits + 1
        self.log.record(L1)
        return L1
      }
    }
    // L2: the field's clipboard chords. Without a focused field they fall
    // through to the keymap.
    if self.apply_clipboard_chord(f, ev, origin) {
      self.log.record(L2)
      return L2
    }
  }
  // Like Elm L2.5, rove after editor and list navigation, before keymap.
  let focus = self.input_focus()
  if field is None &&
    ev.mods == 0U &&
    scene.is_valid(focus) &&
    scene.is_node_interactive_in_stack(focus) &&
    (scene.control_flags_of(focus) & @engine.ctrl_disabled) == 0U &&
    scene.apply_roving_arrow(
      if self.writing is Some(w) {
        (w.roving)(focus, ev.key_code)
      } else {
        ev.key_code
      },
      self.vw,
      self.vh,
    ) {
    self.sync_ime_owner() |> ignore
    let target = scene.focused_id()
    if target != focus &&
      (!self.submit_replay || scene.in_accepted_keymap(target)) &&
      (scene.control_flags_of(target) & @engine.ctrl_roving_choice) != 0U {
      // The selection follows the click the new target has now.
      if self.native is Some(h) && (h.can_click)(target) {
        (h.run_click)(target, None) |> ignore
      } else if self.accepted_entry(target) is Some(entry) {
        self.invoke(entry, target)
      }
    }
    self.log.record(L2_5)
    return L2_5
  }
  // L2.5: Space activates the focused control; on a focused list, Space or
  // Return activates the cursor row.
  let space = ev.key_code == @engine.vk_space && ev.mods == 0U
  let enter = (
      ev.key_code == @engine.vk_return ||
      ev.selector == @engine.sel_insert_newline
    ) &&
    ev.mods == 0U
  // A focused binding (e.g. a tree checkbox) takes Space before default activation.
  if space && self.native is Some(h) && (h.keys_focused)(ev) {
    return L3
  }
  if space || enter {
    match self.focused_list() {
      Some(list) => {
        let cur = self.list_cursor(list)
        if self.native is Some(h) && (h.has_row)(list.id()) {
          // The cursor row, whether or not its node is mounted; a held key does not repeat it.
          if cur >= 0 && cur < list.total_rows() && !ev.repeat {
            (h.run_row)(list.id(), cur) |> ignore
          }
        } else if !ev.repeat &&
          cur >= 0 &&
          list.row_id(cur) is Some(rid) &&
          scene.in_accepted_keymap(rid) &&
          self.accepted_entry(rid) is Some(e) {
          self.invoke(e, rid)
        }
        self.log.record(L2_5)
        return L2_5
      }
      None =>
        if space {
          let focus = self.input_focus()
          // A handler can be registered before its node joins the tree.
          let action = if scene.in_accepted_keymap(focus) {
            self.accepted_entry(focus)
          } else {
            None
          }
          // Tab can reach a newly mounted switch before the next frame. A
          // programmatic focus change during submit grants no such activation.
          if self.native is Some(h) &&
            (action is Some(_) || focus == self.keys.tab_target) &&
            (h.can_click)(focus) {
            if !ev.repeat {
              (h.run_click)(focus, None) |> ignore
            }
            self.log.record(L2_5)
            return L2_5
          }
          // A focused control without an action leaves Space to its keymap.
          if action is Some(e) {
            if !ev.repeat {
              self.invoke(e, focus)
            }
            self.log.record(L2_5)
            return L2_5
          }
        }
    }
  }
  // L3: keymap bubbling against the accepted keymap.
  if self.dispatch_keymap(ev) {
    return L3
  }
  // L4: Tab traversal inside the active focus scope.
  if ev.is_tab() {
    let backwards = (ev.mods & @engine.mod_shift) != 0U ||
      ev.selector == @engine.sel_insert_backtab
    // A Tab that would land in a layer input may not reach yet only consumes the key;
    // the frame settles focus.
    if self.layer_ctl is Some(l) && !l.tab_ok(backwards, self.vw, self.vh) {
      self.log.record(L4)
      return L4
    }
    // A press held on a control is not released onto the node focus moved to, and a drag ends here.
    if self.native is Some(_) || self.dragging() {
      self.end_pointer(Cancel) |> ignore
    }
    let from = scene.focused_id()
    if self.focus_hook is Some({ rows: Some(r), .. }) && (r.tab)(backwards) {
      self.log.record(L4)
      return L4
    }
    let took = scene.apply_tab_in_scope(
      backwards,
      self.vw,
      self.vh,
      exit_at_edge=self.tab_exit,
    )
    self.remember_row()
    self.sync_ime_owner() |> ignore
    if !took {
      return Unhandled
    }
    if from != scene.focused_id() {
      if !self.submit_replay &&
        self.root() is Some(root) &&
        scene.in_accepted_keymap(root.id()) {
        self.keys.tab_target = scene.focused_id()
      }
      self.select_on_entry()
    }
    if self.focus_hook is Some(h) &&
      from.is_present() &&
      scene.focused_id() == from {
      (h.wrapped)()
      if h.native_focus is Some(notify) && scene.focused_id() == from {
        notify(Some(backwards), true)
      }
    }
    self.log.record(L4)
    return L4
  }
  Unhandled
}

///|
/// The field an IME event of `session` may edit: the current owner,
/// and only while `session` is current. A late event of an earlier session
/// is counted and dropped; a secret field never takes IME input.
fn SceneDriver::ime_target(self : SceneDriver, session : UInt32) -> FieldRef? {
  self.sync_ime_owner() |> ignore
  if session != self.ime_session {
    self.log.stale_ime = self.log.stale_ime + 1
    return None
  }
  match self.fields.get(self.ime_owner) {
    Some(Plain(_, _) | Doc(_, _) as field) if self.ime_owner != 0UL &&
      self.layer_ok(unpack_id(self.ime_owner)) => Some(field)
    _ => None
  }
}

///|
/// The host started or changed a composition in the field it composes for.
/// `session` is the one the host was given with the IME model. Returns
/// `false` when the session is stale or no plain field owns the IME.
/// `replace_start` / `replace_len` name the UTF-16 range of the shown text the
/// composition replaces; `-1` replaces the previous composition or selection.
pub fn SceneDriver::push_ime_marked(
  self : SceneDriver,
  text : String,
  session~ : UInt32,
  sel_start~ : Int32 = -1,
  sel_len~ : Int32 = 0,
  clauses~ : Array[@engine.MarkedClause] = [],
  replace_start~ : Int32 = -1,
  replace_len~ : Int32 = 0,
) -> Bool {
  guard self.begin_consume(
    ImeMarked(
      text, sel_start, sel_len, clauses, session, replace_start, replace_len,
    ),
  ) else {
    return true
  }
  let result = self.apply_ime_marked(
    text, sel_start, sel_len, clauses, session, replace_start, replace_len,
  )
  self.end_consume()
  result
}

///|
fn SceneDriver::apply_ime_marked(
  self : SceneDriver,
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clauses : Array[@engine.MarkedClause],
  session : UInt32,
  replace_start : Int32,
  replace_len : Int32,
) -> Bool {
  guard self.ime_target(session) is Some(field) else { return false }
  self.cancel_continuation()
  if self.trace is Some(t) {
    (t.node)(ImeMarked, unpack_id(self.ime_owner))
  }
  if field is Doc(t, k) {
    let start = if sel_start < 0 { text.length() } else { sel_start }
    return self.target_edit(
      t,
      k,
      replace_start,
      replace_len,
      Compose(text, (start, start + sel_len.max(0))),
    )
  }
  guard field is Plain(b, _) else { return false }
  // Over a selection or an explicit range a composition also edits committed text.
  self.edit_field(field, _ => {
    b.edit(replace_start, replace_len, text, true, sel_start, sel_len, clauses)
    |> ignore
    true
  })
}

///|
/// The host committed text: a finished composition, or a character the IME
/// inserted directly. Only the plain field of `session` takes it.
/// `replace_start` / `replace_len` name the UTF-16 range of the shown text it
/// replaces (a TSF `SetText` over existing text); `-1` replaces the composition
/// or selection.
pub fn SceneDriver::push_ime_commit(
  self : SceneDriver,
  text : String,
  session~ : UInt32,
  replace_start~ : Int32 = -1,
  replace_len~ : Int32 = 0,
) -> Bool {
  guard self.begin_consume(ImeCommit(text, session, replace_start, replace_len)) else {
    return true
  }
  let result = self.apply_ime_commit(text, session, replace_start, replace_len)
  self.end_consume()
  result
}

///|
fn SceneDriver::apply_ime_commit(
  self : SceneDriver,
  text : String,
  session : UInt32,
  replace_start : Int32,
  replace_len : Int32,
) -> Bool {
  guard self.ime_target(session) is Some(field) else { return false }
  if self.trace is Some(t) {
    (t.node)(ImeCommit, unpack_id(self.ime_owner))
  }
  if field is Doc(t, k) {
    return self.target_edit(t, k, replace_start, replace_len, Insert(text))
  }
  guard field is Plain(b, _) else { return false }
  if self.code is Some(h) {
    h.replacing.val = true
  }
  self.edit_field(field, _ => {
    b.commit_range(text, replace_start, replace_len) |> ignore
    true
  })
}

///|
/// The host ended the composition of `session` in place.
pub fn SceneDriver::push_ime_unmark(
  self : SceneDriver,
  session~ : UInt32,
) -> Bool {
  guard self.begin_consume(ImeUnmark(session)) else { return true }
  let result = self.apply_ime_unmark(session)
  self.end_consume()
  result
}

///|
fn SceneDriver::apply_ime_unmark(self : SceneDriver, session : UInt32) -> Bool {
  guard self.ime_target(session) is Some(field) else { return false }
  if self.trace is Some(t) {
    (t.node)(ImeUnmark, unpack_id(self.ime_owner))
  }
  match field {
    Doc(t, k) => self.target_edit(t, k, -1, 0, Settle)
    Plain(b, _) =>
      self.edit_field(field, _ => {
        b.unmark() |> ignore
        true
      })
    Secret(_, _) => false
  }
}

///|
/// What the host read from the clipboard for a paste. `bare` when the user asked for the text
/// without its formatting. A paste that waits is for the field of `session`, or for any with `0`.
pub fn SceneDriver::push_paste(
  self : SceneDriver,
  text : String,
  html~ : String = "",
  bare~ : Bool = false,
  session~ : UInt32 = 0U,
) -> Bool {
  let clip = Clip::{ text, html, }.within_limit()
  guard self.begin_consume(Paste(clip, bare, session)) else { return true }
  let result = self.apply_paste(clip, bare)
  self.end_consume()
  result
}

///|
fn SceneDriver::apply_paste(
  self : SceneDriver,
  clip : Clip,
  bare : Bool,
) -> Bool {
  let text = clip.text
  match self.focused_field() {
    // Only HTML is nothing for a field of plain text.
    Some(Plain(_, _) | Secret(_, _)) if text.is_empty() && !clip.html.is_empty() =>
      false
    Some(f) => {
      if self.trace is Some(t) {
        (t.node)(Paste, self.input_focus())
      }
      self.intend(Paste)
      self.edit_field(f, fr => {
        match fr {
          Plain(b, _) => {
            if b.history is Some(h) {
              h.paste = true
            }
            let changed = b.insert_text(text)
            if b.history is Some(h) {
              h.paste = false
            }
            changed
          }
          Secret(s, _) => s.insert_text(text)
          Doc(t, _) => {
            (t.paste)(if bare { Clip::text(text) } else { clip }, bare)
            true
          }
        }
      })
    }
    None => false
  }
}

///|
/// Moves keyboard focus to `id` on the host's own behalf, as when a closed scope hands it back.
/// Unlike an AX request it needs no published tree to name the node.
pub fn SceneDriver::focus_id(self : SceneDriver, id : @engine.StableId) -> Bool {
  let ok = self.focus_node(id)
  if self.focus_hook is Some(h) {
    h.sync_focus()
  }
  ok
}

///|
/// The IME model of the field with input focus, for the host's model channel;
/// `None` when no field has it.
pub fn SceneDriver::ime_model(self : SceneDriver) -> ImeModel? {
  guard self.window_focused else { return None }
  match self.focused_field() {
    Some(Plain(b, _)) => {
      let st = b.state()
      let (s, e) = st.selection_range()
      Some({
        active: true,
        session: self.ime_session,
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
        session: self.ime_session,
        text: self.graph.untrack(() => s.masked_display()),
        sel_start: s.caret(),
        sel_len: 0,
        marked_start: -1,
        marked_len: 0,
      })
    Some(Doc(t, _)) => {
      let { text, selection, marked, .. } = (t.mirror)(self.ime_session)
      let (marked_start, marked_len) = match marked {
        Some((from, to)) => (from, to - from)
        None => (-1, 0)
      }
      Some({
        active: !(t.is_read_only)(),
        session: self.ime_session,
        text,
        sel_start: selection.0,
        sel_len: selection.1 - selection.0,
        marked_start,
        marked_len,
      })
    }
    None => None
  }
}

///|
fn SceneDriver::focused_overlay_edit(self : SceneDriver) -> TextCaret? {
  // Painting reads this frame's focus; whether input may reach it is checked on input.
  let field = self.window_text_focus()
  guard field.is_present() &&
    self.scene.is_node_interactive_in_stack(field) &&
    self.fields.get(pack_id(field)) is Some(entry) else {
    return None
  }
  if entry is Doc(t, _) {
    return (t.overlay)()
  }
  let (edit, revision) = match entry {
    Doc(_, _) => return None
    Plain(buffer, _) => (buffer.state(), buffer.version.peek())
    Secret(buffer, _) => {
      guard self.scene.text_of(field) is Some((mask, _)) else { return None }
      let caret = buffer.caret()
      let state = {
        ..@engine.TextEditState::new(text=mask),
        anchor: if buffer.selected {
          0
        } else {
          caret
        },
        focus: caret,
      }
      (state, if buffer.selected { -1 } else { buffer.version.peek() })
    }
  }
  Some({ text: field, edit, offset: edit.focus, revision, })
}

///|
/// Whether clipping left a visible insertion marker in the accepted frame.
pub fn SceneDriver::ime_caret_visible(self : SceneDriver) -> Bool {
  self.accepted_caret is Some((session, caret)) &&
  session == self.ime_session &&
  caret.visible
}

///|
/// The caret rectangle encoded in the last accepted frame for this IME session.
pub fn SceneDriver::ime_caret_rect(self : SceneDriver) -> (Int32, @nb.Rect)? {
  guard self.accepted_caret is Some((session, caret)) &&
    session == self.ime_session else {
    return None
  }
  Some((caret.caret_utf16, caret.rect_pt))
}

///|
fn unpack_id(packed : UInt64) -> @engine.StableId {
  { idx: (packed >> 32).to_uint().reinterpret_as_int(), gen: packed.to_uint(), }
}

///|
/// Read through the attached window on a user action. None means no reader.
/// The window interface returns an empty string when no text was obtained.
pub fn SceneDriver::clipboard_text(self : SceneDriver) -> String? {
  guard !self.root_scope.is_disposed() && self.clipboard_reader is Some(read) else {
    return None
  }
  Some(read())
}
