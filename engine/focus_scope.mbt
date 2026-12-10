///|
/// Focus scope flags stored as pure integer bitmasks in `FrameArena` / `Scene` (R1/R2/R3).
pub let scope_trap : UInt32 = 1U

///|
pub let scope_restore : UInt32 = 2U

///|
pub let scope_autofocus : UInt32 = 4U

///|
pub let scope_dismissible : UInt32 = 8U

///|
/// Focus group (Roving Tabindex) modes packed into a single integer column.
pub let focus_group_none : UInt32 = 0U

///|
pub let focus_group_roving_h : UInt32 = 1U

///|
pub let focus_group_roving_v : UInt32 = 2U

///|
pub let focus_group_roving_both : UInt32 = 3U

///|
pub let chord_tag_none : UInt32 = 0U

///|
pub let chord_tag_char : UInt32 = 1U

///|
pub let chord_tag_key : UInt32 = 2U

///|
/// Two-level pure-integer keymap node published atomically with `accepted_actions` on `Accepted`
/// (`docs/phase2-batch2-spec.md` §2.2). Never relies on clip-culled `accepted_hits`.
#derive(Eq, Debug)
pub(all) struct AcceptedKeymapNode {
  id : StableId
  parent_entry : Int32
  action_scope : Int32
  action_slot : Int32
  scope_flags : UInt32
  bind_start : Int32
  bind_len : Int32
}

///|
/// Pure-integer outcome of L3 keymap bubbling (`docs/phase2-batch2-spec.md` §2.2).
#derive(Eq, Debug)
pub(all) enum KeymapMatch {
  NoMatch
  Command(StableId, Int32, Int32, UInt32)
  Dismiss(StableId, Int32, Int32)
}

///|
/// Function keys always classified under `chord_tag_key` regardless of `unmod_chars`.
fn is_function_keycode(kc : UInt32) -> Bool {
  match kc {
    36U
    | 48U
    | 51U
    | 53U
    | 76U
    | 96U
    | 97U
    | 98U
    | 99U
    | 100U
    | 101U
    | 103U
    | 109U
    | 111U
    | 115U
    | 116U
    | 117U
    | 118U
    | 119U
    | 120U
    | 121U
    | 122U
    | 123U
    | 124U
    | 125U
    | 126U => true
    _ => false
  }
}

///|
/// Single source of truth for key chord normalization across L2 clipboard and L3 keymap
/// (`docs/phase2-batch2-spec.md` §2.2).
/// Bit layout: bits 0..3 = `mods & 0xF`, bits 4..7 = tag (`0 NONE / 1 CHAR / 2 KEY`),
/// bits 8..31 = payload. Chord `0U` never matches.
pub fn normalize_chord(
  keycode : UInt32,
  mods : UInt32,
  unmod_chars : String,
) -> UInt32 {
  if keycode == key_code_synthetic_ime {
    return 0U
  }
  let m = mods & 0xFU
  if is_function_keycode(keycode) {
    let nk = if keycode == 76U { 36U } else { keycode }
    return m | (chord_tag_key << 4) | (nk << 8)
  }
  if unmod_chars.length() == 1 {
    let cu = unmod_chars.code_unit_at(0).to_uint()
    if cu >= 0x21U && cu <= 0x7EU {
      let lower = if cu >= 0x41U && cu <= 0x5AU { cu + 32U } else { cu }
      return m | (chord_tag_char << 4) | (lower << 8)
    }
  }
  m | (chord_tag_key << 4) | ((keycode & 0x00FFFFFFU) << 8)
}

///|
/// Construct a normalized printable-ASCII character key chord binding.
/// Returns `0U` for non-printable or non-ASCII characters.
pub fn chord_char(mods : UInt32, ch : Char) -> UInt32 {
  let cp = ch.to_int()
  if cp < 0x21 || cp > 0x7E {
    return 0U
  }
  let cu = cp.reinterpret_as_uint()
  let lower = if cu >= 0x41U && cu <= 0x5AU { cu + 32U } else { cu }
  (mods & 0xFU) | (chord_tag_char << 4) | (lower << 8)
}

///|
/// Construct a normalized keycode binding (rejects Tab `48U` and synthetic `0xFFFFFFFFU`).
pub fn chord_key(mods : UInt32, keycode : UInt32) -> UInt32 {
  if keycode == 48U || keycode == key_code_synthetic_ime {
    return 0U
  }
  let nk = if keycode == 76U { 36U } else { keycode & 0x00FFFFFFU }
  (mods & 0xFU) | (chord_tag_key << 4) | (nk << 8)
}

///|
/// Unified Cancel chord: strictly unmodified Esc (`KEY(53)`) or exact `meta + '.'` (`CHAR('.')`).
/// Never matches `Cmd+Shift+.` or `Shift+Esc`.
pub fn is_cancel_chord(chord : UInt32) -> Bool {
  let esc_chord = (chord_tag_key << 4) | (53U << 8)
  let cmd_dot_chord = mod_meta | (chord_tag_char << 4) | (46U << 8)
  chord == esc_chord || chord == cmd_dot_chord
}

///|
/// Attach pure-integer focus scope bitflags onto a node in `FrameArena`.
pub fn FrameArena::set_focus_scope(
  self : FrameArena,
  idx : Int32,
  flags : UInt32,
) -> Unit {
  if idx >= 0 && idx < self.focus_scope_flags.length() {
    self.focus_scope_flags[idx] = flags
  }
}

///|
/// Attach a Roving focus group mode onto a node in `FrameArena`.
pub fn FrameArena::set_focus_group(
  self : FrameArena,
  idx : Int32,
  mode : UInt32,
) -> Unit {
  if idx >= 0 && idx < self.focus_group_mode.length() {
    self.focus_group_mode[idx] = mode
  }
}

///|
/// Attach pre-normalized `(chord, command_id)` bindings onto a node in `FrameArena`.
/// Silently drops invalid `0U` chords and Tab (`48U`) bindings.
pub fn FrameArena::set_keymap_bindings(
  self : FrameArena,
  idx : Int32,
  bindings : Array[(UInt32, UInt32)],
) -> Unit {
  if idx < 0 || idx >= self.keymap_start.length() || bindings.is_empty() {
    return
  }
  let tab_base = (chord_tag_key << 4) | (48U << 8)
  let start = self.keymap_chords.length()
  let mut count = 0
  for pair in bindings {
    let (ch, cmd_id) = pair
    if ch == 0U || (ch & 0xFU.lnot()) == tab_base {
      continue
    }
    self.keymap_chords.push(ch)
    self.keymap_cmds.push(cmd_id)
    count = count + 1
  }
  if count > 0 {
    self.keymap_start[idx] = start
    self.keymap_len[idx] = count
  }
}

///|
priv struct AcceptedKeymapSnapshot {
  nodes : Array[AcceptedKeymapNode]
  chords : Array[UInt32]
  cmds : Array[UInt32]
  entry_of_slot : Array[Int32]
  gen_of_slot : Array[UInt32]
}

///|
/// Publish the full-tree two-level `accepted_keymap` snapshot (NO clip culling).
/// Called ONLY by `element::Runtime` immediately after `SubmitResult::Accepted`, keeping
/// `examples/web_preview`'s `wasm-gc` call graph 100% free of keymap code.
pub fn Scene::publish_accepted_keymap(self : Scene) -> Unit {
  let n_slots = self.slot_gen.length()
  let snap : AcceptedKeymapSnapshot = match self.accepted_keymap {
    Some(s) => {
      s.nodes.clear()
      s.chords.clear()
      s.cmds.clear()
      while s.entry_of_slot.length() < n_slots {
        s.entry_of_slot.push(-1)
        s.gen_of_slot.push(0U)
      }
      for i = 0; i < s.entry_of_slot.length(); i = i + 1 {
        s.entry_of_slot[i] = -1
        s.gen_of_slot[i] = 0U
      }
      s
    }
    None => {
      let s : AcceptedKeymapSnapshot = {
        nodes: [],
        chords: [],
        cmds: [],
        entry_of_slot: Array::make(n_slots, -1),
        gen_of_slot: Array::make(n_slots, 0U),
      }
      self.accepted_keymap = Some(s)
      s
    }
  }
  guard self.is_valid(self.root) else { return }
  self.publish_keymap_dfs(self.root.idx, -1, snap)
}

///|
fn Scene::publish_keymap_dfs(
  self : Scene,
  slot : Int32,
  parent_entry : Int32,
  snap : AcceptedKeymapSnapshot,
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let ei = snap.nodes.length()
  let is_disabled = (self.control_flags[slot] & ctrl_disabled) != 0U
  let b_start = snap.chords.length()
  if !is_disabled {
    let src_start = self.keymap_start[slot]
    let src_len = self.keymap_len[slot]
    if src_start >= 0 && src_len > 0 {
      for i = 0; i < src_len; i = i + 1 {
        let k = src_start + i
        if k >= 0 && k < self.keymap_chords.length() {
          snap.chords.push(self.keymap_chords[k])
          snap.cmds.push(self.keymap_cmds[k])
        }
      }
    }
  }
  let b_len = snap.chords.length() - b_start
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let eff_scope_flags = if is_disabled {
    self.focus_scope_flags[slot] & scope_dismissible.lnot()
  } else {
    self.focus_scope_flags[slot]
  }
  snap.nodes.push({
    id,
    parent_entry,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scope_flags: eff_scope_flags,
    bind_start: b_start,
    bind_len: b_len,
  })
  snap.entry_of_slot[slot] = ei
  snap.gen_of_slot[slot] = id.gen
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.publish_keymap_dfs(c, ei, snap)
    c = self.next_sibling[c]
  }
}

///|
fn acc_km_entry_for(snap : AcceptedKeymapSnapshot, id : StableId) -> Int32 {
  if !id.is_present() || id.idx < 0 || id.idx >= snap.entry_of_slot.length() {
    return -1
  }
  let ei = snap.entry_of_slot[id.idx]
  if ei >= 0 && ei < snap.nodes.length() && snap.gen_of_slot[id.idx] == id.gen {
    ei
  } else {
    -1
  }
}

///|
fn acc_km_is_inside(
  snap : AcceptedKeymapSnapshot,
  entry : Int32,
  ancestor_entry : Int32,
) -> Bool {
  let mut cur = entry
  let mut steps = 0
  let limit = snap.nodes.length()
  while cur >= 0 && cur < limit && steps < limit {
    if cur == ancestor_entry {
      return true
    }
    cur = snap.nodes[cur].parent_entry
    steps = steps + 1
  }
  false
}

///|
/// Resolve L3 keymap & Cancel/Dismiss bubbling against the frozen `accepted_keymap` snapshot,
/// cross-checked against live `Scene` validity, `ctrl_disabled`, and `focus_scope_flags`
/// (matching `Scene::apply_key` on `accepted_hits`) so unmounted/disabled nodes from earlier
/// same-frame events or `Retry` frames can never fire stale bindings or traps.
pub fn Scene::resolve_keymap_dispatch(
  self : Scene,
  chord : UInt32,
) -> KeymapMatch {
  let snap = match self.accepted_keymap {
    Some(s) => s
    None => return NoMatch
  }
  if chord == 0U || snap.nodes.is_empty() {
    return NoMatch
  }
  // Active Trap must exist in BOTH accepted snapshot and live Scene.
  let mut last_trap = -1
  for i = 0; i < snap.nodes.length(); i = i + 1 {
    let n = snap.nodes[i]
    if (n.scope_flags & scope_trap) != 0U &&
      self.is_valid(n.id) &&
      (self.focus_scope_flags[n.id.idx] & scope_trap) != 0U {
      last_trap = i
    }
  }
  // Resolve focused node entry in snapshot; if focused node was freshly mounted since last
  // Accepted frame, walk live parents to the nearest gen-matching ancestor in `snap`.
  let mut foc_entry = acc_km_entry_for(snap, self.focused_node)
  if foc_entry < 0 && self.is_valid(self.focused_node) {
    let mut cur_slot = self.parents[self.focused_node.idx]
    let mut walk = 0
    let max_walk = self.alive.length()
    while cur_slot >= 0 && cur_slot < max_walk && walk < max_walk {
      if self.alive[cur_slot] {
        let anc_id : StableId = { idx: cur_slot, gen: self.slot_gen[cur_slot], }
        let e = acc_km_entry_for(snap, anc_id)
        if e >= 0 {
          foc_entry = e
          break
        }
      }
      cur_slot = self.parents[cur_slot]
      walk = walk + 1
    }
  }
  let start_entry = if last_trap >= 0 {
    if foc_entry >= 0 && acc_km_is_inside(snap, foc_entry, last_trap) {
      foc_entry
    } else {
      last_trap
    }
  } else if foc_entry >= 0 {
    foc_entry
  } else {
    0
  }
  let cancel = is_cancel_chord(chord)
  let mut cur = start_entry
  let mut steps = 0
  let limit = snap.nodes.length()
  while cur >= 0 && cur < limit && steps < limit {
    let node = snap.nodes[cur]
    let live_ok = self.is_valid(node.id)
    let live_enabled = live_ok &&
      (self.control_flags[node.id.idx] & ctrl_disabled) == 0U
    if live_enabled {
      for bi = 0; bi < node.bind_len; bi = bi + 1 {
        let idx = node.bind_start + bi
        if snap.chords[idx] == chord {
          return Command(
            node.id,
            node.action_scope,
            node.action_slot,
            snap.cmds[idx],
          )
        }
      }
      if cancel &&
        (node.scope_flags & scope_dismissible) != 0U &&
        (self.focus_scope_flags[node.id.idx] & scope_dismissible) != 0U {
        return Dismiss(node.id, node.action_scope, node.action_slot)
      }
    }
    if live_ok &&
      (node.scope_flags & scope_trap) != 0U &&
      (self.focus_scope_flags[node.id.idx] & scope_trap) != 0U {
      break
    }
    cur = node.parent_entry
    steps = steps + 1
  }
  NoMatch
}

///|
/// Return the number of published `accepted_keymap` nodes (for tests/diagnostics).
pub fn Scene::accepted_keymap_node_count(self : Scene) -> Int32 {
  match self.accepted_keymap {
    Some(s) => s.nodes.length()
    None => 0
  }
}

///|
fn Scene::find_nearest_roving_group(self : Scene, slot : Int32) -> Int32 {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return -1
  }
  let mut cur = self.parents[slot]
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && steps < limit {
    if self.alive[cur] && self.focus_group_mode[cur] != focus_group_none {
      return cur
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  -1
}

///|
/// Record the current `focused_node` as the last focused member of its nearest Roving group.
pub fn Scene::record_roving_focus(self : Scene) -> Unit {
  if !self.is_valid(self.focused_node) {
    return
  }
  let g = self.find_nearest_roving_group(self.focused_node.idx)
  if g >= 0 {
    self.focus_group_last[g] = self.focused_node
  }
}

///|
fn Scene::find_last_trap_dfs(
  self : Scene,
  slot : Int32,
  best : Ref[Int32],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  if (self.focus_scope_flags[slot] & scope_trap) != 0U {
    best.val = slot
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.find_last_trap_dfs(c, best)
    c = self.next_sibling[c]
  }
}

///|
fn Scene::is_slot_in_subtree(
  self : Scene,
  slot : Int32,
  ancestor : Int32,
) -> Bool {
  if slot < 0 || ancestor < 0 {
    return false
  }
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && steps < limit {
    if cur == ancestor {
      return true
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
fn Scene::find_active_trap_slot(self : Scene) -> Int32 {
  if !self.is_valid(self.root) {
    return -1
  }
  let last_trap : Ref[Int32] = Ref(-1)
  self.find_last_trap_dfs(self.root.idx, last_trap)
  last_trap.val
}

///|
fn Scene::collect_visible_focusables_in_subtree(
  self : Scene,
  sub_root : Int32,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Array[Int32] {
  let out : Array[Int32] = []
  if !self.is_valid(self.root) || sub_root < 0 || !self.alive[sub_root] {
    return out
  }
  let all_vis : Array[Int32] = []
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  let clip_opt : @nb.Rect? = if vp.w > 0.0 && vp.h > 0.0 {
    Some(vp)
  } else {
    None
  }
  self.collect_focusable_slots(self.root.idx, 0.0, 0.0, clip_opt, all_vis)
  for s in all_vis {
    if self.is_slot_in_subtree(s, sub_root) {
      out.push(s)
    }
  }
  out
}

///|
fn contains_i32(arr : Array[Int32], v : Int32) -> Bool {
  for x in arr {
    if x == v {
      return true
    }
  }
  false
}

///|
/// L4 Tab / Shift+Tab honoring active `scope_trap` boundaries and collapsing each Roving
/// `focus_group` to a single Tab stop (`docs/phase2-batch2-spec.md` §2.2).
pub fn Scene::apply_tab_in_scope(
  self : Scene,
  backwards : Bool,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Bool {
  if !self.is_valid(self.root) {
    return false
  }
  let trap_slot = self.find_active_trap_slot()
  let sub_root = if trap_slot >= 0 { trap_slot } else { self.root.idx }
  let raw = self.collect_visible_focusables_in_subtree(
    sub_root, viewport_w_pt, viewport_h_pt,
  )
  // Collapse each Roving group to 1 Tab stop: currently focused member > focus_group_last > first member
  let order : Array[Int32] = []
  let seen_groups : Array[Int32] = []
  for s in raw {
    let g = self.find_nearest_roving_group(s)
    if g < 0 || !self.is_slot_in_subtree(g, sub_root) {
      order.push(s)
    } else if !contains_i32(seen_groups, g) {
      seen_groups.push(g)
      let mut chosen = s
      if self.is_valid(self.focused_node) &&
        self.find_nearest_roving_group(self.focused_node.idx) == g &&
        contains_i32(raw, self.focused_node.idx) {
        chosen = self.focused_node.idx
      } else {
        let last_id = self.focus_group_last[g]
        if self.is_valid(last_id) &&
          self.find_nearest_roving_group(last_id.idx) == g &&
          contains_i32(raw, last_id.idx) {
          chosen = last_id.idx
        }
      }
      order.push(chosen)
    }
  }
  if order.is_empty() {
    if trap_slot >= 0 {
      // Trap with no focusables consumes Tab without clearing or escaping focus
      return true
    }
    let _ = self.set_focused(StableId::invalid(), false)
    return true
  }
  let mut cur_pos = -1
  if self.is_valid(self.focused_node) {
    for i = 0; i < order.length(); i = i + 1 {
      if order[i] == self.focused_node.idx {
        cur_pos = i
        break
      }
    }
  }
  let next_pos = if cur_pos < 0 {
    if backwards {
      order.length() - 1
    } else {
      0
    }
  } else if backwards {
    (cur_pos + order.length() - 1) % order.length()
  } else {
    (cur_pos + 1) % order.length()
  }
  let target_slot = order[next_pos]
  let target_id : StableId = {
    idx: target_slot,
    gen: self.slot_gen[target_slot],
  }
  let _ = self.set_focused(target_id, true)
  self.record_roving_focus()
  true
}

///|
/// L2.5 Roving focus-group arrow / Home / End navigation (nearest enclosing Roving group only).
pub fn Scene::apply_roving_arrow(
  self : Scene,
  keycode : UInt32,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Bool {
  if !self.is_valid(self.focused_node) {
    return false
  }
  let g = self.find_nearest_roving_group(self.focused_node.idx)
  if g < 0 {
    return false
  }
  let mode = self.focus_group_mode[g]
  let delta = match keycode {
    123U =>
      if mode == focus_group_roving_h || mode == focus_group_roving_both {
        -1
      } else {
        0
      }
    124U =>
      if mode == focus_group_roving_h || mode == focus_group_roving_both {
        1
      } else {
        0
      }
    126U =>
      if mode == focus_group_roving_v || mode == focus_group_roving_both {
        -1
      } else {
        0
      }
    125U =>
      if mode == focus_group_roving_v || mode == focus_group_roving_both {
        1
      } else {
        0
      }
    115U => -2 // Home
    119U => 2 // End
    _ => 0
  }
  if delta == 0 {
    return false
  }
  let raw = self.collect_visible_focusables_in_subtree(
    g, viewport_w_pt, viewport_h_pt,
  )
  let members : Array[Int32] = []
  for s in raw {
    if self.find_nearest_roving_group(s) == g {
      members.push(s)
    }
  }
  if members.is_empty() {
    return false
  }
  let mut cur_pos = 0
  for i = 0; i < members.length(); i = i + 1 {
    if members[i] == self.focused_node.idx {
      cur_pos = i
      break
    }
  }
  let next_pos = if delta == -2 {
    0
  } else if delta == 2 {
    members.length() - 1
  } else if delta < 0 {
    (cur_pos + members.length() - 1) % members.length()
  } else {
    (cur_pos + 1) % members.length()
  }
  let target_slot = members[next_pos]
  let target_id : StableId = {
    idx: target_slot,
    gen: self.slot_gen[target_slot],
  }
  let _ = self.set_focused(target_id, true)
  self.focus_group_last[g] = target_id
  true
}

///|
/// Settle deferred `scope_autofocus` / `scope_restore` / `scope_trap` intents AFTER layout
/// and BEFORE encode (`docs/phase2-batch2-spec.md` §2.2).
/// Returns `true` if `focused_node` changed (caller must synchronize IME owner).
pub fn Scene::settle_focus_scopes(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Bool {
  let prev_focus = self.focused_node
  let prev_vis = self.focus_visible
  let auto_list = self.pending_autofocus_scopes.copy()
  let restore_list = self.pending_restore_targets.copy()
  self.pending_autofocus_scopes.clear()
  self.pending_restore_targets.clear()

  // 1. AutoFocus takes priority over Restore (newest/innermost mounted scope wins)
  let mut settled = false
  for i = auto_list.length() - 1; i >= 0; i = i - 1 {
    let sc_id = auto_list[i]
    if !self.is_valid(sc_id) ||
      (self.focus_scope_flags[sc_id.idx] & scope_autofocus) == 0U {
      continue
    }
    let vis = self.collect_visible_focusables_in_subtree(
      sc_id.idx,
      viewport_w_pt,
      viewport_h_pt,
    )
    if !vis.is_empty() {
      let target : StableId = { idx: vis[0], gen: self.slot_gen[vis[0]], }
      let _ = self.set_focused(target, prev_vis)
      self.record_roving_focus()
      settled = true
      break
    }
  }

  // 2. Restore on scope unmount when AutoFocus did not move focus and focus was lost
  if !settled && !restore_list.is_empty() && !self.is_valid(self.focused_node) {
    let trap_slot = self.find_active_trap_slot()
    let sub_root = if trap_slot >= 0 { trap_slot } else { self.root.idx }
    let vis_allowed = self.collect_visible_focusables_in_subtree(
      sub_root, viewport_w_pt, viewport_h_pt,
    )
    for i = restore_list.length() - 1; i >= 0; i = i - 1 {
      let target = restore_list[i]
      if !self.is_valid(target) {
        continue
      }
      if !contains_i32(vis_allowed, target.idx) {
        continue
      }
      let _ = self.set_focused(target, prev_vis)
      self.record_roving_focus()
      settled = true
      break
    }
  }

  // 3. Enforce active Trap invariant: focus may not stay outside an active Trap
  let trap_slot = self.find_active_trap_slot()
  if trap_slot >= 0 &&
    self.is_valid(self.focused_node) &&
    !self.is_slot_in_subtree(self.focused_node.idx, trap_slot) {
    let vis = self.collect_visible_focusables_in_subtree(
      trap_slot, viewport_w_pt, viewport_h_pt,
    )
    if !vis.is_empty() {
      let target : StableId = { idx: vis[0], gen: self.slot_gen[vis[0]], }
      let _ = self.set_focused(target, prev_vis)
      self.record_roving_focus()
    } else {
      let _ = self.set_focused(StableId::invalid(), false)
    }
  }

  self.focused_node != prev_focus
}
