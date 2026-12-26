///|
/// Focus scope flags stored as pure integer bitmasks in lazy cold tables (R1/R2/R3).
pub let scope_trap : UInt32 = 1U

///|
pub let scope_restore : UInt32 = 2U

///|
pub let scope_autofocus : UInt32 = 4U

///|
pub let scope_dismissible : UInt32 = 8U

///|
/// Tab neither enters the scope nor leaves it. Focus gets in and out by a press, a key of the app or
/// assistive technology, and keys bubble through it, unlike `scope_trap`. A trap inside it holds Tab
/// only once focus is in there: from outside of the scope Tab then does nothing.
pub let scope_apart : UInt32 = 16U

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
/// Lazy per-frame cold metadata on `FrameArena` (never allocated by `examples/web_preview`).
priv struct ArenaColdData {
  focus_scope_flags : Map[Int32, UInt32]
  focus_group_mode : Map[Int32, UInt32]
  keymap_start : Map[Int32, Int32]
  keymap_len : Map[Int32, Int32]
  keymap_chords : Array[UInt32]
  keymap_cmds : Array[UInt32]
  mut is_layer_stack_root : Bool
  overlay_meta : Map[Int32, ArenaOverlayMeta]
  // P2.10 cold transform & spring declarations (0 bytes in web_preview.wasm).
  mut spring_data : ArenaSpringData?
  // P2.11 cold icon declarations (reuses existing Map[Int32, UInt32] for tint; 0 bytes in web_preview.wasm).
  icon_tints : Map[Int32, UInt32]
  mut icon_sources : Map[Int32, IconSource]?
  // P3.4 cold offscreen surface declarations (0 bytes in web_preview.wasm).
  mut surface_specs : Map[Int32, SurfaceSpec]?
}

///|
fn ArenaColdData::new() -> ArenaColdData {
  {
    focus_scope_flags: Map([]),
    focus_group_mode: Map([]),
    keymap_start: Map([]),
    keymap_len: Map([]),
    keymap_chords: [],
    keymap_cmds: [],
    is_layer_stack_root: false,
    overlay_meta: Map([]),
    spring_data: None,
    icon_tints: Map([]),
    icon_sources: None,
    surface_specs: None,
  }
}

///|
fn FrameArena::ensure_cold(self : FrameArena) -> ArenaColdData {
  match self.cold {
    Some(c) => c
    None => {
      let c = ArenaColdData::new()
      self.cold = Some(c)
      c
    }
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
/// Lazy cold state on `Scene` (focus scopes, keymaps, O(1) key index).
/// Completely absent from `web_preview`'s `wasm-gc` call graph.
priv struct SceneColdState {
  // Keyed by full StableId packed into UInt64 `(gen << 32) | idx` so slot reuse can never alias.
  focus_scope_flags : Map[UInt64, UInt32]
  focus_group_mode : Map[UInt64, UInt32]
  focus_group_last : Map[UInt64, StableId]
  restore_scopes : Array[(StableId, StableId)]
  // Slot-owned keymap bindings keyed by packed `StableId`, so a single node's bindings are
  // written or dropped in O(1) instead of rewriting one flat per-frame array. Flattened into
  // contiguous arrays only when `publish_accepted_keymap` builds its snapshot.
  keymaps : Map[UInt64, (Array[UInt32], Array[UInt32])]
  pending_autofocus_scopes : Array[StableId]
  mut pending_focus : StableId
  mut last_focus : StableId
  mut tab_anchor : Array[AcceptedKeymapNode]?
  /// What `settle_focus_scopes` last left focused, and whether a scope may have changed since.
  mut settled_focus : StableId
  mut scopes_moved : Bool
  mut hidden_focus : Map[UInt64, Bool]?
  pending_restore_targets : Array[StableId]
  // Focus restore chain captured by `begin_layer_handoff` before a layer commit releases
  // anything: the focused node, then each saved target its enclosing layers would restore to.
  handoff_chain : Array[StableId]
  mut accepted_keymap : AcceptedKeymapSnapshot?
  // Duplicate-safe incremental key index: `key_primary` holds the single live slot for a
  // key, or `-2` when several live nodes share it; `key_dups` then lists every one of them,
  // so removing all but one restores that node's unique lookup and decrements `dup_key_count`.
  key_primary : Map[UInt64, Int32]
  key_dups : Map[UInt64, Array[Int32]]
  mut dup_key_count : Int32
  // P2.8: Ordered Overlay stack state (strictly zero bytes in web_preview.wasm).
  mut has_layer_stack : Bool
  /// `Scene::finish_stack_layout`, once a stack was declared. Scenes without one link none of it.
  mut stack_layout : ((Scene, Float, Float) -> Unit)?
  layers : Array[LiveLayerEntry]
  // Set when a node owning a layer entry was released outside `sync_overlay_after_reconcile`,
  // so `inert_floor` is recomputed lazily instead of on every ordinary change.
  mut layers_dirty : Bool
  mut inert_floor : Int32
  mut accepted_layers : Array[AcceptedLayerEntry]
  mut accepted_inert_floor : Int32
  /// `Scene::layer_root_at`, once a frame with layers was accepted.
  mut wheel_root : ((Scene, Float, Float) -> Int32)?
  overlays : OverlayState
  // P2.10 closed-form springs, presentation transforms, hover latch & exact-once exit tracking.
  mut springs : SpringState?
  /// How the frame encoded last or next turns nodes, and how the accepted one did.
  mut turns : FrameTurns
  mut accepted_turns : FrameTurns
  /// `Scene::accept_presented` and `Scene::stage_presented`, once an encoder with transforms ran.
  mut accept_presented : ((Scene, Float, Float) -> Unit)?
  mut stage_presented : ((Scene, Float, Float) -> StagedFrame)?
  // P2.11 negotiated ext state: icons, single-producer rounded clip scissors/chains, value-copied capture/latch.
  mut ext : SceneExtState?
  // P3.3b variable-height VirtualList mounted-row indexed heights (keyed by packed StableId) for audit_scene_ext.
  var_vl_indexed_heights : Map[UInt64, Array[Float]]
  mut content_cap : (Float, Float)?
  mut content_size : (Float, Float)?
}

///|
fn SceneColdState::new() -> SceneColdState {
  {
    focus_scope_flags: Map([]),
    focus_group_mode: Map([]),
    focus_group_last: Map([]),
    restore_scopes: [],
    keymaps: Map([]),
    pending_autofocus_scopes: [],
    pending_focus: StableId::invalid(),
    last_focus: StableId::invalid(),
    tab_anchor: None,
    settled_focus: StableId::invalid(),
    scopes_moved: true,
    hidden_focus: None,
    pending_restore_targets: [],
    handoff_chain: [],
    accepted_keymap: None,
    key_primary: Map([]),
    key_dups: Map([]),
    dup_key_count: 0,
    has_layer_stack: false,
    stack_layout: None,
    layers: [],
    layers_dirty: false,
    inert_floor: 0,
    accepted_layers: [],
    accepted_inert_floor: 0,
    wheel_root: None,
    overlays: overlay_state(),
    springs: None,
    turns: no_turns,
    accepted_turns: no_turns,
    accept_presented: None,
    stage_presented: None,
    ext: None,
    var_vl_indexed_heights: Map([]),
    content_cap: None,
    content_size: None,
  }
}

///|
fn Scene::ensure_cold(self : Scene) -> SceneColdState {
  match self.cold {
    Some(c) => c
    None => {
      let c = SceneColdState::new()
      self.cold = Some(c)
      c
    }
  }
}

///|
fn pack_stable_id(id : StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
}

///|
fn Scene::slot_pack(self : Scene, slot : Int32) -> UInt64 {
  (self.slot_gen[slot].to_uint64() << 32) |
  slot.reinterpret_as_uint().to_uint64()
}

///|
/// Whether `id` is a live focus trap, the scope a keyboard walk must not leave.
pub fn Scene::is_focus_trap(self : Scene, id : StableId) -> Bool {
  self.is_valid(id) && (self.cold_scope_flags(id.idx) & scope_trap) != 0U
}

///|
/// The live focus trap a keyboard walk starts from when focus is not inside it: the last
/// interactive trap in tree order, or `invalid` when none is active.
pub fn Scene::active_focus_trap(self : Scene) -> StableId {
  let slot = self.find_active_trap_slot()
  if slot < 0 {
    StableId::invalid()
  } else {
    { idx: slot, gen: self.slot_gen[slot], }
  }
}

///|
fn Scene::cold_scope_flags(self : Scene, slot : Int32) -> UInt32 {
  match self.cold {
    Some(c) =>
      if slot >= 0 && slot < self.alive.length() && self.alive[slot] {
        match c.focus_scope_flags.get(self.slot_pack(slot)) {
          Some(f) => f
          None => 0U
        }
      } else {
        0U
      }
    None => 0U
  }
}

///|
fn Scene::cold_group_mode(self : Scene, slot : Int32) -> UInt32 {
  match self.cold {
    Some(c) =>
      if slot >= 0 && slot < self.alive.length() && self.alive[slot] {
        match c.focus_group_mode.get(self.slot_pack(slot)) {
          Some(m) => m
          None => focus_group_none
        }
      } else {
        focus_group_none
      }
    None => focus_group_none
  }
}

///|
/// Function keys always classified under `chord_tag_key` regardless of `unmod_chars`.
fn is_function_keycode(kc : UInt32) -> Bool {
  kc == vk_return ||
  kc == vk_tab ||
  kc == vk_backspace ||
  kc == vk_escape ||
  kc == vk_keypad_enter ||
  (kc >= vk_f5 && kc <= vk_f9) ||
  kc == vk_f11 ||
  kc == vk_f10 ||
  kc == vk_f12 ||
  (kc >= vk_home && kc <= vk_up)
}

///|
/// US printable fallback for letter and digit positions, or zero.
pub fn latin_chord(keycode : UInt32, mods : UInt32) -> UInt32 {
  if keycode < 48U {
    let base = LATIN[keycode.reinterpret_as_int()]
    if base != 45 {
      return (mods & 0xFU) | (chord_tag_char << 4) | (base.to_uint() << 8)
    }
  }
  0U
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
  if unmod_chars.length() == 1 && !is_function_keycode(keycode) {
    let cu = unmod_chars.code_unit_at(0).to_uint()
    let c = if cu > 127U { latin_chord(keycode, m) } else { ascii_chord(m, cu) }
    if c != 0U {
      return c
    }
  }
  let nk = if keycode == vk_keypad_enter {
    vk_return
  } else {
    keycode & 0x00FFFFFFU
  }
  m | (chord_tag_key << 4) | (nk << 8)
}

///|
/// Construct a normalized printable-ASCII character key chord binding.
/// Returns `0U` for non-printable or non-ASCII characters.
pub fn chord_char(mods : UInt32, ch : Char) -> UInt32 {
  ascii_chord(mods, ch.to_int().reinterpret_as_uint())
}

///|
fn ascii_chord(mods : UInt32, cu : UInt32) -> UInt32 {
  if cu < 0x21U || cu > 0x7EU {
    return 0U
  }
  let lower = if cu >= 0x41U && cu <= 0x5AU { cu + 32U } else { cu }
  (mods & 0xFU) | (chord_tag_char << 4) | (lower << 8)
}

///|
/// Construct a normalized keycode binding (rejects Tab `vk_tab` and synthetic `0xFFFFFFFFU`).
pub fn chord_key(mods : UInt32, keycode : UInt32) -> UInt32 {
  if keycode == vk_tab || keycode == key_code_synthetic_ime {
    return 0U
  }
  let nk = if keycode == vk_keypad_enter {
    vk_return
  } else {
    keycode & 0x00FFFFFFU
  }
  (mods & 0xFU) | (chord_tag_key << 4) | (nk << 8)
}

///|
/// Unified Cancel chord: strictly unmodified Esc (`vk_escape`) or exact `meta + '.'` (`CHAR('.')`).
/// Never matches `Cmd+Shift+.` or `Shift+Esc`.
pub fn is_cancel_chord(chord : UInt32) -> Bool {
  let esc_chord = (chord_tag_key << 4) | (vk_escape << 8)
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
  if idx >= 0 && idx < self.kinds.length() && flags != 0U {
    let cold = self.ensure_cold()
    cold.focus_scope_flags[idx] = flags
  }
}

///|
/// Attach a Roving focus group mode onto a node in `FrameArena`.
pub fn FrameArena::set_focus_group(
  self : FrameArena,
  idx : Int32,
  mode : UInt32,
) -> Unit {
  if idx >= 0 && idx < self.kinds.length() && mode != focus_group_none {
    let cold = self.ensure_cold()
    cold.focus_group_mode[idx] = mode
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
  if idx < 0 || idx >= self.kinds.length() || bindings.is_empty() {
    return
  }
  let tab_base = (chord_tag_key << 4) | (vk_tab << 8)
  let cold = self.ensure_cold()
  let start = cold.keymap_chords.length()
  let mut count = 0
  for pair in bindings {
    let (ch, cmd_id) = pair
    if ch == 0U || (ch & 0xFU.lnot()) == tab_base {
      continue
    }
    cold.keymap_chords.push(ch)
    cold.keymap_cmds.push(cmd_id)
    count = count + 1
  }
  if count > 0 {
    cold.keymap_start[idx] = start
    cold.keymap_len[idx] = count
  }
}

///|
fn Scene::sync_cold_walk(
  self : Scene,
  arena : FrameArena,
  acold_opt : ArenaColdData?,
  scold : SceneColdState,
  prev_flags_map : Map[UInt64, UInt32],
  prev_focus : StableId,
  arena_idx : Int32,
  slot : Int32,
) -> Unit {
  if arena_idx < 0 ||
    slot < 0 ||
    slot >= self.alive.length() ||
    !self.alive[slot] {
    return
  }
  cold_key_add(scold, self.keys[slot], slot)
  let cur_id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(cur_id)
  match acold_opt {
    Some(ac) => {
      let prev_f = match prev_flags_map.get(pk) {
        Some(f) => f
        None => 0U
      }
      match ac.focus_scope_flags.get(arena_idx) {
        Some(nf) if nf != 0U => {
          scold.focus_scope_flags[pk] = nf
          if (prev_f & scope_autofocus) == 0U && (nf & scope_autofocus) != 0U {
            scold.pending_autofocus_scopes.push(cur_id)
          }
          if (prev_f & scope_restore) == 0U && (nf & scope_restore) != 0U {
            scold.restore_scopes.push((cur_id, prev_focus))
          }
        }
        _ => ()
      }
      match ac.focus_group_mode.get(arena_idx) {
        Some(m) if m != focus_group_none => scold.focus_group_mode[pk] = m
        _ => ()
      }
      match (ac.keymap_start.get(arena_idx), ac.keymap_len.get(arena_idx)) {
        (Some(st), Some(ln)) if st >= 0 && ln > 0 => {
          let chords : Array[UInt32] = Array(capacity=ln)
          let cmds : Array[UInt32] = Array(capacity=ln)
          for i = 0; i < ln; i = i + 1 {
            let k = st + i
            if k >= 0 && k < ac.keymap_chords.length() {
              chords.push(ac.keymap_chords[k])
              cmds.push(ac.keymap_cmds[k])
            }
          }
          if !chords.is_empty() {
            scold.keymaps[pk] = (chords, cmds)
          }
        }
        _ => ()
      }
    }
    None => ()
  }
  let mut ac = arena.first_child[arena_idx]
  let mut sc = self.first_child[slot]
  while ac >= 0 && sc >= 0 {
    self.sync_cold_walk(
      arena, acold_opt, scold, prev_flags_map, prev_focus, ac, sc,
    )
    ac = arena.next_sibling[ac]
    sc = self.next_sibling[sc]
  }
}

///|
/// Synchronize cold focus-scope / roving / keymap / key-index metadata immediately AFTER
/// `Scene::reconcile(arena)`. Called ONLY by `element::Runtime` (and P2.7/P2.8 tests),
/// keeping hot `FrameArena`/`Scene` paths 100% free of cold tables for `<100KB wasm-gc`.
pub fn Scene::sync_cold_after_reconcile(
  self : Scene,
  arena : FrameArena,
  prev_focus : StableId,
) -> Unit {
  let scold = self.ensure_cold()
  let prev_flags_map : Map[UInt64, UInt32] = Map([])
  for pk, f in scold.focus_scope_flags {
    prev_flags_map[pk] = f
  }
  scold.focus_scope_flags.clear()
  scold.focus_group_mode.clear()
  scold.keymaps.clear()
  self.keymap_dirty = true
  scold.key_primary.clear()
  scold.key_dups.clear()
  scold.dup_key_count = 0
  // This walk rebuilds the index from the arena itself, so it is the authority `reconcile`
  // deferred to; no lazy rebuild is owed afterwards.
  self.cold_index_valid = true
  if arena.root >= 0 && self.is_valid(self.root) {
    self.sync_cold_walk(
      arena,
      arena.cold,
      scold,
      prev_flags_map,
      prev_focus,
      arena.root,
      self.root.idx,
    )
  }

  // Synchronize P2.8 ordered overlay stack layers, inert_floor & Open->Exiting transitions
  // BEFORE pruning restore_scopes so Open->Exiting layers transfer their saved focus target
  // into pending_restore_targets immediately.
  self.sync_overlay_after_reconcile(arena, scold)

  // Detect unmounted `scope_restore` scopes and enqueue their saved focus targets.
  let kept_restore : Array[(StableId, StableId)] = []
  for pair in scold.restore_scopes {
    let (scope_id, saved_target) = pair
    if self.is_valid(scope_id) {
      let cur_f = self.cold_scope_flags(scope_id.idx)
      if (cur_f & scope_restore) != 0U {
        kept_restore.push(pair)
      }
    } else if saved_target.is_present() {
      scold.pending_restore_targets.push(saved_target)
    }
  }
  scold.restore_scopes.clear()
  for pair in kept_restore {
    scold.restore_scopes.push(pair)
  }
  self.finish_layer_handoff(scold)

  // Prune dead roving focus-group memories so stale StableIds never accumulate.
  let dead_groups : Array[UInt64] = []
  for gk, last_id in scold.focus_group_last {
    if !scold.focus_group_mode.contains(gk) || !self.is_valid(last_id) {
      dead_groups.push(gk)
    }
  }
  for gk in dead_groups {
    scold.focus_group_last.remove(gk)
  }
  self.prune_var_vl_indexed_heights()
}

///|
/// O(1) unique key lookup built by `sync_cold_after_reconcile`; returns `StableId::invalid()`
/// for missing or duplicate non-zero keys. Falls back to `find_by_key` when cold index was
/// not synchronized.
pub fn Scene::find_unique_by_key(self : Scene, key : UInt64) -> StableId {
  if key == 0UL {
    return StableId::invalid()
  }
  match self.cold_key_index() {
    Some(c) =>
      match c.key_primary.get(key) {
        // `keys[slot] == key` keeps a wrong node unreachable even if some future path forgets
        // to invalidate the index: a mismatch can only mean the entry is stale.
        Some(slot) if slot >= 0 &&
          slot < self.alive.length() &&
          self.alive[slot] &&
          self.keys[slot] == key => { idx: slot, gen: self.slot_gen[slot], }
        _ => StableId::invalid()
      }
    None => self.find_by_key(key)
  }
}

///|
/// Return `true` iff `key` appeared more than once in the live tree on the last `sync_cold_after_reconcile`.
pub fn Scene::is_key_duplicated(self : Scene, key : UInt64) -> Bool {
  if key == 0UL {
    return false
  }
  match self.cold_key_index() {
    Some(c) => c.key_primary.get(key) == Some(-2)
    None => false
  }
}

///|
/// Return the number of distinct duplicated non-zero keys observed in the live tree.
pub fn Scene::duplicate_key_count(self : Scene) -> Int32 {
  match self.cold_key_index() {
    Some(c) => c.dup_key_count
    None => 0
  }
}

///|
/// Publish the full-tree two-level `accepted_keymap` snapshot (NO clip culling).
/// Called ONLY by `element::Runtime` immediately after `SubmitResult::Accepted`, keeping
/// `examples/web_preview`'s `wasm-gc` call graph 100% free of keymap code.
pub fn Scene::publish_accepted_keymap(self : Scene) -> Unit {
  if self.next_keymap() is Some(keymap) {
    self.install_keymap(keymap)
  }
}

///|
fn Scene::install_keymap(self : Scene, keymap : AcceptedKeymapSnapshot) -> Unit {
  let scold = self.ensure_cold()
  self.accepted_keymap_rebuilds = self.accepted_keymap_rebuilds + 1U
  // A lost focus keeps the last published document order that had it until the next Tab. The frame
  // still has one that was lost while the window took it.
  if !self.focused_node.is_present() &&
    scold.last_focus.is_present() &&
    acc_km_entry_for(keymap, scold.last_focus) < 0 &&
    scold.tab_anchor is None &&
    scold.accepted_keymap is Some(old) {
    scold.tab_anchor = Some(old.nodes)
  }
  scold.accepted_keymap = Some(keymap)
}

///|
/// The keymap of the scene now, `None` where the accepted one still says the same. Takes away the mark
/// that it changed.
fn Scene::next_keymap(self : Scene) -> AcceptedKeymapSnapshot? {
  let scold = self.ensure_cold()
  // ADR-2: flatten only when something the snapshot captures actually moved. A pure paint
  // or shape-preserving text frame republishes nothing.
  if !self.keymap_dirty && scold.accepted_keymap is Some(_) {
    return None
  }
  self.keymap_dirty = false
  // The mark is gone, but the change may be younger than the last look for a focus trap.
  scold.scopes_moved = true
  let n_slots = self.slot_gen.length()
  let snap : AcceptedKeymapSnapshot = {
    nodes: [],
    chords: [],
    cmds: [],
    entry_of_slot: Array::make(n_slots, -1),
    gen_of_slot: Array::make(n_slots, 0U),
  }
  guard self.is_valid(self.root) else { return Some(snap) }
  if scold.has_layer_stack {
    // Publish stack root shell and ONLY interactive layers (`li >= inert_floor && !exiting`)
    // so lower modal-inerted layers and exiting layers never leak into L3 keymap bubbling.
    let root_id = self.root
    snap.nodes.push({
      id: root_id,
      parent_entry: -1,
      action_scope: -1,
      action_slot: -1,
      scope_flags: 0U,
      bind_start: 0,
      bind_len: 0,
    })
    snap.entry_of_slot[root_id.idx] = 0
    snap.gen_of_slot[root_id.idx] = root_id.gen
    for li = 0; li < scold.layers.length(); li = li + 1 {
      let layer = scold.layers[li]
      if li >= scold.inert_floor &&
        (layer.flags & layer_flag_exiting) == 0U &&
        self.is_valid(layer.id) {
        self.publish_keymap_dfs(layer.id.idx, 0, scold, snap)
      }
    }
  } else {
    self.publish_keymap_dfs(self.root.idx, -1, scold, snap)
  }
  Some(snap)
}

///|
fn Scene::publish_keymap_dfs(
  self : Scene,
  slot : Int32,
  parent_entry : Int32,
  scold : SceneColdState,
  snap : AcceptedKeymapSnapshot,
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let ei = snap.nodes.length()
  let is_disabled = (self.control_flags[slot] & ctrl_disabled) != 0U
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  let b_start = snap.chords.length()
  if !is_disabled {
    match scold.keymaps.get(pk) {
      Some((chords, cmds)) =>
        for i = 0; i < chords.length(); i = i + 1 {
          snap.chords.push(chords[i])
          snap.cmds.push(cmds[i])
        }
      None => ()
    }
  }
  let b_len = snap.chords.length() - b_start
  let raw_scope_flags = match scold.focus_scope_flags.get(pk) {
    Some(f) => f
    None => 0U
  }
  let eff_scope_flags = if is_disabled {
    raw_scope_flags & scope_dismissible.lnot()
  } else {
    raw_scope_flags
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
    self.publish_keymap_dfs(c, ei, scold, snap)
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
fn Scene::match_keymap_entry(
  self : Scene,
  snap : AcceptedKeymapSnapshot,
  entry_idx : Int32,
  chord : UInt32,
  cancel : Bool,
) -> (KeymapMatch, Bool) {
  let node = snap.nodes[entry_idx]
  let live_ok = self.is_valid(node.id) &&
    self.is_node_interactive_in_stack(node.id)
  let live_enabled = live_ok &&
    (self.control_flags[node.id.idx] & ctrl_disabled) == 0U
  let live_sf = if live_ok { self.cold_scope_flags(node.id.idx) } else { 0U }
  if live_enabled {
    for bi = 0; bi < node.bind_len; bi = bi + 1 {
      let idx = node.bind_start + bi
      if snap.chords[idx] == chord {
        return (
          Command(node.id, node.action_scope, node.action_slot, snap.cmds[idx]),
          false,
        )
      }
    }
    if cancel &&
      (node.scope_flags & scope_dismissible) != 0U &&
      (live_sf & scope_dismissible) != 0U {
      return (Dismiss(node.id, node.action_scope, node.action_slot), false)
    }
  }
  let hit_trap = live_ok &&
    (node.scope_flags & scope_trap) != 0U &&
    (live_sf & scope_trap) != 0U
  (NoMatch, hit_trap)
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
  let snap = match self.cold {
    Some(c) =>
      match c.accepted_keymap {
        Some(s) => s
        None => return NoMatch
      }
    None => return NoMatch
  }
  if chord == 0U || snap.nodes.is_empty() {
    return NoMatch
  }
  // Active Trap must exist in BOTH accepted snapshot and live Scene (and be interactive in stack).
  let mut last_trap = -1
  for i = 0; i < snap.nodes.length(); i = i + 1 {
    let n = snap.nodes[i]
    if (n.scope_flags & scope_trap) != 0U &&
      self.is_valid(n.id) &&
      self.is_node_interactive_in_stack(n.id) &&
      (self.cold_scope_flags(n.id.idx) & scope_trap) != 0U {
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
  let main_e = if self.has_layer_stack() {
    let main_id = self.layer_main_root()
    if main_id.is_present() && self.is_node_interactive_in_stack(main_id) {
      acc_km_entry_for(snap, main_id)
    } else {
      -1
    }
  } else {
    -1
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
  let mut visited_main = false
  let mut stopped_at_trap = false
  let limit = snap.nodes.length()
  while cur >= 0 && cur < limit && steps < limit {
    if cur == main_e {
      visited_main = true
    }
    let (res, hit_trap) = self.match_keymap_entry(snap, cur, chord, cancel)
    if !(res is NoMatch) {
      return res
    }
    if hit_trap {
      stopped_at_trap = true
      break
    }
    cur = snap.nodes[cur].parent_entry
    steps = steps + 1
  }
  // Ordered Overlay stack Cancel fallback (`docs/phase2-batch2-spec.md` §2.3):
  // When focus is outside a non-modal dismissible overlay (e.g. anchored popover over main),
  // Cancel (`Esc` / `Cmd+.`) still dismisses strictly the topmost live Open dismissible layer
  // at or above `inert_floor` (never crossing below an active modal).
  if cancel {
    match self.cold {
      Some(scold) if scold.has_layer_stack => {
        let min_li = if scold.inert_floor > 1 { scold.inert_floor } else { 1 }
        let mut i = scold.accepted_layers.length() - 1
        while i >= 1 {
          let al = scold.accepted_layers[i]
          if al.layer_idx < min_li {
            break
          }
          if (al.flags & layer_flag_exiting) == 0U &&
            self.is_valid(al.id) &&
            self.is_node_interactive_in_stack(al.id) {
            let live_sf = self.cold_scope_flags(al.id.idx)
            if (live_sf & scope_dismissible) != 0U {
              return Dismiss(al.id, al.action_scope, al.action_slot)
            }
            if (al.flags & layer_flag_modal) != 0U {
              break
            }
          }
          i = i - 1
        }
      }
      _ => ()
    }
  }
  // When focus is inside a non-modal overlay sibling (no active Trap), unhandled shortcuts
  // transparently fall through to the interactive `main` root of `layer_stack(main, layers)`.
  if last_trap < 0 && !stopped_at_trap && !visited_main && main_e >= 0 {
    let (res, _) = self.match_keymap_entry(snap, main_e, chord, cancel)
    if !(res is NoMatch) {
      return res
    }
  }
  NoMatch
}

///|
/// Return the number of published `accepted_keymap` nodes (for tests/diagnostics).
pub fn Scene::accepted_keymap_node_count(self : Scene) -> Int32 {
  match self.cold {
    Some(c) =>
      match c.accepted_keymap {
        Some(s) => s.nodes.length()
        None => 0
      }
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
    if self.alive[cur] && self.cold_group_mode(cur) != focus_group_none {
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
    let scold = self.ensure_cold()
    scold.focus_group_last[self.slot_pack(g)] = self.focused_node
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
  if (self.cold_scope_flags(slot) & scope_trap) != 0U &&
    self.is_slot_interactive_in_stack(slot) {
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
  self.focus_walks += 1U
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
  keyboard~ : Bool = false,
  tab~ : Bool = false,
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
  let accepted_gens = if keyboard &&
    (self.dirty & dirty_layout) != 0U &&
    self.cold is Some(c) &&
    c.accepted_keymap is Some(snapshot) {
    Some(snapshot.gen_of_slot)
  } else {
    None
  }
  self.focus_walks += 1U
  self.collect_focusable_slots(
    self.root.idx,
    0.0,
    0.0,
    clip_opt,
    all_vis,
    accepted_gens,
    Some({
      hidden: slot => {
        self.cold is Some(c) &&
        c.hidden_focus is Some(hidden) &&
        hidden.contains(self.slot_pack(slot))
      },
      reach: (slot, r) => {
        if tab && (self.control_flags[slot] & ctrl_virtual_list) != 0U {
          r
        } else if self.is_zoomed(slot) &&
          self.abs_rect({ idx: slot, gen: self.slot_gen[slot], }) is Some(all) {
          all
        } else {
          self.reachable_clip(slot, r)
        }
      },
    }),
  )
  for s in all_vis {
    if self.is_slot_in_subtree(s, sub_root) &&
      self.is_slot_interactive_in_stack(s) {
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
  exit_at_edge~ : Bool = false,
) -> Bool {
  if !self.is_valid(self.root) {
    return false
  }
  let target_slot = self.tab_target_slot(
    backwards,
    viewport_w_pt,
    viewport_h_pt,
    exit_at_edge~,
  )
  if target_slot == tab_stay {
    return true
  }
  if target_slot == tab_clear {
    let _ = self.set_focused(StableId::invalid(), false)
    return !exit_at_edge
  }
  let target_id : StableId = {
    idx: target_slot,
    gen: self.slot_gen[target_slot],
  }
  self.reveal_focus(target_id, tab=true)
  let _ = self.set_focused(target_id, true)
  self.record_roving_focus()
  true
}

///|
/// The node `apply_tab_in_scope` would focus, without moving focus: invalid when it would
/// keep or clear focus instead. A frontend that gates input per layer checks the
/// candidate before letting Tab write.
pub fn Scene::tab_candidate(
  self : Scene,
  backwards : Bool,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  entering~ : Bool = false,
) -> StableId {
  guard self.is_valid(self.root) else { return StableId::invalid() }
  let slot = self.tab_target_slot(
    backwards,
    viewport_w_pt,
    viewport_h_pt,
    entering~,
  )
  guard slot >= 0 else { return StableId::invalid() }
  { idx: slot, gen: self.slot_gen[slot], }
}

///|
/// `tab_target_slot`: a trap with no focusables keeps focus where it is.
let tab_stay : Int32 = -2

///|
/// `tab_target_slot`: nothing focusable outside a trap clears focus.
let tab_clear : Int32 = -1

///|
/// The nearest `scope_apart` around `slot`, or -1.
fn Scene::apart_of(self : Scene, slot : Int32) -> Int32 {
  let mut at = slot
  while at >= 0 && (self.cold_scope_flags(at) & scope_apart) == 0U {
    at = self.parents[at]
  }
  at
}

///|
fn Scene::tab_order(
  self : Scene,
  raw : Array[Int32],
  sub_root : Int32,
  focused : Int32,
  home : Int32,
) -> Array[Int32] {
  // Keep one stop in the group's original position. Focus wins while
  // leaving. On entry, choices use selection, ordinary groups use focus history.
  let order : Array[Int32] = []
  let group_index : Map[Int32, Int32] = Map([])
  for s in raw {
    if (self.control_flags[s] & ctrl_skip_tab) != 0U {
      continue
    }
    guard self.apart_of(s) == home else { continue }
    let g = self.find_nearest_roving_group(s)
    if g < 0 || !self.is_slot_in_subtree(g, sub_root) {
      order.push(s)
      continue
    }
    guard group_index.get(g) is Some(i) else {
      group_index[g] = order.length()
      order.push(s)
      continue
    }
    let chosen = order[i]
    if chosen == focused {
      continue
    }
    if s == focused || (self.control_flags[s] & ctrl_roving_selected) != 0U {
      order[i] = s
    } else if (self.control_flags[chosen] & ctrl_roving_choice) == 0U &&
      self.cold is Some(c) &&
      c.focus_group_last.get(self.slot_pack(g)) is Some(last) &&
      last.idx == s &&
      self.is_valid(last) {
      order[i] = s
    }
  }
  order
}

///|
/// The slot Tab moves focus to, or `tab_stay` / `tab_clear`. Reads only.
fn Scene::tab_target_slot(
  self : Scene,
  backwards : Bool,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  exit_at_edge~ : Bool = false,
  entering~ : Bool = false,
) -> Int32 {
  let trap_slot = self.find_active_trap_slot()
  let sub_root = if trap_slot >= 0 { trap_slot } else { self.root.idx }
  let raw = self.collect_visible_focusables_in_subtree(
    sub_root,
    viewport_w_pt,
    viewport_h_pt,
    keyboard=true,
    tab=true,
  )
  let focused = if !entering && self.is_valid(self.focused_node) {
    self.focused_node.idx
  } else {
    -1
  }
  let home = self.apart_of(focused)
  let order = self.tab_order(raw, sub_root, focused, home)
  if order.is_empty() {
    // Trap with no focusables consumes Tab without clearing or escaping focus, and so does a scope that
    // Tab does not leave.
    return if trap_slot >= 0 || home >= 0 { tab_stay } else { tab_clear }
  }
  let mut cur_pos = -1
  if !entering && self.is_valid(self.focused_node) {
    for i = 0; i < order.length(); i = i + 1 {
      if order[i] == self.focused_node.idx {
        cur_pos = i
        break
      }
    }
  }
  if !entering &&
    cur_pos < 0 &&
    self.cold is Some(state) &&
    state.last_focus.is_present() &&
    (match state.tab_anchor {
      Some(saved) => Some(saved)
      None => state.accepted_keymap.map(k => k.nodes)
    })
    is Some(ids) &&
    ids.search_by(n => n.id == state.last_focus) is Some(at) {
    let delta = if backwards { -1 } else { 1 }
    for i = at + delta; i >= 0 && i < ids.length(); i = i + delta {
      if self.is_valid(ids[i].id) && contains_i32(order, ids[i].id.idx) {
        return ids[i].id.idx
      }
    }
  }
  if trap_slot < 0 &&
    home < 0 &&
    exit_at_edge &&
    cur_pos == (if backwards { 0 } else { order.length() - 1 }) {
    return tab_clear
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
  order[next_pos]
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
  let mode = self.cold_group_mode(g)
  let delta = if keycode == vk_left {
    if mode == focus_group_roving_h || mode == focus_group_roving_both {
      -1
    } else {
      0
    }
  } else if keycode == vk_right {
    if mode == focus_group_roving_h || mode == focus_group_roving_both {
      1
    } else {
      0
    }
  } else if keycode == vk_up {
    if mode == focus_group_roving_v || mode == focus_group_roving_both {
      -1
    } else {
      0
    }
  } else if keycode == vk_down {
    if mode == focus_group_roving_v || mode == focus_group_roving_both {
      1
    } else {
      0
    }
  } else if keycode == vk_home {
    -2
  } else if keycode == vk_end {
    2
  } else {
    0
  }
  if delta == 0 {
    return false
  }
  let raw = self.collect_visible_focusables_in_subtree(
    g,
    viewport_w_pt,
    viewport_h_pt,
    keyboard=true,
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
  self.reveal_focus(target_id)
  let _ = self.set_focused(target_id, true)
  let scold = self.ensure_cold()
  scold.focus_group_last[self.slot_pack(g)] = target_id
  true
}

///|
/// Settle deferred `scope_autofocus` / `scope_restore` / `scope_trap` intents AFTER layout
/// and BEFORE encode (`docs/phase2-batch2-spec.md` §2.2).
/// Returns `true` if `focused_node` changed (caller must synchronize IME owner).
///
/// Looking for the active trap takes a walk over the tree. It is left out only where the last one
/// still holds: nobody asked for focus and it did not move, and no scope, layer, structure or
/// geometry changed.
pub fn Scene::settle_focus_scopes(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Bool {
  let scold = match self.cold {
    Some(c) => c
    None => return false
  }
  let prev_focus = self.focused_node
  let prev_vis = self.focus_visible
  let auto_list = scold.pending_autofocus_scopes.copy()
  let restore_list = scold.pending_restore_targets.copy()
  let look_for_trap = scold.scopes_moved ||
    self.keymap_dirty ||
    (self.dirty & (dirty_layout | dirty_hit)) != 0U ||
    prev_focus != scold.settled_focus ||
    scold.pending_focus.is_present() ||
    !auto_list.is_empty() ||
    !restore_list.is_empty()
  scold.pending_autofocus_scopes.clear()
  scold.pending_restore_targets.clear()

  // 1. AutoFocus takes priority over Restore (newest/innermost mounted scope wins)
  let request = scold.pending_focus
  scold.pending_focus = StableId::invalid()
  let mut settled = request.is_present() &&
    self.try_restore_focus(request, viewport_w_pt, viewport_h_pt)
  if self.is_valid(self.focused_node) &&
    !settled &&
    self.focus_disabled(self.focused_node) {
    let lost = self.focused_node
    self.set_focused(StableId::invalid(), false) |> ignore
    scold.last_focus = lost
  }
  for i = auto_list.length() - 1; i >= 0; i = i - 1 {
    if settled {
      break
    }
    let sc_id = auto_list[i]
    if !self.is_valid(sc_id) ||
      (self.cold_scope_flags(sc_id.idx) & scope_autofocus) == 0U {
      continue
    }
    let vis = self.collect_visible_focusables_in_subtree(
      sc_id.idx,
      viewport_w_pt,
      viewport_h_pt,
    )
    if !vis.is_empty() {
      let target : StableId = { idx: vis[0], gen: self.slot_gen[vis[0]], }
      self.reveal_focus(target)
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
      self.reveal_focus(target)
      let _ = self.set_focused(target, prev_vis)
      self.record_roving_focus()
      settled = true
      break
    }
  }

  // 3. Enforce active Trap & modal inert_floor invariant:
  //    focus may never stay outside an active Trap or below `inert_floor` / in an `Exiting` layer.
  let trap_slot = if look_for_trap { self.find_active_trap_slot() } else { -1 }
  if trap_slot >= 0 &&
    self.is_valid(self.focused_node) &&
    !self.is_slot_in_subtree(self.focused_node.idx, trap_slot) {
    let vis = self.collect_visible_focusables_in_subtree(
      trap_slot, viewport_w_pt, viewport_h_pt,
    )
    if !vis.is_empty() {
      let target : StableId = { idx: vis[0], gen: self.slot_gen[vis[0]], }
      self.reveal_focus(target)
      let _ = self.set_focused(target, prev_vis)
      self.record_roving_focus()
    } else {
      let _ = self.set_focused(StableId::invalid(), false)
    }
  } else if scold.has_layer_stack &&
    self.is_valid(self.focused_node) &&
    !self.is_node_interactive_in_stack(self.focused_node) {
    let _ = self.set_focused(StableId::invalid(), false)
  }
  scold.scopes_moved = false
  scold.settled_focus = self.focused_node

  self.focused_node != prev_focus
}

///|
/// Direct child containing keyboard focus, independent of the viewport clip.
pub fn Scene::focused_child(self : Scene, parent : StableId) -> StableId? {
  let focus = self.focused_id()
  guard self.is_valid(parent) && self.is_valid(focus) else { return None }
  let mut slot = focus.idx
  while slot >= 0 {
    if self.parents[slot] == parent.idx {
      return Some({ idx: slot, gen: self.slot_gen[slot], })
    }
    slot = self.parents[slot]
  }
  None
}

///|
/// Local tab order, including focusable controls in a retained virtual row.
pub fn Scene::row_stops(
  self : Scene,
  row : StableId,
  w : Float,
  h : Float,
) -> Array[StableId] {
  guard self.is_valid(row) else { return [] }
  let raw = self.collect_visible_focusables_in_subtree(row.idx, w, h)
  let focus = self.focused_id().idx
  self
  .tab_order(raw, row.idx, focus, self.apart_of(focus))
  .map(i => StableId::{ idx: i, gen: self.slot_gen[i], })
}
