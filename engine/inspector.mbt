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
  presented_rect : @nb.Rect
  clip_rect : @nb.Rect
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
/// frozen `InspectorSnapshot` (honoring `presented_rect ∩ clip_rect` and frozen rounded clip chains).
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
    if point_in_rect(x, y, n.clip_rect) &&
      point_in_rect(x, y, n.presented_rect) &&
      point_in_rclip_floats(self.rclip_floats, n.rclip_start, n.rclip_len, x, y) {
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
  extra_pres_opt : Map[UInt64, @nb.Rect]?,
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
  let inert = has_stack && li < accepted_inert_floor
  let layout_rect = match self.abs_rect(id) {
    Some(ar) => ar
    None => @nb.Rect::zero()
  }
  let (presented_rect, clip_rect) = match hit_by_pk.get(pk) {
    Some(e) => (e.rect, e.clip)
    None => {
      let pr = match extra_pres_opt {
        Some(m) =>
          match m.get(pk) {
            Some(r) => r
            None => layout_rect
          }
        None => layout_rect
      }
      (pr, @nb.Rect::zero())
    }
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
    presented_rect,
    clip_rect,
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
      extra_pres_opt,
      rclip_of_opt,
      spring_counts,
      out,
    )
    c = self.next_sibling[c]
  }
}

///|
pub fn Scene::is_mutated_since_accept(self : Scene) -> Bool {
  self.mutated_since_accept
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
  let (audit_hard_count, audit_warn_count) = if base_packet.length() > 0 {
    let rep = audit_scene_ext(self, base_packet, sidecar_bytes, host_caps)
    (rep.hard_count(), rep.warn_count())
  } else {
    (0, 0)
  }

  let hit_by_pk : Map[UInt64, AcceptedHitEntry] = Map([])
  for e in self.accepted_hits {
    hit_by_pk[pack_stable_id(e.id)] = e
  }

  let mut has_stack = false
  let mut accepted_inert_floor = 0
  let mut layer_count = 0
  let mut negotiated_caps = 0U
  let mut extra_pres_opt : Map[UInt64, @nb.Rect]? = None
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
          extra_pres_opt = Some(st.accepted_extra_presented_rects)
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
          negotiated_caps = ext.negotiated_caps
          rclip_of_opt = Some(ext.accepted_rclip_of)
          for f in ext.accepted_rclip_floats {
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
      extra_pres_opt,
      rclip_of_opt,
      spring_counts,
      nodes,
    )
  }

  {
    accepted_frame_id: self.accepted_frame_id,
    stale: stale || self.mutated_since_accept,
    negotiated_caps,
    node_count: nodes.length(),
    hit_count: self.accepted_hits.length(),
    layer_count,
    active_spring_count,
    audit_hard_count,
    audit_warn_count,
    nodes,
    rclip_floats,
  }
}
