///|
/// Focus scopes and keymaps for script (Step C, C-7).
///
/// Key routing stays in MoonBit: a keymap is a static table the compiler put
/// in the manifest next to the row templates, bound to a node by its index.
/// The driver matches chords against the accepted keymap at `L3`; a hit comes
/// back from `dispatch_pending` as one `dispatch(action, "", gen)`, a miss and
/// anything typed while composing never reach script.

///|
/// One key of a static keymap: `Mod` is the platform's primary modifier,
/// resolved from `SceneDriver::primary_mod` when the table is bound.
priv enum KeyBase {
  Printable(Char)
  Named(UInt32)
}

///|
priv struct KeySpec {
  primary : Bool
  mods : UInt32
  base : KeyBase
}

///|
priv struct KeymapTable {
  id : String
  bindings : Array[(KeySpec, String)]
}

///|
/// A bound keymap: its owner handle (adopted in the binding scope) and the
/// chords and action ids resolved when it was bound.
priv struct KeymapBinding {
  h : Int32
  chords : Array[UInt32]
  cmds : Array[UInt32]
  /// The token its chords were last shown with, written as the node's action
  /// slot: a hit names the showing it came from.
  mut token : Int32
}

///|
/// What script asked of one node, and what the scene holds for it. Kept off
/// `NodeRec` because only a few nodes carry it; keyed by the node handle and
/// dropped with it.
///
/// `RuntimeHost::publish` is the only writer of the node's keymap and focus
/// flags: what reaches the scene is what was asked, while its owner lives
/// and the node is not hidden.
priv struct NodeBinding {
  node : @signal.NodeHandle
  mut keymap : KeymapBinding?
  /// Whether `keymap`'s chords are in the scene.
  mut keymap_on : Bool
  /// The scope handle that set `flags`; the latest caller owns them.
  mut focus_owner : Int32
  mut flags : UInt32
  /// The flags in the scene.
  mut published : UInt32
  /// The node that held focus when `restore` was published.
  mut restore_to : @engine.StableId
}

///|
let max_keymaps : Int32 = 256

///|
let max_bindings : Int32 = 64

///|
/// The action scope a script keymap's node is written with: reserved for
/// this runtime. A keymap command in this scope is script's and never the
/// platform's; any other scope is a native keymap's. Driver-registered click
/// actions use `0`.
let tsx_command_scope : Int32 = 0x4E425458

///|
let focus_scope_mask : UInt32 = 7U

///|
let focus_roving_horizontal : UInt32 = 8U

///|
fn named_key(name : String) -> UInt32? {
  match name {
    "Enter" => Some(@engine.vk_return)
    "Escape" => Some(@engine.vk_escape)
    "Space" => Some(@engine.vk_space)
    "Backspace" => Some(@engine.vk_backspace)
    "Delete" => Some(@engine.vk_forward_delete)
    "Up" => Some(@engine.vk_up)
    "Down" => Some(@engine.vk_down)
    "Left" => Some(@engine.vk_left)
    "Right" => Some(@engine.vk_right)
    "Home" => Some(@engine.vk_home)
    "End" => Some(@engine.vk_end)
    "PageUp" => Some(@engine.vk_page_up)
    "PageDown" => Some(@engine.vk_page_down)
    "F1" => Some(@engine.vk_f1)
    "F2" => Some(@engine.vk_f2)
    "F3" => Some(@engine.vk_f3)
    "F4" => Some(@engine.vk_f4)
    "F5" => Some(@engine.vk_f5)
    "F6" => Some(@engine.vk_f6)
    "F7" => Some(@engine.vk_f7)
    "F8" => Some(@engine.vk_f8)
    "F9" => Some(@engine.vk_f9)
    "F10" => Some(@engine.vk_f10)
    "F11" => Some(@engine.vk_f11)
    "F12" => Some(@engine.vk_f12)
    _ => None
  }
}

///|
/// Parses `Mod+Shift+K`-style chords: modifiers `Mod`, `Ctrl`, `Alt`, `Shift`,
/// `Meta`, each at most once, then one key — a printable ASCII character other
/// than `+`, or a `named_key`. `Mod` cannot be combined with `Ctrl` or `Meta`,
/// which it stands for on one platform or the other. Tab is never a binding:
/// it belongs to traversal.
///
/// Hosts report a printable key unshifted, as macOS does under Command and
/// the Web does from the physical letter or digit key. A printable chord
/// therefore takes `Shift` only on a letter, or on a digit beside `Mod`,
/// `Ctrl` or `Meta`; and `Alt` only on a letter or digit beside one of those,
/// since Option alone turns the key into another character on the Web.
fn parse_key_spec(s : String) -> KeySpec? {
  let parts = s.split("+").map(p => p.to_owned()).to_array()
  guard parts.length() >= 1 && parts.length() <= 6 else { return None }
  let mut primary = false
  let mut mods = 0U
  for i = 0; i < parts.length() - 1; i = i + 1 {
    let bit = match parts[i] {
      "Mod" => 0U
      "Ctrl" => @engine.mod_ctrl
      "Alt" => @engine.mod_alt
      "Shift" => @engine.mod_shift
      "Meta" => @engine.mod_meta
      _ => return None
    }
    if bit == 0U {
      guard !primary else { return None }
      primary = true
    } else {
      guard (mods & bit) == 0U else { return None }
      mods = mods | bit
    }
  }
  if primary && (mods & (@engine.mod_ctrl | @engine.mod_meta)) != 0U {
    return None
  }
  let key = parts[parts.length() - 1]
  let base = if key.length() == 1 {
    let c = key.code_unit_at(0).to_int()
    guard c >= 0x21 && c <= 0x7E && c != 0x2B else { return None }
    // `chord_char` folds A-Z, so `S` and `s` are one key.
    let c = if c >= 0x41 && c <= 0x5A { c + 32 } else { c }
    let letter = c >= 0x61 && c <= 0x7A
    let digit = c >= 0x30 && c <= 0x39
    let chord = primary || (mods & (@engine.mod_ctrl | @engine.mod_meta)) != 0U
    if (mods & @engine.mod_shift) != 0U && !(letter || (digit && chord)) {
      return None
    }
    if (mods & @engine.mod_alt) != 0U && !((letter || digit) && chord) {
      return None
    }
    Printable(Int32::unsafe_to_char(c))
  } else {
    match named_key(key) {
      Some(vk) => Named(vk)
      None => return None
    }
  }
  Some({ primary, mods, base, })
}

///|
fn KeySpec::chord(self : KeySpec, primary_mod : UInt32) -> UInt32 {
  let mods = if self.primary { self.mods | primary_mod } else { self.mods }
  match self.base {
    Printable(c) => @engine.chord_char(mods, c)
    Named(vk) => @engine.chord_key(mods, vk)
  }
}

///|
fn parse_keymap(v : Json) -> KeymapTable raise TemplateError {
  guard v is Object(obj) else { raise Malformed("keymap must be an object") }
  check_keys(obj, ["id", "bindings"], ["id", "bindings"], "keymap")
  let id = json_string(obj.get("id"), "keymap.id")
  guard is_template_id(id) else {
    raise Malformed("keymap.id `\{id}` must match [a-zA-Z0-9_-]+")
  }
  guard obj.get("bindings") is Some(Array(raw)) &&
    raw.length() > 0 &&
    raw.length() <= max_bindings else {
    raise Malformed(
      "keymap `\{id}`.bindings must hold 1 to \{max_bindings} entries",
    )
  }
  let bindings : Array[(KeySpec, String)] = []
  for b in raw {
    guard b is Object(entry) else {
      raise Malformed("binding of keymap `\{id}` must be an object")
    }
    let what = "binding of keymap `\{id}`"
    check_keys(entry, ["key", "action"], ["key", "action"], what)
    let key = json_string(entry.get("key"), "\{what}.key")
    guard parse_key_spec(key) is Some(spec) else {
      raise Malformed("\{what}.key `\{key}` is not a key chord")
    }
    let action = json_string(entry.get("action"), "\{what}.action")
    guard is_action_name(action) else {
      raise Malformed("\{what}.action `\{action}` is not an action name")
    }
    // `Mod` is `Meta` on one platform and `Ctrl` on the other: a chord that
    // repeats under either reading leaves one binding unreachable there.
    for prev in bindings {
      if prev.0.chord(@engine.mod_meta) == spec.chord(@engine.mod_meta) ||
        prev.0.chord(@engine.mod_ctrl) == spec.chord(@engine.mod_ctrl) {
        raise Malformed("keymap `\{id}` binds `\{key}` twice")
      }
    }
    bindings.push((spec, action))
  }
  { id, bindings, }
}

///|
fn parse_keymaps(v : Json) -> Array[KeymapTable] raise TemplateError {
  guard v is Array(raw) && raw.length() <= max_keymaps else {
    raise Malformed("keymaps must be an array of at most \{max_keymaps}")
  }
  let out : Array[KeymapTable] = []
  for item in raw {
    let km = parse_keymap(item)
    for prev in out {
      if prev.id == km.id {
        raise Malformed("duplicate keymap id `\{km.id}`")
      }
    }
    out.push(km)
  }
  out
}

///|
fn RuntimeHost::binding(
  self : RuntimeHost,
  node_h : Int32,
  node : @signal.NodeHandle,
) -> NodeBinding {
  match self.bindings.get(node_h) {
    Some(b) => b
    None => {
      let b : NodeBinding = {
        node,
        keymap: None,
        keymap_on: false,
        focus_owner: 0,
        flags: 0U,
        published: 0U,
        restore_to: @engine.StableId::invalid(),
      }
      self.bindings[node_h] = b
      b
    }
  }
}

///|
fn engine_packed(id : @engine.StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
}

///|
/// Binds static keymap `table` (its index in the manifest's `keymaps`) to a
/// box. Each chord dispatches its action to script, once per hit, through
/// `dispatch_pending` — as the last accepted frame showed the keymap. Returns
/// a handle owned by `scope`; disposing `scope` unbinds the table and revokes
/// its routes. While the box is hidden its chords are out of the scene and a
/// hit already queued is dropped.
///
/// Refused with `ERR_INVALID_ARG` on a text node or a field, on a node that
/// already has a live keymap or a live registered action, and for an unknown
/// `table`; `ERR_CONTRACT_MISMATCH` before `load`.
pub fn RuntimeHost::nb_rt_bind_keymap(
  self : RuntimeHost,
  scope : Int32,
  node_h : Int32,
  table : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(scope) is Some(sr) else { return ERR_STALE_HANDLE }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard self.scope_within(scope, self.table.owner(node_h)) else {
    return ERR_STALE_HANDLE
  }
  guard self.templates is Some(_) else { return ERR_CONTRACT_MISMATCH }
  guard table >= 0 && table < self.keymaps.length() else {
    return ERR_INVALID_ARG
  }
  guard !rec.is_text && rec.field is None else { return ERR_INVALID_ARG }
  // One `(scope, slot)` per node: a second keymap or a click action would
  // overwrite the reference the accepted keymap carries.
  guard !self.table.is_live(rec.action_h) else { return ERR_INVALID_ARG }
  let b = self.binding(node_h, rec.node)
  guard !(b.keymap is Some(k) && self.table.is_live(k.h)) else {
    return ERR_INVALID_ARG
  }
  let km = self.keymaps[table]
  let ids = km.bindings.map(_ => self.alloc_action_id())
  let h = self.adopt(sr, scope, ActionObj({ action_id: ids[0], }))
  if h <= 0 {
    return h
  }
  for i, entry in km.bindings {
    self.targets[ids[i]] = Chord(entry.1, h, node_h)
  }
  let pm = self.driver.primary_mod()
  b.keymap = Some({
    h,
    chords: km.bindings.map(entry => entry.0.chord(pm)),
    cmds: ids.map(id => id.reinterpret_as_uint()),
    token: 0,
  })
  b.keymap_on = false
  self.publish([b])
  h
}

///|
/// Makes a box a focus scope with `flags`: `1` trap, `2` restore, `4`
/// autofocus and `8` horizontal roving. Call it again to change them;
/// each change takes effect on the next frame, as the engine settles focus.
///
/// - Turning `autofocus` on focuses the first visible focusable inside.
/// - `trap` keeps Tab and keymap bubbling inside while it is set.
/// - Turning `restore` on remembers the focused node; turning it off again
///   while focus is inside the box (or lost) hands focus back to it. Freeing
///   the box does the same.
/// - `roving` groups descendant controls for Left/Right navigation.
///
/// The flags belong to `scope`, the latest caller's: disposing it clears
/// them, and disposing an earlier caller's scope does not. While the box is
/// hidden its flags read as `0`, so hiding it hands focus back and showing
/// it again focuses inside.
pub fn RuntimeHost::nb_rt_bind_focus_scope(
  self : RuntimeHost,
  scope : Int32,
  node_h : Int32,
  flags : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(scope) is Some(_) else { return ERR_STALE_HANDLE }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard self.scope_within(scope, self.table.owner(node_h)) else {
    return ERR_STALE_HANDLE
  }
  let bits = flags.reinterpret_as_uint()
  let mask = focus_scope_mask | focus_roving_horizontal
  guard (bits & mask.lnot()) == 0U else { return ERR_INVALID_ARG }
  guard !rec.is_text && rec.field is None else { return ERR_INVALID_ARG }
  let b = self.binding(node_h, rec.node)
  b.focus_owner = scope
  b.flags = bits
  self.publish([b])
  OK
}

///|
/// A focus scope whose `restore` went out in this publish, and where focus
/// was when it went in.
priv struct Closing {
  id : @engine.StableId
  target : @engine.StableId
}

///|
/// Writes what `batch` asks of its nodes into the scene, then hands focus
/// back for the restore scopes it closed. Every bind, visibility change and
/// disposal comes through here; nothing else writes a script keymap or focus
/// scope.
///
/// Two phases, so the outcome does not depend on the order of the batch: all
/// flags are in the scene before one restore target is chosen, and no trap
/// of a scope closing with the others can refuse it.
fn RuntimeHost::publish(self : RuntimeHost, batch : Array[NodeBinding]) -> Unit {
  let focus = self.driver.scene().focused_id()
  let closed : Array[Closing] = []
  for b in batch {
    self.publish_node(b, focus, closed)
  }
  self.hand_back(focus, closed)
}

///|
/// Writes one node's keymap and flags, as far as they differ from what is in
/// the scene: nothing while the node is hidden, and nothing whose owner
/// handle is gone.
///
/// Each time the chords go in they take a new token as the action slot, so
/// a hit queued against an earlier showing names a token that is gone.
///
/// The engine forgets a restore target when `scope_restore` is cleared on a
/// live node; only freeing the node restores. Script hides and shows rather
/// than unmounts, so the host keeps the target itself.
fn RuntimeHost::publish_node(
  self : RuntimeHost,
  b : NodeBinding,
  focus : @engine.StableId,
  closed : Array[Closing],
) -> Unit {
  let node = b.node
  guard node.is_alive() && node.scene().is_valid(node.id()) else { return }
  let scene = node.scene()
  let id = node.id()
  let hidden = self.driver.is_hidden(id)
  if b.keymap is Some(k) && !self.table.is_live(k.h) {
    b.keymap = None
    scene.set_keymap(id, [], []) |> ignore
    scene.set_action(id, -1, -1) |> ignore
    scene.mark_dirty(@engine.dirty_paint)
    b.keymap_on = false
  }
  let on = !hidden && b.keymap is Some(_)
  if on != b.keymap_on {
    match b.keymap {
      Some(k) if on => {
        self.keymap_tokens = if self.keymap_tokens == 0x7FFFFFFF {
          1
        } else {
          self.keymap_tokens + 1
        }
        k.token = self.keymap_tokens
        scene.set_action(id, tsx_command_scope, k.token) |> ignore
        scene.set_keymap(id, k.chords, k.cmds) |> ignore
      }
      _ => scene.set_keymap(id, [], []) |> ignore
    }
    scene.mark_dirty(@engine.dirty_paint)
    b.keymap_on = on
  }
  let flags = if hidden || !self.table.is_live(b.focus_owner) {
    0U
  } else {
    b.flags
  }
  let prev = b.published
  guard flags != prev else { return }
  let restore = @engine.scope_restore
  if (prev & restore) == 0U && (flags & restore) != 0U {
    b.restore_to = focus
  }
  b.published = flags
  // `set_focus_scope` raises only the engine's private keymap bit, so the
  // frame is owed explicitly: an autofocus intent settles only when the
  // frame sees `dirty_hit`.
  let scope_changed = scene.set_focus_scope(id, flags & focus_scope_mask)
  let group_changed = if ((flags ^ prev) & focus_roving_horizontal) != 0U {
    let mode = if (flags & focus_roving_horizontal) != 0U {
      @engine.focus_group_roving_h
    } else {
      @engine.focus_group_none
    }
    scene.set_focus_group(id, mode)
  } else {
    false
  }
  if scope_changed || group_changed {
    scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
  }
  if (prev & restore) != 0U && (flags & restore) == 0U {
    closed.push({ id, target: b.restore_to, })
    b.restore_to = @engine.StableId::invalid()
  }
}

///|
/// Hands focus back once for the restore scopes one publish closed, if focus
/// was inside one of them or lost.
///
/// The target is where focus was before the innermost of those scopes took
/// it. A target inside a scope that closed too is no place for focus, and
/// gives way to that scope's own target, so a stack of nested scopes closed
/// together hands focus back to where it was before the outermost opened.
fn RuntimeHost::hand_back(
  self : RuntimeHost,
  focus : @engine.StableId,
  closed : Array[Closing],
) -> Unit {
  guard !closed.is_empty() else { return }
  let scene = self.driver.scene()
  let within = (x : @engine.StableId, scope : @engine.StableId) => {
    let k = engine_packed(scope)
    scene.is_valid(x) && scene.ax_live_is_hidden(x, p => p == k)
  }
  let lost = !focus.is_present() || !scene.is_valid(focus)
  let held = closed.filter(c => lost || within(focus, c.id))
  // The innermost: inside the most others; with focus lost, ties go to the
  // lowest slot so the batch order never decides.
  let depth = (c : Closing) => held.filter(o => within(c.id, o.id)).length()
  let mut start : Closing? = None
  for c in held {
    match start {
      Some(s) if depth(s) > depth(c) ||
        (depth(s) == depth(c) && s.id.idx <= c.id.idx) => ()
      _ => start = Some(c)
    }
  }
  guard start is Some(s) else { return }
  let mut target = s.target
  for _ in 0..<closed.length() {
    match closed.search_by(o => within(target, o.id)) {
      Some(i) => target = closed[i].target
      None => break
    }
  }
  if target.is_present() &&
    scene.is_valid(target) &&
    !self.driver.is_hidden(target) {
    self.driver.push_ax_action_packed(2, engine_packed(target)) |> ignore
  }
}

///|
/// Republishes every binding after visibility changed or a scope went away,
/// and forgets the bindings of freed nodes.
fn RuntimeHost::publish_all(self : RuntimeHost) -> Unit {
  let live : Array[NodeBinding] = []
  let dead : Array[Int32] = []
  for node_h, b in self.bindings {
    if self.table.is_live(node_h) {
      live.push(b)
    } else {
      dead.push(node_h)
    }
  }
  for node_h in dead {
    self.bindings.remove(node_h)
  }
  self.publish(live)
}

///|
/// Whether keymap `h` on `node_h`, shown with `token`, still answers a hit:
/// alive, and its chords in the scene since that showing, so neither a
/// disposal nor a hide since the accepted frame lets a queued hit through,
/// and showing it again does not bring the hit back.
fn RuntimeHost::chord_live(
  self : RuntimeHost,
  h : Int32,
  node_h : Int32,
  token : Int32,
) -> Bool {
  self.table.is_live(h) &&
  (match self.bindings.get(node_h) {
    Some({ keymap: Some(k), keymap_on: true, .. }) =>
      k.h == h && k.token == token
    _ => false
  })
}
