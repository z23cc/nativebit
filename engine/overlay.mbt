///|
/// Pure-integer Overlay stack flags (`docs/phase2-batch2-spec.md` §2.3, zero closures / R1-R3).
pub let layer_flag_stack_root : UInt32 = 1U

///|
pub let layer_flag_layer : UInt32 = 2U

///|
pub let layer_flag_modal : UInt32 = 4U

///|
pub let layer_flag_exiting : UInt32 = 8U

///|
pub let layer_flag_topmost : UInt32 = 16U

///|
pub let layer_flag_dismiss_outside : UInt32 = 32U

///|
/// A layer that only paints (a tooltip): it publishes no hits and takes no part in the
/// outside-click check, so pointer input reaches whatever lies beneath it.
pub let layer_flag_passive : UInt32 = 64U

///|
/// Pure declarative anchor placement direction (`docs/phase2-batch2-spec.md` §2.3).
#derive(Eq, Debug)
pub(all) enum Placement {
  BottomStart
  BottomEnd
  TopStart
  TopEnd
  RightStart
  RightEnd
  LeftStart
  LeftEnd
  Center
  ViewportOffset(Float, Float)
}

///|
/// Pure value specification for positioning a single overlay layer.
#derive(Eq, Debug)
pub(all) struct AnchorSpec {
  anchor_key : UInt64
  placement : Placement
  gap_pt : Float
  margin_pt : Float
  drag_dx : Float
  drag_dy : Float
}

///|
pub fn AnchorSpec::centered(margin_pt~ : Float = 8.0) -> AnchorSpec {
  {
    anchor_key: 0UL,
    placement: Center,
    gap_pt: 0.0,
    margin_pt,
    drag_dx: 0.0,
    drag_dy: 0.0,
  }
}

///|
/// Pure result of `place(...)`: final clamped rect plus flip / constrained-axis indicators.
/// `max_main >= 0.0` (or `max_cross >= 0.0`) signals the layer exceeded available viewport
/// space along that axis and requires a single constrained Pass #2 re-layout.
#derive(Eq, Debug)
pub(all) struct PlaceResult {
  rect : @nb.Rect
  flipped : Bool
  max_main : Float
  max_cross : Float
}

///|
/// Pure outcome of top-down outside-click check against `accepted_layers`.
#derive(Eq, Debug)
pub(all) enum OutsideClickResult {
  PassThrough
  InsideOverlay
  BlockedByModal
  DismissOutside(StableId, Int32, Int32)
}

///|
priv struct ArenaOverlayMeta {
  flags : UInt32
  logical_parent_key : UInt64
  anchor : AnchorSpec
}

///|
priv struct LiveLayerEntry {
  id : StableId
  key : UInt64
  flags : UInt32
  logical_parent_layer : Int32
  anchor : AnchorSpec
  action_scope : Int32
  action_slot : Int32
  mut intrinsic_w : Float
  mut intrinsic_h : Float
  mut placed_rect : @nb.Rect
  mut anchor_rect : @nb.Rect
  mut has_anchor_rect : Bool
}

///|
priv struct AcceptedLayerEntry {
  id : StableId
  layer_idx : Int32
  flags : UInt32
  logical_parent_layer : Int32
  rect : @nb.Rect
  anchor_id : StableId
  anchor_rect : @nb.Rect
  has_anchor_rect : Bool
  anchor_presented_rect : @nb.Rect
  has_anchor_presented : Bool
  clipped_regions : Array[@nb.Rect]
  clipped_region_ids : Array[StableId]
  action_scope : Int32
  action_slot : Int32
}

///|
fn clamp_range_f(v : Float, lo : Float, hi : Float) -> Float {
  if hi < lo {
    lo
  } else if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// Pure deterministic anchor placement (`docs/phase2-batch2-spec.md` §2.3):
/// preferred side -> flip if opposite side has strictly more space -> cross-axis shift clamp
/// -> report `max_main` / `max_cross` when still too large for viewport.
pub fn place(
  anchor : @nb.Rect,
  size_w : Float,
  size_h : Float,
  viewport : @nb.Rect,
  placement : Placement,
  gap_pt~ : Float = 4.0,
  margin_pt~ : Float = 8.0,
) -> PlaceResult {
  let w_raw = max_f(0.0, @nb.sanitize_float(size_w))
  let h_raw = max_f(0.0, @nb.sanitize_float(size_h))
  let gap = max_f(0.0, @nb.sanitize_float(gap_pt))
  let m_raw = max_f(0.0, @nb.sanitize_float(margin_pt))
  let vp_x = @nb.sanitize_float(viewport.x)
  let vp_y = @nb.sanitize_float(viewport.y)
  let vp_w = max_f(0.0, @nb.sanitize_float(viewport.w))
  let vp_h = max_f(0.0, @nb.sanitize_float(viewport.h))
  let mx = if m_raw * 2.0 <= vp_w { m_raw } else { vp_w * 0.5 }
  let my = if m_raw * 2.0 <= vp_h { m_raw } else { vp_h * 0.5 }
  let vx0 = vp_x + mx
  let vx1 = vp_x + vp_w - mx
  let vy0 = vp_y + my
  let vy1 = vp_y + vp_h - my
  let avail_w = max_f(0.0, vx1 - vx0)
  let avail_h = max_f(0.0, vy1 - vy0)

  match placement {
    Center => {
      let max_cross : Float = if w_raw > avail_w { avail_w } else { -1.0 }
      let max_main : Float = if h_raw > avail_h { avail_h } else { -1.0 }
      let eff_w = if max_cross >= 0.0 { max_cross } else { w_raw }
      let eff_h = if max_main >= 0.0 { max_main } else { h_raw }
      let x = clamp_range_f(vx0 + (avail_w - eff_w) * 0.5, vx0, vx1 - eff_w)
      let y = clamp_range_f(vy0 + (avail_h - eff_h) * 0.5, vy0, vy1 - eff_h)
      {
        rect: @nb.Rect::new(x, y, eff_w, eff_h),
        flipped: false,
        max_main,
        max_cross,
      }
    }
    ViewportOffset(ox, oy) => {
      let max_cross : Float = if w_raw > avail_w { avail_w } else { -1.0 }
      let max_main : Float = if h_raw > avail_h { avail_h } else { -1.0 }
      let eff_w = if max_cross >= 0.0 { max_cross } else { w_raw }
      let eff_h = if max_main >= 0.0 { max_main } else { h_raw }
      let x = clamp_range_f(@nb.sanitize_float(ox), vx0, vx1 - eff_w)
      let y = clamp_range_f(@nb.sanitize_float(oy), vy0, vy1 - eff_h)
      {
        rect: @nb.Rect::new(x, y, eff_w, eff_h),
        flipped: false,
        max_main,
        max_cross,
      }
    }
    BottomStart | BottomEnd | TopStart | TopEnd => {
      let prefer_bottom = placement is BottomStart || placement is BottomEnd
      let align_end = placement is BottomEnd || placement is TopEnd
      let ax = @nb.sanitize_float(anchor.x)
      let ay = @nb.sanitize_float(anchor.y)
      let aw = max_f(0.0, @nb.sanitize_float(anchor.w))
      let ah = max_f(0.0, @nb.sanitize_float(anchor.h))
      let space_below = clamp_range_f(vy1 - (ay + ah + gap), 0.0, avail_h)
      let space_above = clamp_range_f(ay - gap - vy0, 0.0, avail_h)
      let avail_pref = if prefer_bottom { space_below } else { space_above }
      let avail_opp = if prefer_bottom { space_above } else { space_below }
      let flipped = h_raw > avail_pref && avail_opp > avail_pref
      let use_bottom = if flipped { !prefer_bottom } else { prefer_bottom }
      let avail_main = if use_bottom { space_below } else { space_above }
      let max_main : Float = if h_raw > avail_main { avail_main } else { -1.0 }
      let eff_h = if max_main >= 0.0 { max_main } else { h_raw }
      let max_cross : Float = if w_raw > avail_w { avail_w } else { -1.0 }
      let eff_w = if max_cross >= 0.0 { max_cross } else { w_raw }
      let raw_y = if use_bottom { ay + ah + gap } else { ay - gap - eff_h }
      let y = clamp_range_f(raw_y, vy0, vy1 - eff_h)
      let raw_x = if align_end { ax + aw - eff_w } else { ax }
      let x = clamp_range_f(raw_x, vx0, vx1 - eff_w)
      { rect: @nb.Rect::new(x, y, eff_w, eff_h), flipped, max_main, max_cross, }
    }
    RightStart | RightEnd | LeftStart | LeftEnd => {
      let prefer_right = placement is RightStart || placement is RightEnd
      let align_end = placement is RightEnd || placement is LeftEnd
      let ax = @nb.sanitize_float(anchor.x)
      let ay = @nb.sanitize_float(anchor.y)
      let aw = max_f(0.0, @nb.sanitize_float(anchor.w))
      let ah = max_f(0.0, @nb.sanitize_float(anchor.h))
      let space_right = clamp_range_f(vx1 - (ax + aw + gap), 0.0, avail_w)
      let space_left = clamp_range_f(ax - gap - vx0, 0.0, avail_w)
      let avail_pref = if prefer_right { space_right } else { space_left }
      let avail_opp = if prefer_right { space_left } else { space_right }
      let flipped = w_raw > avail_pref && avail_opp > avail_pref
      let use_right = if flipped { !prefer_right } else { prefer_right }
      let avail_main = if use_right { space_right } else { space_left }
      let max_main : Float = if w_raw > avail_main { avail_main } else { -1.0 }
      let eff_w = if max_main >= 0.0 { max_main } else { w_raw }
      let max_cross : Float = if h_raw > avail_h { avail_h } else { -1.0 }
      let eff_h = if max_cross >= 0.0 { max_cross } else { h_raw }
      let raw_x = if use_right { ax + aw + gap } else { ax - gap - eff_w }
      let x = clamp_range_f(raw_x, vx0, vx1 - eff_w)
      let raw_y = if align_end { ay + ah - eff_h } else { ay }
      let y = clamp_range_f(raw_y, vy0, vy1 - eff_h)
      { rect: @nb.Rect::new(x, y, eff_w, eff_h), flipped, max_main, max_cross, }
    }
  }
}

///|
/// Mark the `FrameArena` root as a permanent `layer_stack` root (child 0 = main, 1..k = overlays).
pub fn FrameArena::set_layer_stack_root(self : FrameArena, idx : Int32) -> Unit {
  if idx >= 0 && idx < self.kinds.length() {
    let cold = self.ensure_cold()
    cold.is_layer_stack_root = true
  }
}

///|
/// Attach pure-value overlay layer metadata onto a layer root child in `FrameArena`.
pub fn FrameArena::set_overlay_layer(
  self : FrameArena,
  idx : Int32,
  flags : UInt32,
  logical_parent_key : UInt64,
  anchor : AnchorSpec,
) -> Unit {
  if idx >= 0 && idx < self.kinds.length() {
    let cold = self.ensure_cold()
    cold.overlay_meta[idx] = {
      flags: flags | layer_flag_layer,
      logical_parent_key,
      anchor,
    }
  }
}

///|
/// Return `true` when the current `Scene` root is an ordered `layer_stack`.
pub fn Scene::has_layer_stack(self : Scene) -> Bool {
  match self.cold {
    Some(c) => c.has_layer_stack
    None => false
  }
}

///|
/// Return child 0 (`main` root) when `has_layer_stack`, or `self.root` otherwise.
pub fn Scene::layer_main_root(self : Scene) -> StableId {
  guard self.is_valid(self.root) else { return StableId::invalid() }
  if self.has_layer_stack() {
    let c0 = self.first_child[self.root.idx]
    if c0 >= 0 && c0 < self.alive.length() && self.alive[c0] {
      { idx: c0, gen: self.slot_gen[c0], }
    } else {
      StableId::invalid()
    }
  } else {
    self.root
  }
}

///|
/// Return the active `inert_floor` layer index (0 = main interactive; >0 = modal blocks below).
pub fn Scene::inert_floor(self : Scene) -> Int32 {
  match self.cold {
    Some(c) => if c.has_layer_stack { c.inert_floor } else { 0 }
    None => 0
  }
}

///|
/// Return the layer ordinal (`0` = main, `1..k` = overlays) owning `id`, or `-1` if root/invalid/no stack.
pub fn Scene::layer_index_of(self : Scene, id : StableId) -> Int32 {
  if !self.is_valid(id) || !self.is_valid(self.root) {
    return -1
  }
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return -1
  }
  if id.idx == self.root.idx {
    return -1
  }
  let mut cur = id.idx
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && steps < limit {
    let p = self.parents[cur]
    if p == self.root.idx {
      for i = 0; i < scold.layers.length(); i = i + 1 {
        if scold.layers[i].id.idx == cur &&
          scold.layers[i].id.gen == self.slot_gen[cur] {
          return i
        }
      }
      return -1
    }
    cur = p
    steps = steps + 1
  }
  -1
}

///|
fn Scene::is_layer_idx_exiting(self : Scene, layer_idx : Int32) -> Bool {
  match self.cold {
    Some(c) if c.has_layer_stack &&
      layer_idx >= 0 &&
      layer_idx < c.layers.length() =>
      (c.layers[layer_idx].flags & layer_flag_exiting) != 0U
    _ => false
  }
}

///|
/// Unified live eligibility check: interactive iff layer >= `inert_floor` and not `Exiting`.
pub fn Scene::is_node_interactive_in_stack(self : Scene, id : StableId) -> Bool {
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return true
  }
  let li = self.layer_index_of(id)
  if li < 0 || li >= scold.layers.length() {
    return false
  }
  li >= scold.inert_floor && (scold.layers[li].flags & layer_flag_exiting) == 0U
}

///|
fn Scene::is_slot_interactive_in_stack(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  self.is_node_interactive_in_stack({ idx: slot, gen: self.slot_gen[slot], })
}

///|
/// One layer root's declaration, in stack order (child 0 is `main`). The Elm runtime
/// collects these from `FrameArena` overlay metadata; the Signal layer stack builds them
/// on each commit. Both feed the same `apply_layer_decls`.
pub(all) struct LayerDecl {
  flags : UInt32
  logical_parent_key : UInt64
  anchor : AnchorSpec
}

///|
/// Synchronize overlay stack metadata right after `reconcile`, clearing stale hover /
/// capture / inertia / settle / exiting-focus from newly inerted or exiting layers.
fn Scene::sync_overlay_after_reconcile(
  self : Scene,
  arena : FrameArena,
  scold : SceneColdState,
) -> Unit {
  let is_stack = match arena.cold {
    Some(ac) =>
      ac.is_layer_stack_root && arena.root >= 0 && self.is_valid(self.root)
    None => false
  }
  if !is_stack {
    scold.layers.clear()
    scold.has_layer_stack = false
    scold.inert_floor = 0
    return
  }
  let ac = match arena.cold {
    Some(a) => a
    None => return
  }
  let decls : Array[LayerDecl] = []
  let mut ac_child = arena.first_child[arena.root]
  while ac_child >= 0 {
    decls.push(
      match ac.overlay_meta.get(ac_child) {
        Some(m) =>
          {
            flags: m.flags,
            logical_parent_key: m.logical_parent_key,
            anchor: m.anchor,
          }
        None =>
          {
            flags: 0U,
            logical_parent_key: 0UL,
            anchor: AnchorSpec::centered(),
          }
      },
    )
    ac_child = arena.next_sibling[ac_child]
  }
  self.apply_layer_decls(scold, decls)
}

///|
/// The layer core shared by the Elm and Signal frontends: rebuild the live layer table
/// from the root's children paired with `decls` (stack order, stopping at the shorter),
/// recompute `inert_floor`, retire focus and transfer restore records out of layers that
/// just started exiting, and strip hover, capture, inertia, settle and accepted hits that
/// fell below the floor or into an exiting layer.
fn Scene::apply_layer_decls(
  self : Scene,
  scold : SceneColdState,
  decls : Array[LayerDecl],
) -> Unit {
  let prev_exiting : Map[UInt64, Bool] = Map([])
  let prev_placed : Map[UInt64, (Float, Float, @nb.Rect, @nb.Rect, Bool)] = Map([],
  )
  for l in scold.layers {
    let pk = pack_stable_id(l.id)
    prev_exiting[pk] = (l.flags & layer_flag_exiting) != 0U
    prev_placed[pk] = (
      l.intrinsic_w,
      l.intrinsic_h,
      l.placed_rect,
      l.anchor_rect,
      l.has_anchor_rect,
    )
  }
  scold.layers.clear()
  scold.has_layer_stack = true
  let mut sc_child = self.first_child[self.root.idx]
  let mut floor = 0
  let mut layer_idx = 0
  while layer_idx < decls.length() && sc_child >= 0 {
    let cid : StableId = { idx: sc_child, gen: self.slot_gen[sc_child], }
    let pk = pack_stable_id(cid)
    let { flags, logical_parent_key: lp_key, anchor, } = decls[layer_idx]
    let mut lp_idx = -1
    if lp_key != 0UL {
      for pi = 0; pi < scold.layers.length(); pi = pi + 1 {
        if scold.layers[pi].key == lp_key {
          lp_idx = pi
        }
      }
    }
    let (iw, ih, pr, ar, har) = match prev_placed.get(pk) {
      Some(t) => t
      None => (0.0, 0.0, @nb.Rect::zero(), @nb.Rect::zero(), false)
    }
    scold.layers.push({
      id: cid,
      key: self.keys[sc_child],
      flags,
      logical_parent_layer: lp_idx,
      anchor,
      action_scope: self.action_scope[sc_child],
      action_slot: self.action_slot[sc_child],
      intrinsic_w: iw,
      intrinsic_h: ih,
      placed_rect: pr,
      anchor_rect: ar,
      has_anchor_rect: har,
    })
    if layer_idx > 0 &&
      (flags & layer_flag_modal) != 0U &&
      (flags & layer_flag_exiting) == 0U {
      floor = layer_idx
    }
    // Detect Open -> Exiting transition: release focus inside this layer and trigger Restore now!
    let was_exiting = match prev_exiting.get(pk) {
      Some(b) => b
      None => false
    }
    let now_exiting = (flags & layer_flag_exiting) != 0U
    if !was_exiting && now_exiting {
      if self.is_valid(self.focused_node) &&
        self.is_slot_in_subtree(self.focused_node.idx, sc_child) {
        // Refresh the node that held focus, not the layer root: only the focused node
        // itself carries the focus-visible state bit.
        let old_f = self.focused_node
        self.focused_node = StableId::invalid()
        self.focus_visible = false
        let _ = self.sync_slot_state_and_resolve(old_f.idx)
      }
      // Enqueue any saved restore target recorded while this layer was Open
      let kept : Array[(StableId, StableId)] = []
      for pair in scold.restore_scopes {
        let (sid, saved) = pair
        if sid == cid ||
          (self.is_valid(sid) && self.is_slot_in_subtree(sid.idx, sc_child)) {
          if saved.is_present() {
            scold.pending_restore_targets.push(saved)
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
    sc_child = self.next_sibling[sc_child]
    layer_idx = layer_idx + 1
  }
  scold.inert_floor = floor

  // Prune dead anchor_lost notifications so re-mounted layers get fresh notifications.
  let dead_al : Array[UInt64] = []
  for pk, _ in scold.anchor_lost_notified {
    let mut alive_match = false
    for l in scold.layers {
      if pack_stable_id(l.id) == pk {
        alive_match = true
        break
      }
    }
    if !alive_match {
      dead_al.push(pk)
    }
  }
  for pk in dead_al {
    scold.anchor_lost_notified.remove(pk)
  }

  // Immediately clear pointer capture, hover, scroll inertia/settle, and exiting focus on inert layers!
  if self.is_valid(self.captured_pointer) &&
    !self.is_node_interactive_in_stack(self.captured_pointer) {
    let old_cap = self.captured_pointer
    self.captured_pointer = StableId::invalid()
    self.captured_seq_id = 0U
    self.pointer_in_captured = false
    let _ = self.sync_slot_state_and_resolve(old_cap.idx)
  }
  if self.is_valid(self.hovered_node) &&
    !self.is_node_interactive_in_stack(self.hovered_node) {
    let _ = self.set_hovered(StableId::invalid())
  }
  if self.is_valid(self.inertia_target) &&
    !self.is_node_interactive_in_stack(self.inertia_target) {
    self.inertia_target = StableId::invalid()
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_last_ns = 0UL
  }
  if self.precise_settle_slot >= 0 &&
    !self.is_slot_interactive_in_stack(self.precise_settle_slot) {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
  }
  if self.is_valid(self.focused_node) {
    let fli = self.layer_index_of(self.focused_node)
    if fli >= 0 && self.is_layer_idx_exiting(fli) {
      let old_f = self.focused_node
      self.focused_node = StableId::invalid()
      self.focus_visible = false
      let _ = self.sync_slot_state_and_resolve(old_f.idx)
    }
  }
  // Revoke accepted_hits entries belonging to newly inerted (< inert_floor) or Exiting layers
  // immediately on reconcile so Retry frames can NEVER leak wheel/hover/click/focus below a modal!
  if !self.accepted_hits.is_empty() {
    let mut pruned = false
    let kept_hits : Array[AcceptedHitEntry] = []
    for e in self.accepted_hits {
      if self.is_node_interactive_in_stack(e.id) {
        kept_hits.push(e)
      } else {
        pruned = true
      }
    }
    if pruned {
      self.accepted_hits.clear()
      for e in kept_hits {
        self.accepted_hits.push(e)
      }
      let _ = self.refresh_hover_presented()
    }
  }
}

///|
/// Specialized layout entry for an ordered `layer_stack` (`docs/phase2-batch2-spec.md` §2.3):
/// - Stack root is fixed to `(0, 0, vw, vh)`.
/// - Child 0 (`main`) runs the EXACT original root sizing (`layout_sized_root`), guaranteeing
///   identical Auto/Fixed/Pct sizing and zero remounts when overlays open/close.
/// - Children `1..k` run Pass #1 intrinsic layout inside `(vw, vh)`; final placement & bounded
///   Pass #2 (`<= 2` passes per layer) execute in `place_overlay_layers` after scroll/VL convergence.
pub fn[T : TextLayoutPort] Scene::layout_layer_stack(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  shaper : T,
) -> Unit {
  if !self.has_layer_stack() {
    self.layout(viewport_w_pt, viewport_h_pt, shaper)
    return
  }
  self.mutated_since_accept = true
  self.sync_font_epoch(shaper)
  self.flush_stale_shapes(shaper)
  guard self.is_valid(self.root) else { return }
  self.force_relayout_queue()
  self.layout_passes += 1
  // Rewrites every layer rect, so the frozen hit snapshot must be rebuilt.
  self.dirty = self.dirty | dirty_hit
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  let root = self.root.idx
  self.measure_cache[root].placed_nodes = 0UL
  // ADR-3: this pass places the root's children through `layout_sized_root`, which never
  // runs `layout_box`'s placement loop, so nothing here re-records how they are ordered.
  self.children_y_sorted[root] = false
  self.rects[root] = {
    x: 0.0,
    y: 0.0,
    w: vw,
    h: vh,
    content_w: vw,
    content_h: vh,
  }
  self.scroll_x[root] = 0.0
  self.scroll_y[root] = 0.0
  let mut c = self.first_child[root]
  let mut li = 0
  while c >= 0 {
    self.layout_sized_root(c, vw, vh, shaper)
    match self.cold {
      Some(scold) if li < scold.layers.length() => {
        let lr = self.rects[c]
        scold.layers[li].intrinsic_w = lr.w
        scold.layers[li].intrinsic_h = lr.h
      }
      _ => ()
    }
    c = self.next_sibling[c]
    li = li + 1
  }
}

///|
/// Position all non-`Exiting` overlay layers bottom-up AFTER scroll/VL/caret-reveal convergence
/// (runs even on SCROLL/PAINT-only frames so anchored popovers track scrolling with zero lag).
/// Returns once-per-layer-generation `AnchorLost` notifications `(layer_id, scope, slot)`.
pub fn[T : TextLayoutPort] Scene::place_overlay_layers(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  shaper : T,
) -> Array[(StableId, Int32, Int32)] {
  let lost : Array[(StableId, Int32, Int32)] = []
  let scold = match self.cold {
    Some(c) if c.has_layer_stack && self.is_valid(self.root) => c
    _ => return lost
  }
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  self.measure_cache[self.root.idx].placed_nodes = 0UL
  // Anchored layers move on scroll-only frames too, so every placement pass republishes.
  self.dirty = self.dirty | dirty_hit
  let vp = @nb.Rect::new(0.0, 0.0, vw, vh)

  for li = 1; li < scold.layers.length(); li = li + 1 {
    let layer = scold.layers[li]
    if !self.is_valid(layer.id) {
      continue
    }
    let slot = layer.id.idx
    // Exiting layers preserve their last placed position (no jump during exit) and never emit AnchorLost.
    if (layer.flags & layer_flag_exiting) != 0U {
      let cur_r = self.rects[slot]
      let px = layer.placed_rect.x
      let py = layer.placed_rect.y
      self.rects[slot] = { ..cur_r, x: px, y: py, }
      self.retire_child_order(slot)
      continue
    }

    let anchor = layer.anchor
    let mut anchor_rect = vp
    let mut has_anchor_rect = false
    if anchor.anchor_key != 0UL {
      let aid = self.find_unique_by_key(anchor.anchor_key)
      let anc_li = if aid.is_present() { self.layer_index_of(aid) } else { -1 }
      if aid.is_present() && anc_li >= 0 && anc_li < li {
        match self.abs_rect(aid) {
          Some(ar) => {
            anchor_rect = ar
            has_anchor_rect = true
          }
          None => ()
        }
      }
      if !has_anchor_rect {
        let pk = pack_stable_id(layer.id)
        if !scold.anchor_lost_notified.contains(pk) {
          scold.anchor_lost_notified[pk] = true
          lost.push((layer.id, layer.action_scope, layer.action_slot))
        }
        continue
      }
    }

    // Pass #1 intrinsic size (saved from layout_layer_stack so scroll-only frames can also
    // expand a previously constrained popover back up when scrolling frees viewport space).
    let r1 = self.rects[slot]
    let base_w = if layer.intrinsic_w > 0.0 || layer.intrinsic_h > 0.0 {
      layer.intrinsic_w
    } else {
      r1.w
    }
    let base_h = if layer.intrinsic_w > 0.0 || layer.intrinsic_h > 0.0 {
      layer.intrinsic_h
    } else {
      r1.h
    }
    let mut res = place(
      anchor_rect,
      base_w,
      base_h,
      vp,
      anchor.placement,
      gap_pt=anchor.gap_pt,
      margin_pt=anchor.margin_pt,
    )
    // Bounded Pass #2 strictly on this layer subtree when constrained size differs from current rect
    // (covers both initial shrink on tight viewport AND re-expansion when scrolling frees space).
    let target_w = clamp_range_f(res.rect.w, 0.0, vw)
    let target_h = clamp_range_f(res.rect.h, 0.0, vh)
    if res.max_main >= 0.0 ||
      res.max_cross >= 0.0 ||
      target_w != r1.w ||
      target_h != r1.h {
      self.layout_box(slot, 0.0, 0.0, target_w, target_h, vw, vh, shaper)
      let r2 = self.rects[slot]
      res = place(
        anchor_rect,
        r2.w,
        r2.h,
        vp,
        anchor.placement,
        gap_pt=anchor.gap_pt,
        margin_pt=anchor.margin_pt,
      )
    }

    // Apply clamped drag offset relative to base placed origin (never double-accumulates)
    let m_raw = max_f(0.0, @nb.sanitize_float(anchor.margin_pt))
    let mx = if m_raw * 2.0 <= vw { m_raw } else { vw * 0.5 }
    let my = if m_raw * 2.0 <= vh { m_raw } else { vh * 0.5 }
    let cur_r = self.rects[slot]
    let fx = clamp_range_f(
      res.rect.x + @nb.sanitize_float(anchor.drag_dx),
      mx,
      vw - mx - cur_r.w,
    )
    let fy = clamp_range_f(
      res.rect.y + @nb.sanitize_float(anchor.drag_dy),
      my,
      vh - my - cur_r.h,
    )
    self.rects[slot] = { ..cur_r, x: fx, y: fy, }
    self.retire_child_order(slot)
    layer.placed_rect = @nb.Rect::new(fx, fy, cur_r.w, cur_r.h)
    layer.anchor_rect = anchor_rect
    layer.has_anchor_rect = has_anchor_rect
  }
  lost
}

///|
/// Republish `accepted_hits` and `accepted_layers` strictly honoring `inert_floor` and
/// excluding `Exiting` layers (`docs/phase2-batch2-spec.md` §2.3).
/// Called ONLY by `element::Runtime` after `on_submit_result(Accepted, ...)` when `has_layer_stack`.
pub fn Scene::republish_layer_hits(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Unit {
  let scold = match self.cold {
    Some(c) if c.has_layer_stack && self.is_valid(self.root) => c
    _ => return
  }
  self.accepted_hits.clear()
  scold.accepted_layers.clear()
  scold.accepted_inert_floor = scold.inert_floor
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  let vp = @nb.Rect::new(0.0, 0.0, vw, vh)

  for li = 0; li < scold.layers.length(); li = li + 1 {
    let layer = scold.layers[li]
    if !self.is_valid(layer.id) {
      continue
    }
    let exiting = (layer.flags & layer_flag_exiting) != 0U
    let r = self.rects[layer.id.idx]
    let lrect = @nb.Rect::new(r.x, r.y, r.w, r.h)
    let hit_start = self.accepted_hits.length()
    if li >= scold.inert_floor &&
      !exiting &&
      (layer.flags & layer_flag_passive) == 0U {
      self.publish_node_snapshot(layer.id.idx, 0.0, 0.0, vp)
    }
    let hit_end = self.accepted_hits.length()
    let (clipped_regions, clipped_region_ids) = self.collect_layer_clipped_regions(
      layer.id.idx,
      hit_start,
      hit_end,
    )
    let anchor_id = if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
      self.find_unique_by_key(layer.anchor.anchor_key)
    } else {
      StableId::invalid()
    }
    let (anc_log_r, has_anc_log) = self.clipped_logical_anchor_rect(layer, vp)
    let layer_clipped = match lrect.intersect(vp) {
      Some(cr) => cr
      None => @nb.Rect::zero()
    }
    scold.accepted_layers.push({
      id: layer.id,
      layer_idx: li,
      flags: layer.flags,
      logical_parent_layer: layer.logical_parent_layer,
      rect: layer_clipped,
      anchor_id,
      anchor_rect: anc_log_r,
      has_anchor_rect: has_anc_log,
      anchor_presented_rect: @nb.Rect::zero(),
      has_anchor_presented: false,
      clipped_regions,
      clipped_region_ids,
      action_scope: layer.action_scope,
      action_slot: layer.action_slot,
    })
  }
  let _ = self.refresh_hover_presented()
}

///|
fn is_logical_descendant(
  layers : Array[AcceptedLayerEntry],
  candidate_idx : Int32,
  ancestor_layer_idx : Int32,
) -> Bool {
  let mut cur = candidate_idx
  let mut steps = 0
  let limit = layers.length()
  while cur >= 0 && cur < limit && steps < limit {
    let lp = layers[cur].logical_parent_layer
    if lp == ancestor_layer_idx {
      return true
    }
    cur = lp
    steps = steps + 1
  }
  false
}

///|
fn rect_contains_pt(r : @nb.Rect, x : Float, y : Float) -> Bool {
  r.w > 0.0 &&
  r.h > 0.0 &&
  x >= r.x &&
  x < r.x + r.w &&
  y >= r.y &&
  y < r.y + r.h
}

///|
fn Scene::collect_layer_clipped_regions(
  self : Scene,
  layer_slot : Int32,
  hit_start : Int32,
  hit_end : Int32,
) -> (Array[@nb.Rect], Array[StableId]) {
  let out_rects : Array[@nb.Rect] = []
  let out_ids : Array[StableId] = []
  let mut hi = hit_start
  let limit = if hit_end < self.accepted_hits.length() {
    hit_end
  } else {
    self.accepted_hits.length()
  }
  while hi < limit {
    // Skip synthetic transparent layer_stack wrapper when it has child hits (P2.11 §3.3).
    if hi == hit_start &&
      layer_slot >= 0 &&
      layer_slot < self.paints.length() &&
      self.paints[layer_slot] is None &&
      limit > hit_start + 1 {
      hi = hi + 1
      continue
    }
    let e = self.accepted_hits[hi]
    match e.rect.intersect(e.clip) {
      Some(cr) if cr.w > 0.0 && cr.h > 0.0 => {
        out_rects.push(cr)
        out_ids.push(e.id)
      }
      _ => ()
    }
    hi = hi + 1
  }
  (out_rects, out_ids)
}

///|
/// Compute the ancestor-clipped visible logical rectangle for an overlay anchor so
/// overflow-clipped invisible anchor portions never swallow outside-clicks.
fn Scene::clipped_logical_anchor_rect(
  self : Scene,
  layer : LiveLayerEntry,
  vp : @nb.Rect,
) -> (@nb.Rect, Bool) {
  if !layer.has_anchor_rect {
    return (@nb.Rect::zero(), false)
  }
  if layer.anchor.anchor_key != 0UL {
    let aid = self.find_unique_by_key(layer.anchor.anchor_key)
    if self.is_valid(aid) {
      let (ox, oy, _, anc_clip) = self.compose_chain_for_slot(
        aid.idx,
        Option::None,
        vp,
      )
      let lr = self.rects[aid.idx]
      let raw = @nb.Rect::new(
        Float::from_double(ox),
        Float::from_double(oy),
        lr.w,
        lr.h,
      )
      match raw.intersect(anc_clip) {
        Some(cr) if cr.w > 0.0 && cr.h > 0.0 => return (cr, true)
        _ => return (@nb.Rect::zero(), false)
      }
    }
  }
  match layer.anchor_rect.intersect(vp) {
    Some(cr) if cr.w > 0.0 && cr.h > 0.0 => (cr, true)
    _ => (@nb.Rect::zero(), false)
  }
}

///|
/// Exact clipped-region union check for an accepted layer (`docs/phase2-p210-spring-spec.md` §4.2):
/// tests the self-contained frozen clipped regions (`e.rect ∩ e.clip`) captured on `Accepted`,
/// completely immune to `accepted_hits` compaction when an earlier layer transitions to `Exiting`.
fn Scene::layer_clipped_union_contains(
  self : Scene,
  al : AcceptedLayerEntry,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  if !al.clipped_regions.is_empty() {
    for i = 0; i < al.clipped_regions.length(); i = i + 1 {
      if rect_contains_pt(al.clipped_regions[i], x_pt, y_pt) &&
        self.point_in_rclip_for_id(al.clipped_region_ids[i], x_pt, y_pt) {
        return true
      }
    }
    false
  } else {
    rect_contains_pt(al.rect, x_pt, y_pt) &&
    self.point_in_rclip_for_id(al.id, x_pt, y_pt)
  }
}

///|
/// An anchor can outlive a popup that closes and reopens within a batch.
pub fn Scene::has_accepted_popup_for(self : Scene, anchor : StableId) -> Bool {
  guard self.cold is Some(cold) && cold.has_layer_stack else { return false }
  for layer in cold.accepted_layers {
    if layer.anchor_id == anchor &&
      self.is_valid(layer.id) &&
      self.is_node_interactive_in_stack(layer.id) {
      return true
    }
  }
  false
}

///|
/// Top-down outside-click check against frozen `accepted_layers`, cross-checked against live
/// layer validity & `Exiting` state. Excludes the layer's exact accepted clipped union, any
/// open logical descendant layer's accepted clipped union, and the layer's logical/presented anchor rect.
pub fn Scene::check_outside_click_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> OutsideClickResult {
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return PassThrough
  }
  let layers = scold.accepted_layers
  if layers.length() <= 1 {
    if scold.inert_floor > 0 {
      return BlockedByModal
    }
    return PassThrough
  }
  for i = layers.length() - 1; i >= 1; i = i - 1 {
    let al = layers[i]
    // Accepted-snapshot floor check uses accepted layer_idx; live check uses live layer_idx!
    if al.layer_idx < scold.accepted_inert_floor {
      break
    }
    if (al.flags & (layer_flag_exiting | layer_flag_passive)) != 0U {
      continue
    }
    if !self.is_valid(al.id) {
      continue
    }
    let live_li = self.layer_index_of(al.id)
    if live_li < scold.inert_floor || self.is_layer_idx_exiting(live_li) {
      continue
    }
    // Hit inside self's exact accepted clipped region union?
    if self.layer_clipped_union_contains(al, x_pt, y_pt) {
      return InsideOverlay
    }
    // Hit inside any open live-interactive logical descendant layer (e.g. submenu)?
    for j = i + 1; j < layers.length(); j = j + 1 {
      let desc = layers[j]
      if (desc.flags & (layer_flag_exiting | layer_flag_passive)) == 0U &&
        self.is_valid(desc.id) &&
        self.is_node_interactive_in_stack(desc.id) &&
        is_logical_descendant(layers, j, al.layer_idx) &&
        self.layer_clipped_union_contains(desc, x_pt, y_pt) {
        return InsideOverlay
      }
    }
    // Hit inside this layer's logical or presented anchor rect (honoring frozen rounded clips)?
    let in_pres_anchor = al.has_anchor_presented &&
      rect_contains_pt(al.anchor_presented_rect, x_pt, y_pt) &&
      (
        !al.anchor_id.is_present() ||
        self.point_in_rclip_for_id(al.anchor_id, x_pt, y_pt)
      )
    let in_log_anchor = al.has_anchor_rect &&
      rect_contains_pt(al.anchor_rect, x_pt, y_pt) &&
      (if al.has_anchor_presented && al.anchor_rect != al.anchor_presented_rect {
        true
      } else {
        !al.anchor_id.is_present() ||
        self.point_in_rclip_for_id(al.anchor_id, x_pt, y_pt)
      })
    if in_log_anchor || in_pres_anchor {
      return InsideOverlay
    }
    // Outside! Check dismiss_outside first, then modal block.
    if (al.flags & layer_flag_dismiss_outside) != 0U {
      return DismissOutside(al.id, al.action_scope, al.action_slot)
    }
    if (al.flags & layer_flag_modal) != 0U {
      return BlockedByModal
    }
  }
  if scold.accepted_inert_floor > 0 || scold.inert_floor > 0 {
    return BlockedByModal
  }
  PassThrough
}

///|
/// Escape can follow the opening input before the modal has an accepted keymap.
/// Only its live dismiss binding is eligible during that interval.
pub fn Scene::unpublished_modal_dismiss(self : Scene) -> (Int32, Int32)? {
  guard self.cold is Some(cold) && cold.has_layer_stack && cold.inert_floor > 0 else {
    return None
  }
  let modal = cold.layers[cold.inert_floor]
  for layer in cold.accepted_layers {
    if layer.id == modal.id && (layer.flags & layer_flag_modal) != 0U {
      return None
    }
  }
  self.action_ref(modal.id)
}

///|
/// The root of the live modal at the floor while it is not yet published: the layer an
/// early Escape belongs to. Unlike `unpublished_modal_dismiss` it needs no action on the
/// root, so a frontend can resolve it by identity.
pub fn Scene::unpublished_modal(self : Scene) -> StableId? {
  guard self.cold is Some(cold) && cold.has_layer_stack && cold.inert_floor > 0 else {
    return None
  }
  let modal = cold.layers[cold.inert_floor]
  for layer in cold.accepted_layers {
    if layer.id == modal.id && (layer.flags & layer_flag_modal) != 0U {
      return None
    }
  }
  Some(modal.id)
}
