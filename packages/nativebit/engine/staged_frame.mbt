///|
/// A frame the window was not yet asked to show: all that input and queries are answered from once it
/// is on screen.
///
/// It is made of the scene as it was encoded, so what the scene becomes while the window decides is no
/// part of it. Until `Scene::accept_frame` takes it over the scene answers for the frame before;
/// `Scene::drop_frame` forgets it.
struct StagedFrame {
  /// The scene with this frame in the place of the accepted one. It shares all else with the scene.
  shown : Scene
  /// Whether the hit entries count as made again.
  rebuilt : Bool
  /// The boxes that owe a scroll action, with the one this frame gives them.
  scrolls : Array[(StableId, Int32, Int32)]
  /// Only where something it holds has changed.
  mut keymap : AcceptedKeymapSnapshot?
  /// Takes over what only some scenes have, so that others link none of it.
  commit : (Scene) -> Unit
  hover : (Scene) -> Unit
}

///|
/// The scene to stage the frame encoded last in, and whether the hit entries have to be made again:
/// where `gated`, only when something they hold can have changed.
fn Scene::staging(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  gated : Bool,
) -> (Scene, Bool) {
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  let rebuild = !gated ||
    self.accepted_frame_id == 0U ||
    (self.dirty & dirty_hit) != 0U ||
    self.accepted_viewport_w_pt != vw ||
    self.accepted_viewport_h_pt != vh
  let shown = {
    ..self,
    accepted_hits: if rebuild {
      []
    } else {
      self.accepted_hits
    },
    accepted_frame_id: self.frame_id,
    accepted_viewport_w_pt: vw,
    accepted_viewport_h_pt: vh,
  }
  (shown, rebuild)
}

///|
fn Scene::staged(
  self : Scene,
  shown : Scene,
  rebuilt : Bool,
  commit : (Scene) -> Unit,
  hover : (Scene) -> Unit,
) -> StagedFrame {
  let scrolls = []
  for i, owed in self.scroll_pending_settle {
    if owed && self.alive[i] {
      scrolls.push(
        (
          { idx: i, gen: self.slot_gen[i], },
          self.action_scope[i],
          self.action_slot[i],
        ),
      )
    }
  }
  // The staged copy owns this mark. A new write, even to the same node, belongs to the next frame.
  self.clear_dirty(dirty_hit)
  { shown, rebuilt, scrolls, keymap: None, commit, hover, }
}

///|
/// The frame encoded last, before the window is asked to show it.
pub fn Scene::stage_frame(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> StagedFrame {
  if self.cold is Some({ stage_presented: Some(stage), .. }) {
    return stage(self, viewport_w_pt, viewport_h_pt)
  }
  let (shown, rebuild) = self.staging(viewport_w_pt, viewport_h_pt, true)
  if rebuild && self.is_valid(self.root) {
    shown.publish_node_snapshot(
      self.root.idx,
      0.0,
      0.0,
      shown.accepted_window(),
    )
    self.count_hits(shown)
  }
  self.staged(shown, rebuild, _ => (), s => s.refresh_hover() |> ignore)
}

///|
/// Whether the accepted frame showed `main` with nothing above it, as the scene has it now. Then its
/// hit entries, its layer and the modal floor hold as long as no change was marked for them.
///
/// The entries of a stack start with those of `main`. Others, as `publish_accepted_snapshot` makes
/// of the root, are not those of its layers.
fn Scene::shows_main_alone(self : Scene, live : SceneColdState) -> Bool {
  live.layers is [main] &&
  live.accepted_layers is [shown] &&
  shown.id == main.id &&
  shown.flags == main.flags &&
  live.inert_floor == live.accepted_inert_floor &&
  self.accepted_hits is [first, ..] &&
  first.id == main.id
}

///|
/// Whether neither the accepted frame nor the one encoded last moves, turns or rounds any node, and
/// none may start to by itself. Hit entries hold what these did to a node, which no dirty bit tracks.
fn SceneColdState::shows_nodes_flat(self : SceneColdState) -> Bool {
  (match self.springs {
    None => true
    Some(st) =>
      st.specs.is_empty() &&
      st.channels.is_empty() &&
      st.base_xforms.is_empty() &&
      st.xform_deltas.is_empty() &&
      st.candidate_local_xforms.is_empty() &&
      st.accepted_local_xforms.is_empty()
  }) &&
  self.turns.is_flat() &&
  self.accepted_turns.is_flat() &&
  (match self.ext {
    None => true
    Some(ext) => ext.candidate_rounds.is_none() && ext.accepted_rounds.is_none()
  })
}

///|
/// `stage_frame` for a scene with a layer stack.
pub fn Scene::stage_layer_frame(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> StagedFrame {
  guard self.cold is Some(live) &&
    live.has_layer_stack &&
    self.is_valid(self.root) &&
    // It stages the layers too.
    live.stage_presented is None else {
    return {
      ..self.stage_frame(viewport_w_pt, viewport_h_pt),
      hover: s => s.settle_layer_hover(),
    }
  }
  let (shown, rebuild) = self.staging(
    viewport_w_pt,
    viewport_h_pt,
    live.shows_nodes_flat() && self.shows_main_alone(live),
  )
  guard rebuild else {
    return self.staged(shown, false, _ => (), s => s.settle_layer_hover())
  }
  let cold = {
    ..live,
    accepted_layers: [],
    // `freeze_shown` keeps nothing in the scene for a frame that may not come.
    springs: live.springs.map(st => { ..st, accepted_extra: Map([]), }),
  }
  shown.cold = Some(cold)
  shown.publish_layers(
    cold,
    (slot, clip) => shown.publish_node_snapshot(slot, 0.0, 0.0, clip),
    (id, clip) => {
      let r = shown.rects[id.idx]
      ShownNode::upright(@nb.Rect::new(r.x, r.y, r.w, r.h), clip)
    },
  )
  self.count_hits(shown)
  self.staged(shown, rebuild, _ => (), s => s.settle_layer_hover())
}

///|
/// `stage_frame` for a frontend that settles its answers with `on_submit_result_presented`.
pub fn Scene::stage_frame_presented(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> StagedFrame {
  {
    ..self.stage_presented(viewport_w_pt, viewport_h_pt),
    hover: s => s.settle_layer_hover(),
  }
}

///|
fn Scene::accepted_window(self : Scene) -> @nb.Rect {
  @nb.Rect::new(
    0.0,
    0.0,
    self.accepted_viewport_w_pt,
    self.accepted_viewport_h_pt,
  )
}

///|
/// Hover after a frame that may show layers. One opened meanwhile keeps the pointer from what is
/// under it already, though the frame does not show it yet.
fn Scene::settle_layer_hover(self : Scene) -> Unit {
  if self.cold is Some(cold) &&
    cold.accepted_layers.any(layer => {
      layer.layer_idx >= cold.accepted_inert_floor &&
      (layer.flags & layer_flag_exiting) == 0U &&
      self.is_valid(layer.id) &&
      !self.is_node_interactive_in_stack(layer.id)
    }) {
    self.revoke_inert_hits() |> ignore
  }
  self.refresh_hover_presented() |> ignore
}

///|
/// Puts the layers and their hit entries in the frame `self` shows: of those that take input alone,
/// at or above the inert floor and not exiting. `walk` makes the entries of one, and `at` says where
/// its root is.
fn Scene::publish_layers(
  self : Scene,
  cold : SceneColdState,
  walk : (Int32, @nb.Rect) -> Unit,
  at : (StableId, @nb.Rect) -> ShownNode,
) -> Unit {
  let vp = self.accepted_window()
  cold.accepted_inert_floor = cold.inert_floor
  cold.wheel_root = Some((scene, x, y) => scene.layer_root_at(x, y))
  for li, layer in cold.layers {
    if !self.is_valid(layer.id) {
      continue
    }
    let hit_start = self.accepted_hits.length()
    let clip = cold.popup_clip(layer, vp)
    if li >= cold.inert_floor &&
      (layer.flags & (layer_flag_exiting | layer_flag_passive)) == 0U {
      walk(layer.id.idx, clip)
    }
    let hit_end = self.accepted_hits.length()
    let regions = self.collect_layer_regions(layer.id.idx, hit_start, hit_end)
    let anchor_id = if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
      self.find_unique_by_key(layer.anchor.anchor_key)
    } else {
      StableId::invalid()
    }
    cold.accepted_layers.push({
      id: layer.id,
      layer_idx: li,
      flags: layer.flags,
      logical_parent_layer: layer.logical_parent_layer,
      at: at(layer.id, clip),
      anchor_id,
      anchor_region: self.anchor_region(layer, vp),
      regions,
      action_scope: layer.action_scope,
      action_slot: layer.action_slot,
    })
  }
}

///|
/// Stages all that the frame said of where things are: the transforms and how they turn nodes, the
/// round clips, blurs and strokes. A frame of the plain encoder, which knows none of them, shows
/// none.
fn Scene::stage_presented(self : Scene, vw : Float, vh : Float) -> StagedFrame {
  let live = self.ensure_cold()
  let turned = live.turns.frame == self.frame_id
  let springs = live.springs.map(st => {
    let moving : Map[UInt64, Bool] = Map([])
    for ch in st.channels {
      if ch.phase is Running &&
        spring_prop_is_transform(ch.prop) &&
        self.is_valid(ch.id) {
        moving[pack_stable_id(ch.id)] = true
      }
    }
    {
      ..st,
      accepted_local_xforms: if turned {
        st.candidate_local_xforms.copy()
      } else {
        Map([])
      },
      accepted_extra: Map([]),
      accepted_animating_xform_ids: moving,
      submitted_terminal_keys: st.submitted_terminal_keys.copy(),
    }
  })
  let ext = live.ext.map(ext => ext.staged(self.frame_id))
  // ADR-1 `dirty_hit` skip, for the frames where that bit tracks all the entries are made of.
  let (shown, rebuild) = self.staging(
    vw,
    vh,
    live.shows_nodes_flat() &&
    (!live.has_layer_stack || self.shows_main_alone(live)),
  )
  let cold = {
    ..live,
    accepted_layers: if rebuild {
      []
    } else {
      live.accepted_layers
    },
    accepted_inert_floor: if rebuild {
      0
    } else {
      live.accepted_inert_floor
    },
    accepted_turns: if turned {
      live.turns
    } else {
      no_turns
    },
    springs,
    ext,
  }
  shown.cold = Some(cold)
  let paths = if ext is Some({ accepted_rounds, .. }) &&
    accepted_rounds.paths is Some(_) {
    Some(accepted_rounds)
  } else {
    None
  }
  let walk = (slot : Int32, clip : @nb.Rect) => {
    shown.publish_node_snapshot_presented(
      slot,
      0.0,
      0.0,
      upright,
      clip,
      springs,
      cold.accepted_turns,
      paths,
    )
  }
  if rebuild && self.is_valid(self.root) {
    if live.has_layer_stack {
      shown.publish_layers(cold, walk, (id, clip) => {
        shown.shown_accepted(id, clip)
      })
    } else {
      walk(self.root.idx, shown.accepted_window())
    }
    self.count_hits(shown)
  }
  // Freeze focused_node presented rect even if clipped outside viewport (for audit #4 & presented_rect).
  if springs is Some(_) && self.is_valid(self.focused_node) {
    shown.freeze_shown(self.focused_node, shown.accepted_window()) |> ignore
  }
  self.staged(shown, rebuild, s => s.commit_presented(cold, shown.frame_id), s => {
    s.refresh_hover() |> ignore
  })
}

///|
/// What `self` keeps once the window shows `frame`. The candidates count only for the frame they were
/// encoded for: of another one the host was told nothing of them.
fn SceneExtState::staged(self : SceneExtState, frame : UInt32) -> SceneExtState {
  if self.candidate_frame_id == frame && frame != 0U {
    {
      ..self,
      accepted_rounds: self.candidate_rounds,
      accepted_blurs: self.candidate_blurs.copy(),
      accepted_blur_cost: self.candidate_blur_cost,
      shown_skipped: self.skipped,
      negotiated_caps: self.candidate_caps_used,
    }
  } else {
    {
      ..self,
      accepted_rounds: FrameRounds::new(),
      accepted_blurs: [],
      accepted_blur_cost: BlurCost::none(),
      shown_skipped: (0, 0, 0),
      negotiated_caps: host_cap_none,
    }
  }
}

///|
fn Scene::commit_presented(
  self : Scene,
  cold : SceneColdState,
  frame : UInt32,
) -> Unit {
  guard self.cold is Some(live) else { return }
  live.accepted_turns = cold.accepted_turns
  if live.springs is Some(st) && cold.springs is Some(next) {
    st.accepted_local_xforms = next.accepted_local_xforms
    st.accepted_extra = next.accepted_extra
    st.accepted_animating_xform_ids = next.accepted_animating_xform_ids
    // Retire only the channels this frame showed at their end and nothing moved since.
    for key in next.submitted_terminal_keys {
      if st.channel_index.get(key) is Some(i) &&
        st.channels[i].phase is TerminalAwaitingAccept {
        st.remove_channel_by_key(key)
      }
    }
    st.submitted_terminal_keys.clear()
  }
  if live.ext is Some(ext) {
    for _, watch in ext.drawn {
      watch.set_shown(watch.encoded != 0U && watch.encoded == frame)
    }
    if cold.ext is Some(next) {
      ext.accepted_rounds = next.accepted_rounds
      ext.accepted_blurs = next.accepted_blurs
      ext.accepted_blur_cost = next.accepted_blur_cost
      ext.shown_skipped = next.shown_skipped
      ext.negotiated_caps = next.negotiated_caps
      // A frame encoded meanwhile has put its own strokes in their place.
      if next.strokes_next is Some(f) && f.frame_id == frame {
        ext.strokes_shown = next.strokes_next
      }
    }
  }
  self.discard_ext_candidates()
}

///|
/// Makes `frame` the accepted one: the window shows it now. The scene may have changed since the
/// frame was staged, and what it changed stays out.
pub fn Scene::accept_frame(self : Scene, frame : StagedFrame) -> Unit {
  self.promote(frame)
  (frame.hover)(self)
}

///|
/// `accept_frame` without the look for what is under the pointer now.
fn Scene::promote(self : Scene, frame : StagedFrame) -> Unit {
  let shown = frame.shown
  self.clear_dirty(dirty_paint | dirty_scroll)
  self.accepted_hits = shown.accepted_hits
  if frame.rebuilt {
    self.accepted_hits_rebuilds += 1U
  }
  self.accepted_frame_id = shown.accepted_frame_id
  self.accepted_viewport_w_pt = shown.accepted_viewport_w_pt
  self.accepted_viewport_h_pt = shown.accepted_viewport_h_pt
  self.mutated_since_accept = false
  self.take_layers(shown)
  (frame.commit)(self)
  for i, owed in self.scroll_pending_settle {
    if owed && !self.alive[i] {
      self.scroll_pending_settle[i] = false
      self.scroll_pending_scope[i] = -1
      self.scroll_pending_slot[i] = -1
    }
  }
  for owed in frame.scrolls {
    let (id, scope, slot) = owed
    if self.is_valid(id) && self.scroll_pending_settle[id.idx] {
      self.scroll_pending_scope[id.idx] = scope
      self.scroll_pending_slot[id.idx] = slot
    }
  }
  if frame.keymap is Some(keymap) {
    self.install_keymap(keymap)
  }
}

///|
fn Scene::take_layers(self : Scene, shown : Scene) -> Unit {
  guard self.cold is Some(live) && shown.cold is Some(cold) else { return }
  live.accepted_layers = cold.accepted_layers
  live.accepted_inert_floor = cold.accepted_inert_floor
  if cold.wheel_root is Some(_) {
    live.wheel_root = cold.wheel_root
  }
}

///|
/// Restore the staged hit and keymap marks without losing writes made after staging.
pub fn Scene::drop_frame(self : Scene, frame : StagedFrame) -> Unit {
  self.dirty = self.dirty | (frame.shown.dirty & dirty_hit)
  if frame.keymap is Some(_) {
    self.keymap_dirty = true
  }
}

///|
/// Adds the keymap of the scene to `frame`, where something it holds has changed since the accepted
/// one. An app without key bindings that never calls it links no keymap code.
pub fn Scene::stage_keymap(self : Scene, frame : StagedFrame) -> Unit {
  frame.keymap = self.next_keymap()
}

///|
/// Gives the hit entry of `id` the bits of `flags` that are in `mask`, for a control whose flags only
/// change once the frame is shown.
pub fn StagedFrame::set_control_bits(
  self : StagedFrame,
  id : StableId,
  mask : UInt32,
  flags : UInt32,
) -> Unit {
  let shown = self.shown
  guard shown.accepted_hit(id) is Some((i, e)) else { return }
  let next = (e.control_flags & mask.lnot()) | (flags & mask)
  guard next != e.control_flags else { return }
  // The frame before may share the entries.
  shown.accepted_hits = shown.accepted_hits.copy()
  shown.accepted_hits[i] = { ..e, control_flags: next, }
}

///|
/// Whether the accepted frame had `id`, this very node, where keys are looked up. Clips do not matter.
/// `false` before the first frame.
pub fn Scene::in_accepted_keymap(self : Scene, id : StableId) -> Bool {
  self.cold is Some({ accepted_keymap: Some(keymap), .. }) &&
  acc_km_entry_for(keymap, id) >= 0
}
