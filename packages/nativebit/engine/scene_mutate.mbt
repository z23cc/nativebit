///|
/// Incremental retained-`Scene` change primitives (ADR-1).
///
/// Every field write here goes through the same `apply_slot_*` helpers
/// `FrameArena::reconcile` uses (`scene_slot.mbt`), so an Elm batch diff and a fine-grained
/// `set_*` call can never disagree about style interning, `measure_cache` invalidation or
/// the `disabled`/`focusable` interaction-pointer cleanup.
///
/// None of these functions is reachable from `examples/web_preview`'s `main`, so `wasm-gc`
/// drops them whole and the Web size budget only sees the shared helpers.

///|
/// Strict Relayout Boundary test — the ONLY condition under which a change inside `slot`
/// may skip invalidating its ancestors.
///
/// A node qualifies when its own border box is pinned by two absolute `Pt` dimensions, so
/// `measure_node` provably returns `(clamp(w), clamp(h))` regardless of this node's content:
/// its contribution to the parent's flex, and therefore every sibling rect, cannot move.
/// `Text` leaves qualify on the `Pt x Pt` pair alone; containers additionally require
/// `overflow is Clip` (so no descendant can visually escape the pinned box) and a recorded
/// complete placement to re-place against.
fn Scene::is_relayout_boundary(self : Scene, slot : Int32) -> Bool {
  let st = self.layouts[slot]
  if !(st.w() is Pt(_)) || !(st.h() is Pt(_)) {
    return false
  }
  if self.kinds[slot] is Text {
    self.first_child[slot] < 0
  } else {
    st.overflow is Clip && self.measure_cache[slot].placed_nodes != 0UL
  }
}

///|
/// Record a layout-affecting change on `slot`.
///
/// Inside a Relayout Boundary the change is queued for in-place re-placement and NOTHING
/// above it is invalidated. Otherwise it falls back to exactly what `reconcile_node` does:
/// zero this slot's measurement cache and every ancestor's recorded placement, then promote
/// `dirty_layout` so the next `Scene::layout` runs a full pass.
fn Scene::mark_slot_layout_dirty(self : Scene, slot : Int32) -> Unit {
  if self.is_relayout_boundary(slot) {
    // Queue membership has its OWN bit. Gating on `node_dirty_self_layout` would drop this
    // change whenever an earlier non-boundary invalidation had already raised that bit
    // without ever enqueuing the slot.
    if (self.node_dirty[slot] & node_dirty_queued) == node_dirty_none {
      self.node_dirty[slot] = self.node_dirty[slot] | node_dirty_queued
      self.relayout_leaves.push(slot)
    }
    self.node_dirty[slot] = self.node_dirty[slot] | node_dirty_self_layout
    let mut p = self.parents[slot]
    while p >= 0 {
      if (self.node_dirty[p] & node_dirty_subtree_layout) != node_dirty_none {
        break
      }
      self.node_dirty[p] = self.node_dirty[p] | node_dirty_subtree_layout
      p = self.parents[p]
    }
    return
  }
  self.invalidate_measure_chain(slot)
  self.dirty = self.dirty | dirty_layout | dirty_paint | dirty_hit
}

///|
/// Bit-for-bit the invalidation `reconcile_node` performs for a changed subtree: empty this
/// slot's measurement cache AND every ancestor's, so no ancestor can reuse a stale measured
/// size or a stale complete placement.
fn Scene::invalidate_measure_chain(self : Scene, slot : Int32) -> Unit {
  self.measure_cache[slot] = MeasureCache2::empty()
  self.node_dirty[slot] = self.node_dirty[slot] | node_dirty_self_layout
  let mut p = self.parents[slot]
  while p >= 0 {
    self.measure_cache[p] = MeasureCache2::empty()
    self.node_dirty[p] = self.node_dirty[p] | node_dirty_subtree_layout
    p = self.parents[p]
  }
  // ADR-3: `append_child` and `replace_children` reach here, and a child list that gained,
  // lost or reordered an entry is no longer the list `layout_box` recorded an order for.
  self.retire_child_order(slot)
}

///|
/// Record a pure-paint change: never touches `measure_cache`, `dirty_layout` or `dirty_hit`.
fn Scene::mark_slot_paint_dirty(self : Scene, slot : Int32) -> Unit {
  self.node_dirty[slot] = self.node_dirty[slot] | node_dirty_self_paint
  let mut p = self.parents[slot]
  while p >= 0 {
    if (self.node_dirty[p] & node_dirty_subtree_paint) != node_dirty_none {
      break
    }
    self.node_dirty[p] = self.node_dirty[p] | node_dirty_subtree_paint
    p = self.parents[p]
  }
  self.dirty = self.dirty | dirty_paint
  self.mutated_since_accept = true
}

///|
/// Record a change to a field frozen inside `AcceptedHitEntry`.
fn Scene::mark_slot_hit_dirty(self : Scene, slot : Int32) -> Unit {
  self.node_dirty[slot] = self.node_dirty[slot] | node_dirty_hit
  self.dirty = self.dirty | dirty_hit
}

///|
/// Re-place every queued Relayout Boundary in place, without re-running its parent's flex.
///
/// Returns `true` when the queue was fully absorbed, meaning the caller may skip the full
/// pass if nothing else asked for one. Returns `false` (after forcing `dirty_layout`) when a
/// queued slot can only be settled by a full pass — the root placement is gone, or the slot
/// stopped qualifying as a boundary.
fn[T : TextLayoutPort] Scene::flush_relayout_boundaries(
  self : Scene,
  shaper : T,
) -> Bool {
  if self.relayout_leaves.is_empty() {
    return true
  }
  if self.measure_cache[self.root.idx].placed_nodes == 0UL {
    // Nothing is placed to re-place against; the full pass owns these slots.
    self.dirty = self.dirty | dirty_layout
    return false
  }
  let mut absorbed = true
  for i = 0; i < self.relayout_leaves.length(); i = i + 1 {
    let slot = self.relayout_leaves[i]
    if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
      continue
    }
    if (self.node_dirty[slot] & node_dirty_queued) == node_dirty_none {
      continue
    }
    if !self.is_relayout_boundary(slot) {
      self.node_dirty[slot] = self.node_dirty[slot] & node_dirty_queued.lnot()
      // Demoted since the change was recorded: fall back to full invalidation.
      self.invalidate_measure_chain(slot)
      self.dirty = self.dirty | dirty_layout | dirty_hit
      absorbed = false
      continue
    }
    let before = self.rects[slot]
    let before_sx = self.scroll_x[slot]
    let before_sy = self.scroll_y[slot]
    let cache = self.measure_cache[slot]
    let pct_w = cache.placed_pct_w
    let pct_h = cache.placed_pct_h
    self.measure_cache[slot] = MeasureCache2::empty()
    self.layout_box(
      slot,
      before.x,
      before.y,
      before.w,
      before.h,
      pct_w,
      pct_h,
      shaper,
    )
    self.node_dirty[slot] = self.node_dirty[slot] &
      (node_dirty_self_layout | node_dirty_queued).lnot()
    // `publish_accepted_snapshot` freezes rect, inner_clip and `scrollable`, so the bit is
    // set here only when a value it actually reads moved.
    let after = self.rects[slot]
    let clip = self.layouts[slot].overflow is Clip
    if after.x != before.x ||
      after.y != before.y ||
      after.w != before.w ||
      after.h != before.h ||
      self.scroll_x[slot] != before_sx ||
      self.scroll_y[slot] != before_sy ||
      (
        clip &&
        (
          after.content_w != before.content_w ||
          after.content_h != before.content_h
        )
      ) {
      self.mark_slot_hit_dirty(slot)
    }
  }
  self.relayout_leaves.clear()
  absorbed
}

///|
/// Hand every queued boundary to a full pass by invalidating its ancestor chain, which the
/// boundary route deliberately skipped. Used by layout entries that cannot run the in-place
/// re-placement themselves (the ordered Overlay stack).
fn Scene::force_relayout_queue(self : Scene) -> Unit {
  for i = 0; i < self.relayout_leaves.length(); i = i + 1 {
    let slot = self.relayout_leaves[i]
    if slot >= 0 && slot < self.alive.length() && self.alive[slot] {
      self.invalidate_measure_chain(slot)
    }
  }
  self.drain_relayout_queue()
}

///|
/// Drop the boundary queue when a full pass is about to subsume it, clearing the membership
/// bit so a later change to the same slot queues itself again.
fn Scene::drain_relayout_queue(self : Scene) -> Unit {
  for i = 0; i < self.relayout_leaves.length(); i = i + 1 {
    let slot = self.relayout_leaves[i]
    if slot >= 0 && slot < self.node_dirty.length() {
      self.node_dirty[slot] = self.node_dirty[slot] & node_dirty_queued.lnot()
    }
  }
  self.relayout_leaves.clear()
}

///|
/// A full pass re-places every node, so no per-node layout change stays outstanding.
/// Keeping these bits honest is what lets `node_dirty_bits` be trusted as a diagnostic.
fn Scene::clear_all_layout_dirty(self : Scene) -> Unit {
  let mask = (node_dirty_self_layout | node_dirty_subtree_layout).lnot()
  for i = 0; i < self.node_dirty.length(); i = i + 1 {
    self.node_dirty[i] = self.node_dirty[i] & mask
  }
}

///|
/// True when `Scene::layout` still has work to do.
///
/// A frontend must call `Scene::layout` whenever this is `true`, NOT merely when
/// `dirty_layout` is set: a change inside a Relayout Boundary deliberately leaves
/// `dirty_layout` clear and is settled by the in-place re-placement queue instead.
pub fn Scene::needs_layout(self : Scene) -> Bool {
  (self.dirty & dirty_layout) != 0U || !self.relayout_leaves.is_empty()
}

///|
/// Cumulative `accepted_hits` rebuilds performed by `publish_accepted_snapshot`.
/// A pure-paint or shape-preserving text edit must leave this value unchanged.
pub fn Scene::accepted_hits_rebuilds(self : Scene) -> UInt32 {
  self.accepted_hits_rebuilds
}

///|
/// Cumulative `accepted_keymap` flattens performed by `publish_accepted_keymap`.
/// A frame that changes no binding, owner, scope flag or layer must leave this unchanged.
pub fn Scene::accepted_keymap_rebuilds(self : Scene) -> UInt32 {
  self.accepted_keymap_rebuilds
}

///|
/// Per-node change bits for `id` (diagnostics and Relayout Boundary tests).
pub fn Scene::node_dirty_bits(self : Scene, id : StableId) -> Byte {
  if self.is_valid(id) {
    self.node_dirty[id.idx]
  } else {
    node_dirty_none
  }
}

// --- Structural lifecycle -------------------------------------------------------------

///|
/// Allocate a detached `Box` slot. Attach it with `append_child` / `insert_child_before`
/// or make it the root with `set_root_node`.
pub fn Scene::create_box(
  self : Scene,
  key : UInt64,
  layout : LayoutStyle,
  paint? : PaintStyle,
) -> StableId {
  let id = self.alloc_slot()
  let slot = id.idx
  self.keys[slot] = key
  self.kinds[slot] = Box
  self.apply_slot_layout(slot, layout)
  self.apply_slot_paint(slot, paint)
  self.apply_slot_text(slot, "")
  let _ = self.apply_slot_code_spans(slot, None)
  self.apply_slot_action(slot, -1, -1)
  self.apply_slot_vl(slot, 0.0, 0, 0, 0.0, 0)
  let _ = self.sync_slot_state_and_resolve(slot)
  self.cold_register_key(slot)
  self.mutated_since_accept = true
  id
}

///|
/// Allocate a detached `Text` slot carrying `text` and `style`.
pub fn Scene::create_text(
  self : Scene,
  key : UInt64,
  layout : LayoutStyle,
  text : String,
  style : TextStyle,
  paint? : PaintStyle,
) -> StableId {
  let id = self.alloc_slot()
  let slot = id.idx
  self.keys[slot] = key
  self.kinds[slot] = Text
  self.apply_slot_layout(slot, layout)
  self.apply_slot_paint(slot, paint)
  self.apply_slot_text(slot, text)
  self.apply_slot_text_style(slot, style)
  let _ = self.apply_slot_code_spans(slot, None)
  self.apply_slot_action(slot, -1, -1)
  self.apply_slot_vl(slot, 0.0, 0, 0, 0.0, 0)
  let _ = self.sync_slot_state_and_resolve(slot)
  self.cold_register_key(slot)
  self.mutated_since_accept = true
  id
}

///|
/// Promote `id` to scene root, releasing the previous root subtree when it is replaced.
pub fn Scene::set_root_node(self : Scene, id : StableId) -> Bool {
  guard self.is_valid(id) else { return false }
  if self.root == id {
    return true
  }
  if self.is_valid(self.root) && self.root.idx != id.idx {
    self.release_subtree(self.root.idx)
  }
  self.parents[id.idx] = -1
  self.next_sibling[id.idx] = -1
  self.root = id
  self.measure_cache[id.idx].placed_nodes = 0UL
  self.dirty = self.dirty | dirty_layout | dirty_paint | dirty_hit
  self.keymap_dirty = true
  self.mutated_since_accept = true
  true
}

///|
/// True when `maybe_ancestor` is `slot` or one of its ancestors (cycle guard).
fn Scene::slot_has_ancestor(
  self : Scene,
  slot : Int32,
  maybe_ancestor : Int32,
) -> Bool {
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && steps < limit {
    if cur == maybe_ancestor {
      return true
    }
    cur = self.parents[cur]
    steps = steps + 1
  }
  false
}

///|
/// Reject attaching a node to itself, to its own descendant, or while it is still linked.
fn Scene::can_attach(self : Scene, parent : StableId, child : StableId) -> Bool {
  self.is_valid(parent) &&
  self.is_valid(child) &&
  parent.idx != child.idx &&
  self.parents[child.idx] < 0 &&
  self.root != child &&
  !self.slot_has_ancestor(parent.idx, child.idx)
}

///|
pub fn Scene::append_child(
  self : Scene,
  parent : StableId,
  child : StableId,
) -> Bool {
  guard self.can_attach(parent, child) else { return false }
  let p = parent.idx
  let c = child.idx
  let mut last = self.first_child[p]
  if last < 0 {
    self.first_child[p] = c
  } else {
    while self.next_sibling[last] >= 0 {
      last = self.next_sibling[last]
    }
    self.next_sibling[last] = c
  }
  self.parents[c] = p
  self.next_sibling[c] = -1
  self.mark_structural_change(p)
  true
}

///|
pub fn Scene::insert_child_before(
  self : Scene,
  parent : StableId,
  child : StableId,
  before : StableId,
) -> Bool {
  guard self.can_attach(parent, child) else { return false }
  guard self.is_valid(before) && self.parents[before.idx] == parent.idx else {
    return false
  }
  let p = parent.idx
  let c = child.idx
  let b = before.idx
  if self.first_child[p] == b {
    self.next_sibling[c] = b
    self.first_child[p] = c
  } else {
    let mut prev = self.first_child[p]
    while prev >= 0 && self.next_sibling[prev] != b {
      prev = self.next_sibling[prev]
    }
    guard prev >= 0 else { return false }
    self.next_sibling[c] = b
    self.next_sibling[prev] = c
  }
  self.parents[c] = p
  self.mark_structural_change(p)
  true
}

///|
/// Detach and free `id` and everything below it, releasing its cold-table ownership first.
pub fn Scene::remove_subtree(self : Scene, id : StableId) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  let parent = self.parents[slot]
  if parent >= 0 {
    if self.first_child[parent] == slot {
      self.first_child[parent] = self.next_sibling[slot]
    } else {
      let mut prev = self.first_child[parent]
      while prev >= 0 && self.next_sibling[prev] != slot {
        prev = self.next_sibling[prev]
      }
      if prev >= 0 {
        self.next_sibling[prev] = self.next_sibling[slot]
      }
    }
    if self.text_slot[parent] == slot {
      self.text_slot[parent] = -1
    }
  } else if self.root.idx == slot {
    self.root = StableId::invalid()
  }
  self.release_subtree(slot)
  if parent >= 0 {
    self.mark_structural_change(parent)
  } else {
    self.dirty = self.dirty | dirty_layout | dirty_paint | dirty_hit
    self.keymap_dirty = true
    self.mutated_since_accept = true
  }
  true
}

///|
/// Atomically set `parent`'s child list to exactly `new_children`, freeing every current
/// child that is not carried over. Rejects without changing the tree if the list is not a
/// duplicate-free set of live, attachable nodes.
pub fn Scene::replace_children(
  self : Scene,
  parent : StableId,
  new_children : Array[StableId],
) -> Bool {
  guard self.is_valid(parent) else { return false }
  let p = parent.idx
  // Only the validated prefix can be indexed safely on a failed attempt.
  let marks = self.child_marks
  let mut marked = 0
  while marked < new_children.length() {
    let c = new_children[marked]
    guard self.is_valid(c) && self.root != c && marks[c.idx] == 0 else { break }
    let cp = self.parents[c.idx]
    guard cp < 0 || cp == p else { break }
    marks[c.idx] = 1
    marked += 1
  }
  // Check the parent chain once for the whole batch, including p itself.
  let mut ancestor = p
  while ancestor >= 0 && marks[ancestor] == 0 {
    ancestor = self.parents[ancestor]
  }
  if marked != new_children.length() || ancestor >= 0 {
    for i in 0..<marked {
      marks[new_children[i].idx] = 0
    }
    return false
  }
  // Keep the discarded siblings in their original order. Release only after
  // publishing the new chain, since cold key lookup may rebuild from the tree.
  let mut dropped = -1
  let mut tail = -1
  let mut cur = self.first_child[p]
  while cur >= 0 {
    if marks[cur] == 0 {
      self.parents[cur] = -1
      if tail < 0 {
        dropped = cur
      } else {
        self.next_sibling[tail] = cur
      }
      tail = cur
    }
    cur = self.next_sibling[cur]
  }
  if tail >= 0 {
    self.next_sibling[tail] = -1
  }
  let mut next = -1
  for i = new_children.length() - 1; i >= 0; i = i - 1 {
    let c = new_children[i].idx
    marks[c] = 0
    self.parents[c] = p
    self.next_sibling[c] = next
    next = c
  }
  self.first_child[p] = next
  while dropped >= 0 {
    let slot = dropped
    dropped = self.next_sibling[slot]
    self.next_sibling[slot] = -1
    if self.text_slot[p] == slot {
      self.text_slot[p] = -1
    }
    self.release_subtree(slot)
  }
  self.mark_structural_change(p)
  true
}

///|
/// Structure changes move sibling rects and every descendant's absolute position, so they
/// always invalidate placement up to the root and always force an `accepted_hits` rebuild.
fn Scene::mark_structural_change(self : Scene, parent_slot : Int32) -> Unit {
  self.invalidate_measure_chain(parent_slot)
  self.dirty = self.dirty | dirty_layout | dirty_paint | dirty_hit
  self.keymap_dirty = true
  self.mutated_since_accept = true
}

///|
/// `free_subtree` plus the cold-table ownership release the hot path deliberately omits.
fn Scene::release_subtree(self : Scene, slot : Int32) -> Unit {
  self.cold_release_subtree(slot)
  self.free_subtree(slot)
  self.cold_prune_after_release()
}

// --- O(1) property updates ------------------------------------------------------------

///|
/// Pure paint change: never sets `dirty_layout`, never clears `measure_cache`,
/// never sets `dirty_hit`.
pub fn Scene::set_paint(
  self : Scene,
  id : StableId,
  paint : PaintStyle?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  if self.paints[slot] == paint {
    return false
  }
  self.apply_slot_paint(slot, paint)
  let _ = self.sync_slot_state_and_resolve(slot)
  self.mark_slot_paint_dirty(slot)
  true
}

///|
/// Pure paint change, EXCEPT that gaining or losing state deltas flips
/// `AcceptedHitEntry::has_style_deltas`, which hit-testing reads.
pub fn Scene::set_style_deltas(
  self : Scene,
  id : StableId,
  deltas : Array[StateDelta],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  let had = self.style_ids[slot] >= 0
  self.apply_slot_style_deltas(
    slot,
    if deltas.is_empty() {
      None
    } else {
      Some(deltas)
    },
  )
  let has = self.style_ids[slot] >= 0
  let _ = self.sync_slot_state_and_resolve(slot)
  self.mark_slot_paint_dirty(slot)
  if had != has {
    self.mark_slot_hit_dirty(slot)
  }
  true
}

///|
/// Layout change. `overflow` and `border_width` both feed `AcceptedHitEntry::inner_clip`,
/// so any accepted change sets `dirty_hit`; geometry itself is re-derived by `Scene::layout`.
pub fn Scene::set_layout(
  self : Scene,
  id : StableId,
  layout : LayoutStyle,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  if self.layouts[slot] == layout {
    return false
  }
  let was_boundary = self.is_relayout_boundary(slot)
  let old = self.layouts[slot]
  self.apply_slot_layout(slot, layout)
  // Outer-box inputs decide whether the parent's flex can still be reused. When any of
  // them moved, or the node was not a boundary before the write, invalidate upwards.
  let outer_same = old.w() == layout.w() &&
    old.h() == layout.h() &&
    old.min_w() == layout.min_w() &&
    old.min_h() == layout.min_h() &&
    old.max_w() == layout.max_w() &&
    old.max_h() == layout.max_h() &&
    old.margin_l == layout.margin_l &&
    old.margin_r == layout.margin_r &&
    old.margin_t == layout.margin_t &&
    old.margin_b == layout.margin_b &&
    old.align_self == layout.align_self &&
    old.flex_grow == layout.flex_grow &&
    old.flex_shrink == layout.flex_shrink
  if was_boundary && outer_same && self.is_relayout_boundary(slot) {
    self.mark_slot_layout_dirty(slot)
    self.dirty = self.dirty | dirty_paint
    self.mutated_since_accept = true
  } else {
    self.invalidate_measure_chain(slot)
    self.dirty = self.dirty | dirty_layout | dirty_paint
    self.mutated_since_accept = true
  }
  self.mark_slot_hit_dirty(slot)
  true
}

///|
/// Text content change. Inside a Relayout Boundary this re-shapes exactly one node and
/// leaves every sibling rect untouched; otherwise it invalidates upwards like `reconcile`.
pub fn Scene::set_text(self : Scene, id : StableId, text : String) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  guard self.kinds[slot] is Text else { return false }
  if self.texts[slot] == text {
    return false
  }
  self.apply_slot_text(slot, text)
  self.reclip_code_spans(slot)
  self.mark_slot_layout_dirty(slot)
  self.dirty = self.dirty | dirty_paint
  self.mutated_since_accept = true
  true
}

///|
/// Re-derive `code_spans[slot]` from the unclipped source against the CURRENT text, which is
/// the invariant `reconcile` establishes by clipping `(text, spans)` together in one step.
///
/// Shortening the text can otherwise leave a span reaching past its end or splitting a
/// surrogate pair, and clipping only at `set_code_spans` time would make the result depend on
/// whether the frontend set the text or the spans first.
fn Scene::reclip_code_spans(self : Scene, slot : Int32) -> Unit {
  // Through the cold key gate: after a `reconcile` that was never synced, a raw entry left
  // from an earlier `set_code_spans` has been superseded by the arena's own spans, and the
  // rebuild is what drops it.
  let raw = match self.cold_key_index() {
    // A node whose spans arrived through `reconcile` has no raw entry; its stored spans were
    // clipped against the OLD text, so they are the best source available and re-clipping
    // them is still strictly closer to `reconcile` than leaving them out of range.
    Some(scold) =>
      match
        scold.raw_code_spans.get(
          pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }),
        ) {
        Some(spans) => Some(spans)
        None => self.code_spans[slot]
      }
    None => self.code_spans[slot]
  }
  let _ = self.apply_slot_code_spans(
    slot,
    raw.map(s => checked_spans(self.texts[slot], s)),
  )
}

///|
/// Text style change. A colour-only change is pure paint; `font_size_pt` / `wrap` are
/// layout inputs (they are exactly what `write_node_fields` treats as such).
pub fn Scene::set_text_style(
  self : Scene,
  id : StableId,
  style : TextStyle,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  guard self.kinds[slot] is Text else { return false }
  let old = self.text_styles[slot]
  if old == style {
    return false
  }
  let layout_changed = old.font_size_pt != style.font_size_pt ||
    old.wrap != style.wrap
  self.apply_slot_text_style(slot, style)
  if layout_changed {
    self.mark_slot_layout_dirty(slot)
    self.dirty = self.dirty | dirty_paint
    self.mutated_since_accept = true
  } else {
    // A colour-only change must NOT retire the shape: `write_node_fields` keeps it too
    // (only a `code_spans` change retires, because per-span colours live in the host shape),
    // and retiring here would leave `shaped[slot] = None` with no re-shape scheduled.
    self.mark_slot_paint_dirty(slot)
  }
  true
}

///|
pub fn Scene::set_code_spans(
  self : Scene,
  id : StableId,
  spans : Array[TextSpan]?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  guard self.kinds[slot] is Text else { return false }
  // Keep the unclipped input so a later `set_text` can re-derive the clipped result; without
  // it, spans aimed at text that has not arrived yet would be lost for good.
  let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
  match spans {
    // Through the cold key gate like every other writer: a `reconcile` that was never synced
    // has to drop its superseded raw spans BEFORE this one is recorded, or the next lazy
    // rebuild would wipe the entry this call just made.
    Some(s) => self.ensure_cold_key_index().raw_code_spans[pk] = s
    None =>
      match self.cold_key_index() {
        Some(scold) => scold.raw_code_spans.remove(pk)
        None => ()
      }
  }
  let checked = spans.map(s => checked_spans(self.texts[slot], s))
  if !self.apply_slot_code_spans(slot, checked) {
    return false
  }
  self.mark_slot_layout_dirty(slot)
  self.dirty = self.dirty | dirty_paint
  self.mutated_since_accept = true
  true
}

///|
pub fn Scene::set_action(
  self : Scene,
  id : StableId,
  scope : Int32,
  action : Int32,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  if self.action_scope[slot] == scope && self.action_slot[slot] == action {
    return false
  }
  self.apply_slot_action(slot, scope, action)
  // `AcceptedKeymapNode` carries `action_scope` / `action_slot`.
  self.keymap_dirty = true
  self.mark_slot_paint_dirty(slot)
  self.mark_slot_hit_dirty(slot)
  true
}

///|
pub fn Scene::set_control_flags(
  self : Scene,
  id : StableId,
  flags : UInt32,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  let old = self.control_flags[slot]
  if old == flags {
    return false
  }
  // `ctrl_editable_text` and `ctrl_virtual_list` are measurement inputs.
  let layout_changed = (old & ctrl_editable_text) !=
    (flags & ctrl_editable_text) ||
    (old & ctrl_virtual_list) != (flags & ctrl_virtual_list)
  self.apply_slot_control_flags(slot, flags)
  if (old & ctrl_disabled) != (flags & ctrl_disabled) {
    // `publish_keymap_dfs` drops the bindings and `scope_dismissible` of a disabled node.
    self.keymap_dirty = true
  }
  let _ = self.sync_slot_state_and_resolve(slot)
  if layout_changed {
    self.invalidate_measure_chain(slot)
    self.dirty = self.dirty | dirty_layout
  }
  self.mark_slot_paint_dirty(slot)
  self.mark_slot_hit_dirty(slot)
  true
}

///|
/// Link an outer `ctrl_text_input` box to the inner `Text` child whose origin
/// `AcceptedHitEntry::text_origin_*` freezes.
pub fn Scene::set_text_target(
  self : Scene,
  owner : StableId,
  target : StableId,
) -> Bool {
  guard self.is_valid(owner) else { return false }
  guard self.is_valid(target) && self.parents[target.idx] == owner.idx else {
    return false
  }
  if self.text_slot[owner.idx] == target.idx {
    return false
  }
  self.text_slot[owner.idx] = target.idx
  // Paint too, so a frontend that only wakes on paint / layout / scroll still presents it:
  // `dirty_hit` alone records snapshot staleness and never asks for a frame.
  self.mark_slot_paint_dirty(owner.idx)
  self.mark_slot_hit_dirty(owner.idx)
  true
}

///|
/// Direct presentation and extension writes by `StableId`, for a frontend that
/// writes the `Scene` without `FrameArena::reconcile` (the Signal driver's
/// extension slot). `reconcile` fills the same cold tables through
/// `sync_springs_after_reconcile` / `sync_ext_after_reconcile`; a scene is
/// written through one path or the other, never both.
///
/// Entries are keyed by the packed `StableId`, generation included, so a freed
/// slot reused by a new node never inherits them; `prune_direct_ext` drops the
/// dead ones.

///|
/// Sets the presentation transform of `id` and its state deltas, or clears both
/// when the style is identity and there are no deltas.
pub fn Scene::set_node_transform(
  self : Scene,
  id : StableId,
  style : TransformStyle,
  deltas : Array[TransformDelta],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let clean = style.sanitize()
  let pk = pack_stable_id(id)
  if clean.is_identity() && deltas.is_empty() {
    guard self.cold is Some({ springs: Some(st), .. }) &&
      (st.base_xforms.contains(pk) || st.xform_deltas.contains(pk)) else {
      return false
    }
    st.base_xforms.remove(pk)
    st.xform_deltas.remove(pk)
  } else {
    let st = self.ensure_cold().ensure_springs()
    st.base_xforms[pk] = clean
    if deltas.is_empty() {
      st.xform_deltas.remove(pk)
    } else {
      st.xform_deltas[pk] = deltas.copy()
    }
  }
  self.mark_slot_paint_dirty(id.idx)
  self.mark_slot_hit_dirty(id.idx)
  true
}

///|
/// Sets the springs declared on `id`, last one per property winning; an empty
/// array removes them, and the channels they drive stop at the next
/// `sync_spring_targets`.
pub fn Scene::set_node_springs(
  self : Scene,
  id : StableId,
  specs : Array[SpringSpec],
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  if specs.is_empty() {
    guard self.cold is Some({ springs: Some(st), .. }) && st.specs.contains(pk) else {
      return false
    }
    st.specs.remove(pk)
  } else {
    let dedup : Array[SpringSpec] = []
    for s in specs {
      let clean : SpringSpec = { ..s, config: s.config.sanitize(), }
      let tag = spring_prop_tag(s.prop)
      match dedup.search_by(d => spring_prop_tag(d.prop) == tag) {
        Some(j) => dedup[j] = clean
        None => dedup.push(clean)
      }
    }
    self.ensure_cold().ensure_springs().specs[pk] = dedup
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
/// Sets the icon `id` draws, tinted `tint`, or removes it with `None`.
pub fn Scene::set_node_icon(
  self : Scene,
  id : StableId,
  icon : (IconSource, @nb.Color)?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  match icon {
    Some((source, tint)) => {
      let ext = self.ensure_cold().ensure_ext()
      // A resolved id belongs to the source it was resolved for.
      if !(ext.icon_sources.get(pk) is Some(old) && old == source) {
        ext.resolved_icons.remove(pk)
      }
      ext.icon_sources[pk] = source
      let ts = self.text_styles[id.idx]
      self.text_styles[id.idx] = { ..ts, color: tint, }
    }
    None => {
      guard self.cold is Some({ ext: Some(ext), .. }) &&
        ext.icon_sources.contains(pk) else {
        return false
      }
      ext.icon_sources.remove(pk)
      ext.resolved_icons.remove(pk)
    }
  }
  self.recount_ext_nodes()
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
/// Sets the offscreen surface `id` shows, or removes it with `None`.
pub fn Scene::set_node_surface(
  self : Scene,
  id : StableId,
  spec : SurfaceSpec?,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let pk = pack_stable_id(id)
  match spec {
    Some(s) => self.ensure_cold().ensure_ext().surface_specs[pk] = s
    None => {
      guard self.cold is Some({ ext: Some(ext), .. }) &&
        ext.surface_specs.contains(pk) else {
        return false
      }
      ext.surface_specs.remove(pk)
    }
  }
  self.recount_ext_nodes()
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
/// Recounts the nodes that need the extended encoder: rounded clips, icons and
/// surfaces, each node once.
fn Scene::recount_ext_nodes(self : Scene) -> Unit {
  let mut total = 0
  for s = 0; s < self.alive.length(); s = s + 1 {
    if self.alive[s] && (self.control_flags[s] & ctrl_clip_rounded) != 0U {
      total = total + 1
    }
  }
  guard self.cold is Some({ ext: Some(ext), .. }) else {
    if total > 0 {
      self.ensure_cold().ensure_ext().ext_node_count = total
    }
    return
  }
  for pk, _ in ext.icon_sources {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) &&
      (self.control_flags[id.idx] & ctrl_clip_rounded) == 0U {
      total = total + 1
    }
  }
  for pk, _ in ext.surface_specs {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) &&
      (self.control_flags[id.idx] & ctrl_clip_rounded) == 0U &&
      !ext.icon_sources.contains(pk) {
      total = total + 1
    }
  }
  ext.ext_node_count = total
}

///|
/// Drops the direct-write entries of nodes freed since, so a reused slot starts
/// clean, and recounts the extended nodes (a rounded clip set through
/// `set_control_flags` counts too). Once per staged frame, before encoding.
pub fn Scene::prune_direct_ext(self : Scene) -> Unit {
  if self.cold is Some(scold) {
    self.prune_direct_cold(scold)
  }
  self.recount_ext_nodes()
}

///|
fn Scene::prune_direct_cold(self : Scene, scold : SceneColdState) -> Unit {
  if scold.springs is Some(st) {
    let dead : Array[UInt64] = []
    for pk, _ in st.base_xforms {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk, _ in st.xform_deltas {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk, _ in st.specs {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk in dead {
      st.base_xforms.remove(pk)
      st.xform_deltas.remove(pk)
      st.specs.remove(pk)
    }
    self.sweep_spring_reconcile_invariants(st)
    st.prune_dead_channels(self)
  }
  if scold.ext is Some(ext) {
    let dead : Array[UInt64] = []
    for pk, _ in ext.icon_sources {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk, _ in ext.surface_specs {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk, _ in ext.resolved_icons {
      if !self.is_valid(unpack_stable_id(pk)) {
        dead.push(pk)
      }
    }
    for pk in dead {
      ext.icon_sources.remove(pk)
      ext.surface_specs.remove(pk)
      ext.resolved_icons.remove(pk)
    }
  }
}

///|
/// The presentation half of a refused submit, for a frontend that settles an
/// `Accepted` answer with `on_submit_result_presented` and every other one
/// with `on_submit_result`: drops the springs and extended clips the refused
/// packet carried. `Retry` keeps them, because the same frozen packet is sent
/// again and may still be accepted; `Accepted` is not a refusal.
pub fn Scene::discard_presented_on_refusal(
  self : Scene,
  res : SubmitResult,
) -> Unit {
  guard !(res is Accepted || res is Retry) else { return }
  self.discard_springs_submitted()
  self.discard_ext_candidates()
}

///|
/// The icon id resolved for `id`'s icon, `None` while it draws as a
/// placeholder.
pub fn Scene::resolved_icon_id(self : Scene, id : StableId) -> UInt32? {
  match self.cold {
    Some({ ext: Some(ext), .. }) => ext.resolved_icons.get(pack_stable_id(id))
    _ => None
  }
}
