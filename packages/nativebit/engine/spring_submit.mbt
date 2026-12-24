///|
/// Takes over the transforms of the frame, and how they turn nodes: all of them, or none where the plain
/// encoder drew the frame, which knows of no transforms.
fn Scene::commit_springs_accepted(self : Scene) -> Unit {
  guard self.cold is Some(cold) else { return }
  let presented = cold.turns.frame == self.frame_id
  cold.accepted_turns = if presented { cold.turns } else { no_turns }
  guard cold.springs is Some(st) else { return }
  st.accepted_local_xforms.clear()
  if presented {
    for pk, xf in st.candidate_local_xforms {
      st.accepted_local_xforms[pk] = xf
    }
  }
  // Retire ONLY channels that were TerminalAwaitingAccept in this accepted candidate submission.
  for key in st.submitted_terminal_keys {
    if st.channel_index.get(key) is Some(idx) {
      if st.channels[idx].phase is TerminalAwaitingAccept {
        st.remove_channel_by_key(key)
      }
    }
  }
  st.submitted_terminal_keys.clear()
  // Rebuild accepted_animating_xform_ids from remaining unconverged Running transform channels.
  st.accepted_animating_xform_ids.clear()
  for ch in st.channels {
    if ch.phase is Running &&
      spring_prop_is_transform(ch.prop) &&
      self.is_valid(ch.id) {
      st.accepted_animating_xform_ids[pack_stable_id(ch.id)] = true
    }
  }
}

///|
fn Scene::discard_springs_submitted(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) => st.submitted_terminal_keys.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::has_xform_deltas_for(
  self : Scene,
  st_opt : SpringState?,
  slot : Int32,
) -> Bool {
  match st_opt {
    Some(st) => {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match st.xform_deltas.get(pk) {
        Some(ds) => !ds.is_empty()
        None => false
      }
    }
    None => false
  }
}

///|
fn Scene::publish_node_snapshot_presented(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  around : NodeMap,
  clip : @nb.Rect,
  st_opt : SpringState?,
  turns : FrameTurns,
  rounds : FrameRounds?,
) -> Unit {
  if clip.is_empty() {
    return
  }
  let r = self.rects[slot]
  let abs_x_d = parent_layout_x + r.x.to_double()
  let abs_y_d = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let xforms_opt = match st_opt {
    Some(st) => Some(st.accepted_local_xforms)
    None => None
  }
  // What nothing transforms shares the map of what is around it.
  let (map, clip, rounds) = match self.local_xform_from(xforms_opt, slot) {
    Some(xf) => {
      let { flat, turn, } = around
      let (turn, clip) = self.enter_turn(
        turns,
        turn,
        slot,
        Some(xf),
        flat,
        abs_x_d,
        abs_y_d,
        clip,
      )
      let flat = compose_node_affine(flat, abs_x_d, abs_y_d, w_d, h_d, xf)
      let rounds = if turn is Some(_) && rounds is None {
        no_rounds
      } else {
        rounds
      }
      ({ flat, turn, }, clip, rounds)
    }
    None if turns.depth is Some(d) && d.planes.contains(slot) => {
      let (turn, c) = self.enter_turn(
        turns,
        around.turn,
        slot,
        None,
        around.flat,
        abs_x_d,
        abs_y_d,
        clip,
      )
      ({ ..around, turn, }, c, if rounds is None { no_rounds } else { rounds })
    }
    None => (around, clip, rounds)
  }
  guard !clip.is_empty() else { return }
  let m = map.flat
  let (px, py, pw, ph) = m.map_rect_d(abs_x_d, abs_y_d, w_d, h_d)
  let node_rect = @nb.Rect::new(
    Float::from_double(px),
    Float::from_double(py),
    Float::from_double(pw),
    Float::from_double(ph),
  )
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  // Round clips are asked only from the first node on that has one.
  let own = if (flags & ctrl_clip_rounded) != 0U {
    self.accepted_rounds()
  } else {
    None
  }
  let rounds = if rounds is Some(f) && f.paths is Some(paths) {
    if paths.get(self.slot_pack(slot)) is Some(inside) {
      Some({
        ..f,
        inside: Some((x, y) => {
          let (u, v) = match map.turn {
            None => (x, y)
            Some(t) => {
              let (a, b) = t.flat_point(x.to_double(), y.to_double())
              (Float::from_double(a), Float::from_double(b))
            }
          }
          inside(u, v) && f.inside.map_or(true, check => check(x, y))
        }),
      })
    } else {
      rounds
    }
  } else if own is None {
    rounds
  } else {
    own
  }
  let has_action = self.action_slot[slot] >= 0 &&
    (flags & ctrl_scroll_only) == 0U
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let scrollable = st.overflow is Clip && (max_sx > 0.0 || max_sy > 0.0)
  let bw_d = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
  let child_clip = if st.overflow is Clip {
    if own is Some(own) && own.inner.get(self.slot_pack(slot)) is Some(left) {
      left
    } else {
      let (ix, iy, iw, ih) = m.map_rect_d(
        abs_x_d + bw_d,
        abs_y_d + bw_d,
        max_d(0.0, w_d - bw_d * 2.0),
        max_d(0.0, h_d - bw_d * 2.0),
      )
      let inner = @nb.Rect::new(
        Float::from_double(ix),
        Float::from_double(iy),
        Float::from_double(iw),
        Float::from_double(ih),
      )
      match clip.intersect(inner) {
        Some(c) => c
        None => @nb.Rect::zero()
      }
    }
  } else {
    clip
  }
  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x_d, abs_y_d)
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let text = if (flags & ctrl_text_input) != 0U {
    let ts = self.text_slot[slot]
    let ts = if ts >= 0 && ts < self.alive.length() && self.alive[ts] {
      ts
    } else {
      slot
    }
    Some(self.text_in(ts, self.accepted_xforms(), @nb.Rect::zero()).0)
  } else {
    None
  }
  self.accepted_hits.push({
    parent: self.parents[slot],
    press: self.layouts[slot].grid.press,
    id,
    rect: node_rect,
    clip,
    finer: if rounds is None && text is Some({ turn: Some(_), .. }) {
      no_rounds
    } else {
      rounds
    },
    layout_rect: if m.is_identity() {
      node_rect
    } else {
      laid_out_rect(abs_x_d, abs_y_d, r)
    },
    map,
    has_action,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scrollable,
    control_flags: flags,
    has_style_deltas: self.style_ids[slot] >= 0 ||
    self.has_xform_deltas_for(st_opt, slot),
    text,
  })
  if child_clip.is_empty() {
    return
  }
  let order = if turns.depth is Some(d) && d.order.get(slot) is Some(o) {
    Some(o)
  } else {
    self.measure_cache[slot].order
  }
  let mut pos = 0
  let mut c = if order is Some(ids) { ids[0] } else { self.first_child[slot] }
  while c >= 0 {
    self.publish_node_snapshot_presented(
      c, child_ox, child_oy, map, child_clip, st_opt, turns, rounds,
    )
    c = if order is Some(ids) {
      pos += 1
      if pos < ids.length() {
        ids[pos]
      } else {
        -1
      }
    } else {
      self.next_sibling[c]
    }
  }
}

///|
/// `id` as the frame accepted just now shows it, kept for later when no hit entry does.
fn Scene::freeze_shown(self : Scene, id : StableId, vp : @nb.Rect) -> ShownNode {
  guard self.cold is Some({ springs: Some(st), .. }) else {
    return self.shown_accepted(id, vp)
  }
  let pk = pack_stable_id(id)
  match st.accepted_extra.get(pk) {
    Some(n) => n
    None => {
      let n = self.shown_accepted(id, vp)
      st.accepted_extra[pk] = n
      n
    }
  }
}

///|
/// Single-pass `on_submit_result` for `element::Runtime` (`docs/phase2-p210-spring-spec.md` §5.1 step 8):
/// - On `Accepted`: commits springs, publishes final layer-filtered & transformed `accepted_hits` /
///   `accepted_layers` / `accepted_extra` ONCE, then calls `refresh_hover_presented` ONCE.
/// - On `Retry` / `NeedFull` / `NeedReshape`: preserves `TerminalAwaitingAccept`, `t0_ns`, and
///   `accepted_local_xforms`, delegating dirty/reshape handling cleanly.
pub fn Scene::on_submit_result_presented(
  self : Scene,
  res : SubmitResult,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  pt_size_changed~ : Bool = false,
) -> Unit {
  if !(res is Accepted) {
    self.discard_springs_submitted()
    self.discard_ext_candidates()
    self.on_submit_result(res, viewport_w_pt, viewport_h_pt, pt_size_changed~)
    return
  }
  self.clear_dirty(dirty_paint | dirty_scroll)
  self.accept_presented(
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  let _ = self.refresh_hover_presented()
}

///|
/// Takes over all that the frame said of where things are, and drops all that the one before did.
fn Scene::accept_presented(self : Scene, vw : Float, vh : Float) -> Unit {
  self.commit_springs_accepted()
  self.commit_ext_accepted()
  let vp = @nb.Rect::new(0.0, 0.0, vw, vh)
  let scold = self.ensure_cold()
  let st_opt = scold.springs
  // ADR-1 `dirty_hit` skip. Only the plain identity-transform walk is skippable: with an
  // Overlay stack, springs or ext scissors in play the frozen entries also depend on
  // presentation transforms and clip chains that `dirty_hit` does not track, so those keep
  // republishing unconditionally exactly as before.
  let gated = !scold.has_layer_stack && st_opt is None && scold.ext is None
  let rebuild = !gated ||
    self.accepted_frame_id == 0U ||
    (self.dirty & dirty_hit) != 0U ||
    self.accepted_viewport_w_pt != vw ||
    self.accepted_viewport_h_pt != vh
  if rebuild {
    self.accepted_hits.clear()
    self.accepted_hits_rebuilds = self.accepted_hits_rebuilds + 1U
  }
  self.dirty = self.dirty & dirty_hit.lnot()
  self.accepted_frame_id = self.frame_id
  self.accepted_viewport_w_pt = vw
  self.accepted_viewport_h_pt = vh
  self.mutated_since_accept = false
  for i = 0; i < self.scroll_pending_settle.length(); i = i + 1 {
    if self.scroll_pending_settle[i] {
      if self.alive[i] {
        self.scroll_pending_scope[i] = self.action_scope[i]
        self.scroll_pending_slot[i] = self.action_slot[i]
      } else {
        self.scroll_pending_settle[i] = false
        self.scroll_pending_scope[i] = -1
        self.scroll_pending_slot[i] = -1
      }
    }
  }

  if st_opt is Some(st) {
    st.accepted_extra.clear()
  }
  let paths = if scold.ext is Some(ext) && ext.accepted_rounds.paths is Some(_) {
    Some(ext.accepted_rounds)
  } else {
    None
  }
  let turns = scold.accepted_turns
  if scold.has_layer_stack && self.is_valid(self.root) {
    scold.accepted_layers.clear()
    scold.accepted_inert_floor = scold.inert_floor
    scold.wheel_root = Some((scene, x, y) => scene.layer_root_at(x, y))
    for li = 0; li < scold.layers.length(); li = li + 1 {
      let layer = scold.layers[li]
      if !self.is_valid(layer.id) {
        continue
      }
      let exiting = (layer.flags & layer_flag_exiting) != 0U
      let hit_start = self.accepted_hits.length()
      let clip = scold.popup_clip(layer, vp)
      if li >= scold.inert_floor &&
        !exiting &&
        (layer.flags & layer_flag_passive) == 0U {
        self.publish_node_snapshot_presented(
          layer.id.idx,
          0.0,
          0.0,
          upright,
          clip,
          st_opt,
          turns,
          paths,
        )
      }
      let hit_end = self.accepted_hits.length()
      let regions = self.collect_layer_regions(layer.id.idx, hit_start, hit_end)
      let anchor_id = if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
        self.find_unique_by_key(layer.anchor.anchor_key)
      } else {
        StableId::invalid()
      }
      scold.accepted_layers.push({
        id: layer.id,
        layer_idx: li,
        flags: layer.flags,
        logical_parent_layer: layer.logical_parent_layer,
        at: self.shown_accepted(layer.id, clip),
        anchor_id,
        anchor_region: self.anchor_region(layer, vp),
        regions,
        action_scope: layer.action_scope,
        action_slot: layer.action_slot,
      })
    }
  } else if rebuild && self.is_valid(self.root) {
    self.publish_node_snapshot_presented(
      self.root.idx,
      0.0,
      0.0,
      upright,
      vp,
      st_opt,
      turns,
      paths,
    )
  }

  // Freeze focused_node presented rect even if clipped outside viewport (for audit #4 & presented_rect).
  if st_opt is Some(_) && self.is_valid(self.focused_node) {
    self.freeze_shown(self.focused_node, vp) |> ignore
  }
}
