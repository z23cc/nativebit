///|
/// Cold extension state owned by `SceneColdState` (`docs/phase2-p211-inspector-spec.md` §1.3, §3–§4).
/// Completely absent from `examples/web_preview.wasm`'s call graph.
priv struct SceneExtState {
  icon_sources : Map[UInt64, IconSource]
  resolved_icons : Map[UInt64, UInt32]
  mut resolved_icon_epoch : UInt32
  surface_specs : Map[UInt64, SurfaceSpec]
  mut ext_node_count : Int32
  mut candidate_frame_id : UInt32
  mut candidate_caps_used : UInt32
  mut negotiated_caps : UInt32
  /// The round clips of a frame. Each frame has tables of its own, and a `ShownNode` can keep them.
  mut candidate_rclip_child_scissor : Map[UInt64, @nb.Rect]
  mut accepted_rclip_child_scissor : Map[UInt64, @nb.Rect]
  mut candidate_rclip_floats : Array[Float]
  mut candidate_rclip_of : Map[UInt64, UInt32]
  mut accepted_rclip_floats : Array[Float]
  mut accepted_rclip_of : Map[UInt64, UInt32]
  fill_motions : Map[UInt64, FillMotion]
  mut fill_now_ns : UInt64
  mut fill_still : Bool
  mut fill_moving : Bool
  drawn : Map[UInt64, DrawnWatch]
  mut strokes : Map[UInt64, StrokeSet]?
  mut strokes_rise : Bool
  /// What the last frame encoded shows of them, and the frame accepted before it.
  mut strokes_next : StrokeFrame?
  mut strokes_shown : StrokeFrame?
  candidate_blurs : Array[BackdropBlur]
  mut candidate_blur_px : Int64
  mut candidate_blur_cost : BlurCost
  accepted_blurs : Array[BackdropBlur]
  mut accepted_blur_cost : BlurCost
}

///|
fn SceneExtState::new() -> SceneExtState {
  {
    icon_sources: Map([]),
    resolved_icons: Map([]),
    resolved_icon_epoch: 0U,
    surface_specs: Map([]),
    ext_node_count: 0,
    candidate_frame_id: 0U,
    candidate_caps_used: 0U,
    negotiated_caps: 0U,
    candidate_rclip_child_scissor: Map([]),
    accepted_rclip_child_scissor: Map([]),
    candidate_rclip_floats: [],
    candidate_rclip_of: Map([]),
    accepted_rclip_floats: [],
    accepted_rclip_of: Map([]),
    fill_motions: Map([]),
    fill_now_ns: 0UL,
    fill_still: false,
    fill_moving: false,
    drawn: Map([]),
    strokes: None,
    strokes_rise: false,
    strokes_next: None,
    strokes_shown: None,
    candidate_blurs: [],
    candidate_blur_px: 0L,
    candidate_blur_cost: BlurCost::none(),
    accepted_blurs: [],
    accepted_blur_cost: BlurCost::none(),
  }
}

///|
fn SceneColdState::ensure_ext(self : SceneColdState) -> SceneExtState {
  match self.ext {
    Some(e) => e
    None => {
      let e = SceneExtState::new()
      self.ext = Some(e)
      e
    }
  }
}

///|
/// Attach a declarative `IconSource` and logical tint color onto a `Box` node in `FrameArena`.
/// Stored strictly in cold metadata (`ArenaColdData`) so `push_box`/`web_preview.wasm` stay untouched.
pub fn FrameArena::set_icon(
  self : FrameArena,
  node_idx : Int32,
  source : IconSource,
  tint : @nb.Color,
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() {
    return
  }
  let ac = self.ensure_cold()
  ac.icon_tints[node_idx] = tint.to_uint()
  match ac.icon_sources {
    Some(m) => m[node_idx] = source
    None => {
      let m : Map[Int32, IconSource] = Map([])
      m[node_idx] = source
      ac.icon_sources = Some(m)
    }
  }
}

///|
/// Attach a declarative `SurfaceSpec` onto a `Box` node in `FrameArena` (`docs/phase3-spec.md` §3.3.1).
/// Stored strictly in cold metadata (`ArenaColdData`) so `push_box`/`web_preview.wasm` stay untouched.
pub fn FrameArena::set_surface(
  self : FrameArena,
  node_idx : Int32,
  spec : SurfaceSpec,
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() {
    return
  }
  let ac = self.ensure_cold()
  match ac.surface_specs {
    Some(m) => m[node_idx] = spec
    None => {
      let m : Map[Int32, SurfaceSpec] = Map([])
      m[node_idx] = spec
      ac.surface_specs = Some(m)
    }
  }
}

///|
fn Scene::slot_has_surface(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          ext.surface_specs.contains(
            pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }),
          )
        None => false
      }
    None => false
  }
}

///|
fn Scene::slot_has_icon(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          ext.icon_sources.contains(
            pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }),
          )
        None => false
      }
    None => false
  }
}

///|
fn Scene::sync_ext_walk(
  self : Scene,
  arena : FrameArena,
  ac : ArenaColdData,
  ext : SceneExtState,
  arena_idx : Int32,
  slot : Int32,
) -> Unit {
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  match ac.icon_sources {
    Some(srcs) =>
      if srcs.get(arena_idx) is Some(src) {
        ext.icon_sources[pk] = src
        match ac.icon_tints.get(arena_idx) {
          Some(tint_u32) => {
            let cur_ts = self.text_styles[slot]
            self.text_styles[slot] = { ..cur_ts, color: @nb.Color(tint_u32), }
          }
          None => ()
        }
      }
    None => ()
  }
  match ac.surface_specs {
    Some(specs) =>
      if specs.get(arena_idx) is Some(spec) {
        ext.surface_specs[pk] = spec
      }
    None => ()
  }
  let mut ac_child = arena.first_child[arena_idx]
  let mut sc_child = self.first_child[slot]
  while ac_child >= 0 && sc_child >= 0 {
    self.sync_ext_walk(arena, ac, ext, ac_child, sc_child)
    ac_child = arena.next_sibling[ac_child]
    sc_child = self.next_sibling[sc_child]
  }
}

///|
/// Synchronize cold P2.11 icon declarations, icon tints (`self.text_styles[slot].color`),
/// and `ext_node_count` after `Scene::reconcile`. Runtime-only; unreachable from `web_preview.wasm`.
fn Scene::sync_ext_after_reconcile(self : Scene, arena : FrameArena) -> Unit {
  let has_arena_icons = match arena.cold {
    Some(ac) =>
      match ac.icon_sources {
        Some(srcs) => !srcs.is_empty()
        None => false
      }
    None => false
  }
  let has_arena_surfaces = match arena.cold {
    Some(ac) =>
      match ac.surface_specs {
        Some(specs) => !specs.is_empty()
        None => false
      }
    None => false
  }
  if self.cold is Some({ ext: Some(ext), .. }) {
    ext.icon_sources.clear()
    ext.surface_specs.clear()
  }
  if (has_arena_icons || has_arena_surfaces) &&
    arena.root >= 0 &&
    self.is_valid(self.root) {
    let ext = self.ensure_cold().ensure_ext()
    match arena.cold {
      Some(ac) => self.sync_ext_walk(arena, ac, ext, arena.root, self.root.idx)
      None => ()
    }
  }
  self.settle_ext_nodes()
  if self.cold is Some({ ext: Some(ext), .. }) && ext.ext_node_count == 0 {
    ext.resolved_icons.clear()
  }
}

///|
/// Number of currently alive nodes using `ctrl_clip_rounded`, a `BoxFill`, an `IconSource` or a
/// surface.
pub fn Scene::ext_node_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.ext_node_count
        None => 0
      }
    None => 0
  }
}

///|
/// True iff this frame must route through `Scene::encode_ext` instead of hot `Scene::encode`.
/// Independent of `host_caps` so base-only (`0U`) still emits icon placeholders and square hit parity.
/// A watched node (`watch_drawn`) needs it too: only this encoder answers the watch.
pub fn Scene::needs_ext_encode(self : Scene) -> Bool {
  self.needs_presented_encode() ||
  self.ext_node_count() > 0 ||
  self.stroke_node_count() > 0 ||
  (self.cold is Some({ ext: Some(ext), .. }) && !ext.drawn.is_empty())
}

///|
/// Capabilities negotiated for the last `Accepted` frame.
pub fn Scene::negotiated_caps(self : Scene) -> UInt32 {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.negotiated_caps
        None => 0U
      }
    None => 0U
  }
}

///|
/// Enumerate all currently alive surface nodes `(StableId, SurfaceRef)` for per-consumer
/// `Runtime::poll_surfaces` revision invalidation (`docs/phase3-spec.md` §3.3.3).
pub fn Scene::active_surface_refs(
  self : Scene,
) -> Array[(StableId, SurfaceRef)] {
  let out : Array[(StableId, SurfaceRef)] = []
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          for pk, spec in ext.surface_specs {
            let id = unpack_stable_id(pk)
            if self.is_valid(id) {
              out.push((id, spec.surface))
            }
          }
        None => ()
      }
    None => ()
  }
  out
}

///|
/// Enumerate all currently alive icon nodes `(StableId, IconSource)` for host/port resolution.
pub fn Scene::active_icon_sources(
  self : Scene,
) -> Array[(StableId, IconSource)] {
  let out : Array[(StableId, IconSource)] = []
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          for pk, src in ext.icon_sources {
            let id = unpack_stable_id(pk)
            if self.is_valid(id) {
              out.push((id, src))
            }
          }
        None => ()
      }
    None => ()
  }
  out
}

///|
/// Supply resolved host icon handles (`pack_stable_id(id) -> icon_id`) and `icon_epoch` before `encode_ext`.
pub fn Scene::set_resolved_icons(
  self : Scene,
  resolved : Map[UInt64, UInt32],
  icon_epoch : UInt32,
) -> Unit {
  if resolved.is_empty() && self.ext_node_count() == 0 {
    match self.cold {
      Some(scold) =>
        match scold.ext {
          Some(ext) => {
            ext.resolved_icons.clear()
            ext.resolved_icon_epoch = icon_epoch
          }
          None => ()
        }
      None => ()
    }
    return
  }
  let ext = self.ensure_cold().ensure_ext()
  ext.resolved_icons.clear()
  for pk, icon_id in resolved {
    ext.resolved_icons[pk] = icon_id
  }
  ext.resolved_icon_epoch = icon_epoch
}

///|
/// Convenience helper for engine tests/callers: resolve all active icon nodes directly via an `IconPort`.
pub fn[P : IconPort] Scene::resolve_icons_with_port(
  self : Scene,
  port : P,
) -> Unit {
  let active = self.active_icon_sources()
  let ep = port.icon_epoch()
  let resolved : Map[UInt64, UInt32] = Map([])
  for pair in active {
    let (id, src) = pair
    match port.resolve_icon(src) {
      Some(m) =>
        if m.icon_id > 0U && m.icon_epoch == ep {
          resolved[pack_stable_id(id)] = m.icon_id
        } else if m.icon_id > 0U {
          port.release_icon(m.icon_id, m.icon_epoch)
        }
      None => ()
    }
  }
  self.set_resolved_icons(resolved, ep)
}

///|
fn SceneExtState::reset_candidate_rounds(self : SceneExtState) -> Unit {
  self.candidate_rclip_child_scissor = Map([])
  self.candidate_rclip_floats = []
  self.candidate_rclip_of = Map([])
}

///|
fn Scene::discard_ext_candidates(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          ext.candidate_frame_id = 0U
          ext.candidate_caps_used = 0U
          ext.reset_candidate_rounds()
          ext.reset_candidate_blurs()
        }
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::commit_ext_accepted(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          for _, watch in ext.drawn {
            watch.shown = self.draws(watch)
          }
          if ext.candidate_frame_id == self.frame_id && self.frame_id != 0U {
            ext.negotiated_caps = ext.candidate_caps_used
          } else {
            // This Accepted frame was encoded by plain Scene::encode (or had no valid ext encode
            // for self.frame_id): clear accepted ext geometry so visible square geometry matches hits.
            ext.negotiated_caps = host_cap_none
            ext.reset_candidate_rounds()
            ext.reset_candidate_blurs()
          }
          ext.accepted_rclip_child_scissor = ext.candidate_rclip_child_scissor
          ext.accepted_rclip_floats = ext.candidate_rclip_floats
          ext.accepted_rclip_of = ext.candidate_rclip_of
          ext.commit_blurs()
          ext.candidate_frame_id = 0U
          ext.candidate_caps_used = 0U
          ext.reset_candidate_rounds()
        }
        None => ()
      }
    None => ()
  }
}

///|
/// The round clips of the last accepted frame, and which of them cut the node in its group, for a
/// `FinerHit`.
fn Scene::accepted_rounds(
  self : Scene,
  id : StableId,
) -> (Array[Float], UInt32)? {
  guard self.cold is Some({ ext: Some(ext), .. }) &&
    !ext.accepted_rclip_of.is_empty() &&
    ext.accepted_rclip_of.get(pack_stable_id(id)) is Some(at) else {
    return None
  }
  Some((ext.accepted_rclip_floats, at))
}

///|
fn Scene::accepted_rclip_child_scissor_for(
  self : Scene,
  pk : UInt64,
) -> @nb.Rect? {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.accepted_rclip_child_scissor.get(pk)
        None => None
      }
    None => None
  }
}
