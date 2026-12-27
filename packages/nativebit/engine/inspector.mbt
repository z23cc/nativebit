///|
/// Pure-value read-only UI Inspector snapshot (`docs/phase2-p211-inspector-spec.md` §5.1).
/// Strictly R1/R2/R3 compliant (zero closures, zero user generics, zero native deps).
/// Completely unreachable from `examples/web_preview.wasm`.
#derive(Eq, Debug)
pub(all) struct InspectorNode {
  id : StableId
  key : UInt64
  parent_idx : Int32
  depth : Int32
  layer_idx : Int32
  exiting : Bool
  inert : Bool
  kind : NodeKindTag
  has_icon : Bool
  has_surface : Bool
  rounded_clip : Bool
  layout_rect : @nb.Rect
  /// Upright boxes in the window around the node and around its clip. Only where `turned` is `None`
  /// are they the shapes themselves.
  cover : @nb.Rect
  clip_cover : @nb.Rect
  turned : ShownNode?
  rclip_start : Int32
  rclip_len : Int32
  state_mask : UInt32
  control_flags : UInt32
  active_springs : Int32
  text_preview : String
}

///|
#derive(Eq, Debug)
pub(all) struct InspectorSnapshot {
  accepted_frame_id : UInt32
  stale : Bool
  negotiated_caps : UInt32
  node_count : Int32
  hit_count : Int32
  layer_count : Int32
  active_spring_count : Int32
  audit_hard_count : Int32
  skipped_effects : (Int32, Int32, Int32)
  audit_warn_count : Int32
  nodes : Array[InspectorNode]
  rclip_floats : Array[Float]
}

///|
/// Truncate `s` on a Unicode scalar codepoint boundary so the result has at most `max_cu`
/// UTF-16 code units (never splitting a surrogate pair).
pub fn truncate_utf16_codepoint_safe(s : String, max_cu : Int32) -> String {
  if max_cu <= 0 || s.length() <= max_cu {
    return s
  }
  let buf = StringBuilder()
  let mut used = 0
  for ch in s {
    let cu = if ch.to_int() > 0xFFFF { 2 } else { 1 }
    if used + cu > max_cu {
      break
    }
    buf.write_char(ch)
    used = used + cu
  }
  buf.to_string()
}

///|
/// Return a defensive deep copy of this snapshot so caller mutations on `nodes` / `rclip_floats`
/// can never alias or corrupt cached `Runtime` state.
pub fn InspectorSnapshot::clone(
  self : InspectorSnapshot,
  stale~ : Bool = self.stale,
) -> InspectorSnapshot {
  {
    ..self,
    stale,
    nodes: self.nodes.copy(),
    rclip_floats: self.rclip_floats.copy(),
  }
}

///|
pub fn InspectorSnapshot::with_stale(
  self : InspectorSnapshot,
  stale : Bool,
) -> InspectorSnapshot {
  self.clone(stale~)
}

///|
/// Pick the topmost visible non-`Exiting`, non-inert node at `(x_pt, y_pt)` strictly from the
/// frozen `InspectorSnapshot` (honoring turns, clips and frozen rounded clip chains).
pub fn InspectorSnapshot::pick_node_at(
  self : InspectorSnapshot,
  x_pt : Float,
  y_pt : Float,
) -> StableId {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.nodes.length() - 1; i >= 0; i = i - 1 {
    let n = self.nodes[i]
    if n.exiting || n.inert {
      continue
    }
    let is_at = match n.turned {
      Some(at) => at.contains(x, y)
      None =>
        point_in_rect(x, y, n.clip_cover) &&
        point_in_rect(x, y, n.cover) &&
        point_in_rclip_floats(
          self.rclip_floats,
          n.rclip_start,
          n.rclip_len,
          x,
          y,
        )
    }
    if is_at {
      return n.id
    }
  }
  StableId::invalid()
}

///|
fn Scene::collect_inspector_nodes_walk(
  self : Scene,
  slot : Int32,
  parent_idx : Int32,
  depth : Int32,
  has_stack : Bool,
  accepted_inert_floor : Int32,
  hit_by_pk : Map[UInt64, AcceptedHitEntry],
  rclip_of_opt : Map[UInt64, UInt32]?,
  spring_counts : Map[UInt64, Int32],
  out : Array[InspectorNode],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  let li = if has_stack { self.layer_index_of(id) } else { 0 }
  let exiting = has_stack && li >= 0 && self.is_layer_idx_exiting(li)
  let inert = has_stack && li >= 0 && li < accepted_inert_floor
  let layout_rect = match self.abs_rect(id) {
    Some(ar) => ar
    None => @nb.Rect::zero()
  }
  let hit = hit_by_pk.get(pk).map(e => e.shown())
  let (cover, clip_cover) = match hit {
    Some(at) => (at.window_rect(), window_clip(at.map.turn, at.clip))
    None => (self.unlisted_rect(id), @nb.Rect::zero())
  }
  let (rclip_start, rclip_len) = match rclip_of_opt {
    Some(m) =>
      match m.get(pk) {
        Some(packed) =>
          (
            (packed >> 4).reinterpret_as_int(),
            (packed & 0xFU).reinterpret_as_int(),
          )
        None => (0, 0)
      }
    None => (0, 0)
  }
  let active_springs = match spring_counts.get(pk) {
    Some(n) => n
    None => 0
  }
  let flags = self.control_flags[slot]
  let kind = self.kinds[slot]
  let text_preview = if kind is Text {
    truncate_utf16_codepoint_safe(self.texts[slot], 64)
  } else {
    ""
  }
  let my_idx = out.length()
  out.push({
    id,
    key: self.keys[slot],
    parent_idx,
    depth,
    layer_idx: li,
    exiting,
    inert,
    kind,
    has_icon: self.slot_has_icon(slot),
    has_surface: self.slot_has_surface(slot),
    rounded_clip: (flags & ctrl_clip_rounded) != 0U,
    layout_rect,
    cover,
    clip_cover,
    turned: hit.filter(at => at.map.turn is Some(_)),
    rclip_start,
    rclip_len,
    state_mask: self.state_masks[slot],
    control_flags: flags,
    active_springs,
    text_preview,
  })
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.collect_inspector_nodes_walk(
      c,
      my_idx,
      depth + 1,
      has_stack,
      accepted_inert_floor,
      hit_by_pk,
      rclip_of_opt,
      spring_counts,
      out,
    )
    c = self.next_sibling[c]
  }
}

///|
pub fn Scene::is_mutated_since_accept(self : Scene) -> Bool {
  self.mutated_since_accept || self.mutated_before
}

///|
/// Runs `act` and says whether it changed the tree or its keymap. `mark_dirty` alone changes neither.
/// What `act` reads of the scene is as stale as it was.
pub fn Scene::changes_in(self : Scene, act : () -> Unit) -> Bool {
  let before = self.mutated_before
  let mutated = self.mutated_since_accept
  let keymap_dirty = self.keymap_dirty
  self.mutated_before = before || mutated
  self.mutated_since_accept = false
  self.keymap_dirty = false
  act()
  let changed = self.mutated_since_accept || self.keymap_dirty
  self.mutated_before = before
  self.mutated_since_accept = self.mutated_since_accept || mutated
  self.keymap_dirty = self.keymap_dirty || keymap_dirty
  changed
}

///|
/// Says that the tree is ahead of the frame just accepted: it changed while the window took that.
pub fn Scene::mark_mutated(self : Scene) -> Unit {
  self.mutated_since_accept = true
}

///|
/// Pure read-only materialization of an immutable `InspectorSnapshot` at a clean `Accepted`
/// boundary (`docs/phase2-p211-inspector-spec.md` §5.1).
/// Never mutates `Scene` and never calls `ensure_cold()` / `ensure_springs()` / `ensure_ext()`.
pub fn Scene::capture_inspector_snapshot(
  self : Scene,
  base_packet : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
  host_caps : UInt32,
  stale~ : Bool = false,
) -> InspectorSnapshot {
  self.capture_inspector_report(base_packet, sidecar_bytes, host_caps, stale~).0
}

///|
/// Keep the findings from the same audit as the snapshot counts. This avoids
/// reading a later, possibly mutated scene when the inspector displays a frame.
pub fn Scene::capture_inspector_report(
  self : Scene,
  base_packet : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
  host_caps : UInt32,
  stale~ : Bool = false,
) -> (InspectorSnapshot, Array[AuditIssue]) {
  let (audit_hard_count, audit_warn_count, issues) = if base_packet.length() > 0 {
    let rep = audit_scene_ext(self, base_packet, sidecar_bytes, host_caps)
    (rep.hard_count(), rep.warn_count(), rep.issues)
  } else {
    (0, 0, [])
  }

  let hit_by_pk : Map[UInt64, AcceptedHitEntry] = Map([])
  for e in self.accepted_hits {
    hit_by_pk[pack_stable_id(e.id)] = e
  }

  let mut has_stack = false
  let mut accepted_inert_floor = 0
  let mut layer_count = 0
  let mut skipped_effects = (0, 0, 0)
  let mut negotiated_caps = 0U
  let mut rclip_of_opt : Map[UInt64, UInt32]? = None
  let rclip_floats : Array[Float] = []
  let spring_counts : Map[UInt64, Int32] = Map([])
  let mut active_spring_count = 0

  match self.cold {
    Some(scold) => {
      has_stack = scold.has_layer_stack
      accepted_inert_floor = scold.accepted_inert_floor
      layer_count = scold.accepted_layers.length()
      match scold.springs {
        Some(st) => {
          active_spring_count = st.channels.length()
          for ch in st.channels {
            let pk = pack_stable_id(ch.id)
            let prev = match spring_counts.get(pk) {
              Some(n) => n
              None => 0
            }
            spring_counts[pk] = prev + 1
          }
        }
        None => ()
      }
      match scold.ext {
        Some(ext) => {
          skipped_effects = ext.shown_skipped
          negotiated_caps = ext.negotiated_caps
          rclip_of_opt = Some(ext.accepted_rounds.of)
          for f in ext.accepted_rounds.shapes {
            rclip_floats.push(f)
          }
        }
        None => ()
      }
    }
    None => ()
  }

  let nodes : Array[InspectorNode] = []
  if self.is_valid(self.root) {
    self.collect_inspector_nodes_walk(
      self.root.idx,
      -1,
      0,
      has_stack,
      accepted_inert_floor,
      hit_by_pk,
      rclip_of_opt,
      spring_counts,
      nodes,
    )
  }

  (
    {
      accepted_frame_id: self.accepted_frame_id,
      stale: stale || self.is_mutated_since_accept(),
      negotiated_caps,
      node_count: nodes.length(),
      hit_count: self.accepted_hits.length(),
      layer_count,
      active_spring_count,
      audit_hard_count,
      skipped_effects,
      audit_warn_count,
      nodes,
      rclip_floats,
    },
    issues,
  )
}

///|
fn Scene::stable_ids_walk(
  self : Scene,
  arena : FrameArena,
  arena_idx : Int32,
  slot : Int32,
  out : Array[StableId],
) -> Unit {
  if arena_idx < 0 ||
    arena_idx >= out.length() ||
    slot < 0 ||
    slot >= self.alive.length() ||
    !self.alive[slot] {
    return
  }
  out[arena_idx] = { idx: slot, gen: self.slot_gen[slot], }
  let mut ac_child = arena.first_child[arena_idx]
  let mut sc_child = self.first_child[slot]
  while ac_child >= 0 && sc_child >= 0 {
    self.stable_ids_walk(arena, ac_child, sc_child, out)
    ac_child = arena.next_sibling[ac_child]
    sc_child = self.next_sibling[sc_child]
  }
}

///|
/// Return the reconciled `StableId` indexed by `arena_idx` for every node in `arena`
/// (`docs/phase3-spec.md` §4.1.1). Mirrors `sync_ext_walk` traversal order; Runtime-only
/// cold helper unreachable from `examples/web_preview.wasm` (0 B / 0 funcs).
pub fn Scene::stable_ids_in_arena_order(
  self : Scene,
  arena : FrameArena,
) -> Array[StableId] {
  let n = arena.kinds.length()
  let out = Array::make(n, StableId::invalid())
  if n > 0 && arena.root >= 0 && self.is_valid(self.root) {
    self.stable_ids_walk(arena, arena.root, self.root.idx, out)
  }
  out
}

///|
/// Pure read-only accepted scene node view consumed by `element/` AX tree materialization
/// (`docs/phase3-spec.md` §4.1.1). Completely unreachable from `examples/web_preview.wasm`.
pub(all) struct AxSceneNode {
  id : StableId
  parent_idx : Int32
  kind : NodeKindTag
  exiting : Bool
  inert : Bool
  control_flags : UInt32
  action_scope : Int32
  action_slot : Int32
  presented_rect : @nb.Rect
  text : String
  vl_first_row : Int32
  vl_total_rows : Int32
}

///|
fn Scene::collect_ax_scene_nodes_walk(
  self : Scene,
  slot : Int32,
  parent_idx : Int32,
  has_stack : Bool,
  accepted_inert_floor : Int32,
  hit_by_pk : Map[UInt64, AcceptedHitEntry],
  out : Array[AxSceneNode],
  visible_bounds : Bool,
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  let li = if has_stack { self.layer_index_of(id) } else { 0 }
  let exiting = has_stack && li >= 0 && self.is_layer_idx_exiting(li)
  let inert = has_stack && li >= 0 && li < accepted_inert_floor
  let presented_rect = match hit_by_pk.get(pk) {
    Some(e) if visible_bounds =>
      e.shown().visible_rect().unwrap_or(@nb.Rect::zero())
    Some(e) => e.shown().window_rect()
    None => self.unlisted_rect(id, visible_bounds~)
  }
  let kind = self.kinds[slot]
  let text = if kind is Text { self.texts[slot] } else { "" }
  let my_idx = out.length()
  out.push({
    id,
    parent_idx,
    kind,
    exiting,
    inert,
    control_flags: self.control_flags[slot],
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    presented_rect,
    text,
    vl_first_row: self.vl_first_row[slot],
    vl_total_rows: self.vl_total_rows[slot],
  })
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.collect_ax_scene_nodes_walk(
      c, my_idx, has_stack, accepted_inert_floor, hit_by_pk, out, visible_bounds,
    )
    c = self.next_sibling[c]
  }
}

///|
/// Read-only accepted DFS snapshot of scene nodes for `element/` AX tree building.
/// Never mutates `Scene` and never allocates `SceneColdState`.
/// With visible_bounds, intersect boxes with the accepted frame’s ancestor clips.
pub fn Scene::collect_ax_scene_nodes(
  self : Scene,
  visible_bounds~ : Bool = false,
) -> Array[AxSceneNode] {
  let hit_by_pk : Map[UInt64, AcceptedHitEntry] = Map([])
  for e in self.accepted_hits {
    hit_by_pk[pack_stable_id(e.id)] = e
  }
  let mut has_stack = false
  let mut accepted_inert_floor = 0
  if self.cold is Some(scold) {
    has_stack = scold.has_layer_stack
    accepted_inert_floor = scold.accepted_inert_floor
  }
  let out : Array[AxSceneNode] = []
  if self.is_valid(self.root) {
    self.collect_ax_scene_nodes_walk(
      self.root.idx,
      -1,
      has_stack,
      accepted_inert_floor,
      hit_by_pk,
      out,
      visible_bounds,
    )
  }
  out
}

///|
/// Read-only live semantic check for `element::Runtime::apply_ax_action` (`docs/phase3-spec.md` §4.1.4).
/// Returns `(is_accessible_live, control_flags, action_scope, action_slot)`, rejecting dead,
/// `Exiting`, or inert (`layer_idx < accepted_inert_floor`) targets. Unreachable from `web_preview.wasm`.
pub fn Scene::ax_live_node_check(
  self : Scene,
  id : StableId,
) -> (Bool, UInt32, Int32, Int32) {
  if !self.is_valid(id) {
    return (false, 0U, -1, -1)
  }
  match self.cold {
    Some(scold) =>
      if scold.has_layer_stack {
        let li = self.layer_index_of(id)
        if li >= 0 &&
          (li < scold.accepted_inert_floor || self.is_layer_idx_exiting(li)) {
          return (false, 0U, -1, -1)
        }
      }
    None => ()
  }
  let s = id.idx
  (true, self.control_flags[s], self.action_scope[s], self.action_slot[s])
}

///|
/// Walk `id` and its live ancestor chain in `Scene`, returning `true` if `is_hidden(packed_id)`
/// matches `id` or any live ancestor (or an internal `ctrl_editable_text` directly under
/// `ctrl_text_input`), matching AX snapshot visibility rules.
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::ax_live_is_hidden(
  self : Scene,
  id : StableId,
  is_hidden : (UInt64) -> Bool,
) -> Bool {
  if !self.is_valid(id) {
    return true
  }
  let mut cur = id.idx
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps <= limit {
    let cur_id : StableId = { idx: cur, gen: self.slot_gen[cur], }
    if is_hidden(pack_stable_id(cur_id)) {
      return true
    }
    let p = self.parents[cur]
    if p >= 0 &&
      p < limit &&
      self.alive[p] &&
      (self.control_flags[p] & ctrl_text_input) != 0U &&
      (self.control_flags[cur] & ctrl_editable_text) != 0U {
      return true
    }
    cur = p
    steps = steps + 1
  }
  false
}

///|
/// Whether `id` or a node around it has `ctrl_secret_input`.
pub fn Scene::is_secret_input(self : Scene, id : StableId) -> Bool {
  guard self.is_valid(id) else { return false }
  for cur = id.idx; cur >= 0; cur = self.parents[cur] {
    if (self.control_flags[cur] & ctrl_secret_input) != 0U {
      return true
    }
  }
  false
}

///|
/// Programmatically move focus to `id` with `focus_visible = true` for an accepted AX `Focus` action.
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::ax_set_focused(self : Scene, id : StableId) -> Bool {
  let (ok, flags, _, _) = self.ax_live_node_check(id)
  if !ok || (flags & ctrl_disabled) != 0U || (flags & ctrl_focusable) == 0U {
    return false
  }
  let _ = self.set_focused(id, true)
  true
}
