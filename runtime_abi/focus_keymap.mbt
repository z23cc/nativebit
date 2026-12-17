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
#derive(Eq)
priv enum KeyBase {
  Printable(Char)
  Named(UInt32)
}

///|
#derive(Eq)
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
/// Per-node binding state, kept off `NodeRec` because only a few nodes carry
/// it. Keyed by the node handle; dropped with the handle.
priv struct NodeBinding {
  mut keymap_h : Int32
  mut has_action : Bool
  mut focus : @signal.Signal[UInt32]?
  /// The node that held focus when `restore` was switched on.
  mut restore_to : @engine.StableId
}

///|
let max_keymaps : Int32 = 256

///|
let max_bindings : Int32 = 64

///|
/// The action scope keymap owners are written with. Driver-registered click
/// actions use `0`.
let keymap_action_scope : Int32 = 1

///|
/// `scope_trap | scope_restore | scope_autofocus`.
let focus_flag_mask : Int32 = 7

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
    for prev in bindings {
      if prev.0 == spec {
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
fn RuntimeHost::binding(self : RuntimeHost, node_h : Int32) -> NodeBinding {
  match self.bindings.get(node_h) {
    Some(b) => b
    None => {
      let b : NodeBinding = {
        keymap_h: 0,
        has_action: false,
        focus: None,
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
/// its routes.
///
/// Refused with `ERR_INVALID_ARG` on a text node or a field, on a node that
/// already has a keymap or a registered action, and for an unknown `table`;
/// `ERR_CONTRACT_MISMATCH` before `load`.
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
  let b = self.binding(node_h)
  // One `(scope, slot)` per node: a second keymap or a click action would
  // overwrite the reference the accepted keymap carries.
  guard !b.has_action && !(b.keymap_h > 0 && self.table.is_live(b.keymap_h)) else {
    return ERR_INVALID_ARG
  }
  let km = self.keymaps[table]
  let ids = km.bindings.map(_ => self.alloc_action_id())
  let h = self.adopt(sr, scope, ActionObj({ action_id: ids[0], }))
  if h <= 0 {
    return h
  }
  for i, entry in km.bindings {
    self.targets[ids[i]] = Script(entry.1, h)
  }
  let pm = self.driver.primary_mod()
  let chords = km.bindings.map(entry => entry.0.chord(pm))
  let cmds = ids.map(id => id.reinterpret_as_uint())
  rec.node.bind_keymap(() => (chords, cmds), action=(keymap_action_scope, h))
  b.keymap_h = h
  // The binding effect lives on the node's scope; a narrower binding scope
  // takes the chords down with it.
  let node = rec.node
  sr.scope.on_cleanup(() => {
    if node.is_alive() {
      let scene = node.scene()
      if scene.set_keymap(node.id(), [], []) {
        scene.set_action(node.id(), -1, -1) |> ignore
        scene.mark_dirty(@engine.dirty_paint)
      }
    }
  })
  h
}

///|
/// Makes a box a focus scope with `flags`: `1` trap, `2` restore, `4`
/// autofocus (the engine's `scope_*` bits). Call it again to change them;
/// each change takes effect on the next frame, as the engine settles focus.
///
/// - Turning `autofocus` on focuses the first visible focusable inside.
/// - `trap` keeps Tab and keymap bubbling inside while it is set.
/// - Turning `restore` on remembers the focused node; turning it off again
///   while focus is inside the box (or lost) hands focus back to it. Freeing
///   the box does the same.
///
/// Bind the flags to the same state that shows the box: a trap on a hidden
/// box still captures focus. Disposing `scope` clears the flags.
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
  guard self.scope_rec(scope) is Some(sr) else { return ERR_STALE_HANDLE }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  let owner = self.table.owner(node_h)
  guard self.scope_within(scope, owner) else { return ERR_STALE_HANDLE }
  guard flags >= 0 && (flags & focus_flag_mask.lnot()) == 0 else {
    return ERR_INVALID_ARG
  }
  guard !rec.is_text && rec.field is None else { return ERR_INVALID_ARG }
  let b = self.binding(node_h)
  let node = rec.node
  let sig = match b.focus {
    Some(s) => s
    None => {
      let s = node.scope().signal(0U)
      node.bind_focus_scope(() => s.get())
      self.watch_restore(node, b, s)
      b.focus = Some(s)
      s
    }
  }
  set_focus_flags(node, b, sig, flags.reinterpret_as_uint())
  if scope != owner {
    sr.scope.on_cleanup(() => {
      if node.is_alive() {
        set_focus_flags(node, b, sig, 0U)
      }
    })
  }
  OK
}

///|
fn set_focus_flags(
  node : @signal.NodeHandle,
  b : NodeBinding,
  sig : @signal.Signal[UInt32],
  flags : UInt32,
) -> Unit {
  if (sig.peek() & @engine.scope_restore) == 0U &&
    (flags & @engine.scope_restore) != 0U {
    b.restore_to = node.scene().focused_id()
  }
  sig.set_if_changed(flags) |> ignore
}

///|
/// The engine forgets a restore target when `scope_restore` is cleared on a
/// live node; only freeing the node restores. Script hides and shows rather
/// than unmounts, so the host keeps the target itself and hands focus back
/// from an effect created after the flags effect: effects settle in creation
/// order, so the trap is already off when the focus moves.
fn RuntimeHost::watch_restore(
  self : RuntimeHost,
  node : @signal.NodeHandle,
  b : NodeBinding,
  sig : @signal.Signal[UInt32],
) -> Unit {
  let mut last = 0U
  node
  .scope()
  .effect(() => {
    let flags = sig.get()
    let lost = (last & @engine.scope_restore) != 0U &&
      (flags & @engine.scope_restore) == 0U
    last = flags
    guard lost else { return }
    let target = b.restore_to
    b.restore_to = @engine.StableId::invalid()
    let scene = node.scene()
    let focus = scene.focused_id()
    let scope_k = engine_packed(node.id())
    let inside = !focus.is_present() ||
      !scene.is_valid(focus) ||
      scene.ax_live_is_hidden(focus, p => p == scope_k)
    if inside && target.is_present() && scene.is_valid(target) {
      self.driver.push_ax_action_packed(2, engine_packed(target)) |> ignore
    }
  })
}
