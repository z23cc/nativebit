///|
/// Slot-owned incremental cold tables (ADR-2).
///
/// `sync_cold_after_reconcile` still rebuilds these from a `FrameArena` for `element::Runtime`
/// (its observable results are unchanged), but every table is now also maintainable one node
/// at a time, so a fine-grained frontend driving `Scene::set_*` never needs a second whole-tree
/// pass. All of this lives outside the hot `alloc_slot` / `free_subtree` / `reconcile` path,
/// keeping `examples/web_preview`'s `wasm-gc` call graph free of `SceneColdState`.

///|
/// Register `slot` under `key` in the duplicate-safe index.
fn cold_key_add(scold : SceneColdState, key : UInt64, slot : Int32) -> Unit {
  if key == 0UL {
    return
  }
  match scold.key_primary.get(key) {
    None => scold.key_primary[key] = slot
    Some(-2) =>
      match scold.key_dups.get(key) {
        Some(arr) => {
          for i = 0; i < arr.length(); i = i + 1 {
            if arr[i] == slot {
              return
            }
          }
          arr.push(slot)
        }
        None => scold.key_dups[key] = [slot]
      }
    Some(prev) =>
      if prev != slot {
        scold.key_primary[key] = -2
        scold.key_dups[key] = [prev, slot]
        scold.dup_key_count = scold.dup_key_count + 1
      }
  }
}

///|
/// Drop `slot` from `key`'s index. When exactly one live node is left under a formerly
/// duplicated key, its unique lookup is restored and `dup_key_count` decremented.
fn cold_key_remove(scold : SceneColdState, key : UInt64, slot : Int32) -> Unit {
  if key == 0UL {
    return
  }
  match scold.key_primary.get(key) {
    Some(-2) => {
      let kept : Array[Int32] = []
      match scold.key_dups.get(key) {
        Some(arr) =>
          for i = 0; i < arr.length(); i = i + 1 {
            if arr[i] != slot {
              kept.push(arr[i])
            }
          }
        None => ()
      }
      if kept.length() >= 2 {
        scold.key_dups[key] = kept
      } else {
        scold.key_dups.remove(key)
        scold.dup_key_count = scold.dup_key_count - 1
        if kept.length() == 1 {
          scold.key_primary[key] = kept[0]
        } else {
          scold.key_primary.remove(key)
        }
      }
    }
    Some(existing) => if existing == slot { scold.key_primary.remove(key) }
    None => ()
  }
}

///|
/// Called by `create_box` / `create_text` so the incremental frontend keeps an exact
/// `find_unique_by_key` / `is_key_duplicated` answer without a tree rescan.
fn Scene::cold_register_key(self : Scene, slot : Int32) -> Unit {
  if self.keys[slot] == 0UL {
    return
  }
  cold_key_add(self.ensure_cold(), self.keys[slot], slot)
}

///|
/// Release every cold-table entry owned by `slot` and its descendants. Runs BEFORE
/// `free_subtree`, while the links and `slot_gen` values still identify the nodes.
fn Scene::cold_release_subtree(self : Scene, slot : Int32) -> Unit {
  guard self.cold is Some(scold) else { return }
  self.cold_release_walk(scold, slot)
}

///|
fn Scene::cold_release_walk(
  self : Scene,
  scold : SceneColdState,
  slot : Int32,
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    let next = self.next_sibling[c]
    self.cold_release_walk(scold, c)
    c = next
  }
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  cold_key_remove(scold, self.keys[slot], slot)
  // A released `scope_restore` scope hands its saved focus target to `settle_focus_scopes`
  // immediately, exactly as the unmount sweep in `sync_cold_after_reconcile` does.
  match scold.focus_scope_flags.get(pk) {
    Some(f) =>
      if (f & scope_restore) != 0U {
        let kept : Array[(StableId, StableId)] = []
        for pair in scold.restore_scopes {
          let (scope_id, saved_target) = pair
          if scope_id == id {
            if saved_target.is_present() {
              scold.pending_restore_targets.push(saved_target)
            }
          } else {
            kept.push(pair)
          }
        }
        scold.restore_scopes.clear()
        for pair in kept {
          scold.restore_scopes.push(pair)
        }
      }
    None => ()
  }
  if scold.keymaps.contains(pk) || scold.focus_scope_flags.contains(pk) {
    self.keymap_dirty = true
  }
  scold.focus_scope_flags.remove(pk)
  scold.focus_group_mode.remove(pk)
  scold.focus_group_last.remove(pk)
  scold.keymaps.remove(pk)
  scold.anchor_lost_notified.remove(pk)
  scold.var_vl_indexed_heights.remove(pk)
  for i = 0; i < scold.layers.length(); i = i + 1 {
    if scold.layers[i].id == id {
      scold.layers_dirty = true
    }
  }
}

///|
/// Drop layer entries whose owning node is gone and recompute `inert_floor` from the
/// survivors. Only runs when a release actually touched the Overlay stack.
fn Scene::cold_prune_after_release(self : Scene) -> Unit {
  guard self.cold is Some(scold) else { return }
  if !scold.layers_dirty {
    return
  }
  scold.layers_dirty = false
  let kept : Array[LiveLayerEntry] = []
  for l in scold.layers {
    if self.is_valid(l.id) {
      kept.push(l)
    }
  }
  scold.layers.clear()
  let mut floor = 0
  for i = 0; i < kept.length(); i = i + 1 {
    let l = kept[i]
    scold.layers.push(l)
    if i > 0 &&
      (l.flags & layer_flag_modal) != 0U &&
      (l.flags & layer_flag_exiting) == 0U {
      floor = i
    }
  }
  scold.inert_floor = floor
  scold.has_layer_stack = !scold.layers.is_empty()
  self.keymap_dirty = true
}

///|
/// Attach (or clear, with `flags == 0`) pure-integer focus scope bitflags on a live node.
/// Entering `scope_autofocus` / `scope_restore` queues the same deferred intents
/// `sync_cold_after_reconcile` queues, so `settle_focus_scopes` behaves identically.
pub fn Scene::set_focus_scope(
  self : Scene,
  id : StableId,
  flags : UInt32,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let scold = self.ensure_cold()
  let pk = pack_stable_id(id)
  let prev = match scold.focus_scope_flags.get(pk) {
    Some(f) => f
    None => 0U
  }
  if prev == flags {
    return false
  }
  if flags == 0U {
    scold.focus_scope_flags.remove(pk)
  } else {
    scold.focus_scope_flags[pk] = flags
  }
  self.keymap_dirty = true
  if (prev & scope_autofocus) == 0U && (flags & scope_autofocus) != 0U {
    scold.pending_autofocus_scopes.push(id)
  }
  if (prev & scope_restore) == 0U && (flags & scope_restore) != 0U {
    scold.restore_scopes.push((id, self.focused_node))
  } else if (prev & scope_restore) != 0U && (flags & scope_restore) == 0U {
    let kept : Array[(StableId, StableId)] = []
    for pair in scold.restore_scopes {
      let (scope_id, _) = pair
      if scope_id != id {
        kept.push(pair)
      }
    }
    scold.restore_scopes.clear()
    for pair in kept {
      scold.restore_scopes.push(pair)
    }
  }
  true
}

///|
/// Attach (or clear, with `focus_group_none`) a Roving focus group mode on a live node.
pub fn Scene::set_focus_group(
  self : Scene,
  id : StableId,
  mode : UInt32,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let scold = self.ensure_cold()
  let pk = pack_stable_id(id)
  if mode == focus_group_none {
    if !scold.focus_group_mode.contains(pk) {
      return false
    }
    scold.focus_group_mode.remove(pk)
    scold.focus_group_last.remove(pk)
    return true
  }
  if scold.focus_group_mode.get(pk) == Some(mode) {
    return false
  }
  scold.focus_group_mode[pk] = mode
  true
}

///|
/// Replace this node's keymap bindings in O(1). Invalid (`0U`) chords and Tab bindings are
/// dropped exactly as `FrameArena::set_keymap_bindings` drops them; an empty result clears
/// the node's entry. `chords` and `cmds` are matched pairwise up to the shorter length.
pub fn Scene::set_keymap(
  self : Scene,
  id : StableId,
  chords : Array[UInt32],
  cmds : Array[UInt32],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let scold = self.ensure_cold()
  let pk = pack_stable_id(id)
  let tab_base = (chord_tag_key << 4) | (vk_tab << 8)
  let n = if chords.length() < cmds.length() {
    chords.length()
  } else {
    cmds.length()
  }
  let out_chords : Array[UInt32] = []
  let out_cmds : Array[UInt32] = []
  for i = 0; i < n; i = i + 1 {
    let ch = chords[i]
    if ch == 0U || (ch & 0xFU.lnot()) == tab_base {
      continue
    }
    out_chords.push(ch)
    out_cmds.push(cmds[i])
  }
  if out_chords.is_empty() {
    if !scold.keymaps.contains(pk) {
      return false
    }
    scold.keymaps.remove(pk)
    self.keymap_dirty = true
    return true
  }
  scold.keymaps[pk] = (out_chords, out_cmds)
  self.keymap_dirty = true
  true
}

///|
/// D3: every live node that owns keymap bindings but has no action binding to dispatch them
/// through, in ascending slot order. A non-empty result is a frontend wiring defect.
pub fn Scene::validate_keymap_owners(self : Scene) -> Array[StableId] {
  let out : Array[StableId] = []
  guard self.cold is Some(scold) else { return out }
  for i = 0; i < self.alive.length(); i = i + 1 {
    if !self.alive[i] {
      continue
    }
    let id : StableId = { idx: i, gen: self.slot_gen[i], }
    if scold.keymaps.contains(pack_stable_id(id)) && self.action_slot[i] < 0 {
      out.push(id)
    }
  }
  out
}

///|
/// D4: this node's declared `overflow`, so a frontend can tell a scroll container from a
/// plain box without duplicating `LayoutStyle` bookkeeping.
pub fn Scene::overflow_of(self : Scene, id : StableId) -> Overflow? {
  if self.is_valid(id) {
    Some(self.layouts[id.idx].overflow)
  } else {
    None
  }
}
