///|
fn Scene::commit_springs_accepted(self : Scene) -> Unit {
  let st = match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(s) => s
        None => return
      }
    None => return
  }
  // Unconditionally promote candidate_local_xforms -> accepted_local_xforms (clears stale on empty).
  st.accepted_local_xforms.clear()
  for pk, xf in st.candidate_local_xforms {
    st.accepted_local_xforms[pk] = xf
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
  parent_m : Affine2D,
  clip : @nb.Rect,
  st_opt : SpringState?,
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
  let m = match self.local_xform_from(xforms_opt, slot) {
    Some(lxf) => compose_node_affine(parent_m, abs_x_d, abs_y_d, w_d, h_d, lxf)
    None => parent_m
  }
  if st_opt is Some(st) && !m.is_identity() {
    st.accepted_maps[self.slot_pack(slot)] = m
  }
  let (px, py, pw, ph) = m.map_rect_d(abs_x_d, abs_y_d, w_d, h_d)
  let node_rect = @nb.Rect::new(
    Float::from_double(px),
    Float::from_double(py),
    Float::from_double(pw),
    Float::from_double(ph),
  )
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  let has_action = self.action_slot[slot] >= 0 &&
    (flags & ctrl_scroll_only) == 0U
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let scrollable = st.overflow is Clip && (max_sx > 0.0 || max_sy > 0.0)
  let bw_d = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
  let child_clip = if st.overflow is Clip {
    let mut used_frozen = false
    let mut frozen_c = @nb.Rect::zero()
    if (flags & ctrl_clip_rounded) != 0U {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match self.accepted_rclip_child_scissor_for(pk) {
        Some(sc) => {
          frozen_c = sc
          used_frozen = true
        }
        None => ()
      }
    }
    if used_frozen {
      frozen_c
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
  let mut text_ox = node_rect.x
  let mut text_oy = node_rect.y
  if (flags & ctrl_text_input) != 0U {
    let ts = self.text_slot[slot]
    if ts >= 0 && ts < self.alive.length() && self.alive[ts] {
      let tr = self.rects[ts]
      let tst = self.layouts[ts]
      let t_abs_x = child_ox + tr.x.to_double()
      let t_abs_y = child_oy + tr.y.to_double()
      let tm = match self.local_xform_from(xforms_opt, ts) {
        Some(tlxf) =>
          compose_node_affine(
            m,
            t_abs_x,
            t_abs_y,
            tr.w.to_double(),
            tr.h.to_double(),
            tlxf,
          )
        None => m
      }
      let tbw = max_f(0.0, @nb.sanitize_float(tst.border_width)).to_double()
      let tpad_l = max_f(0.0, @nb.sanitize_float(tst.pad_l)).to_double() + tbw
      let tpad_t = max_f(0.0, @nb.sanitize_float(tst.pad_t)).to_double() + tbw
      let (tsx, tsy) = self.effective_scroll(ts)
      let (ax, ay) = tm.map_point(
        t_abs_x + tpad_l - tsx,
        t_abs_y + tpad_t - tsy,
      )
      text_ox = Float::from_double(ax)
      text_oy = Float::from_double(ay)
    } else {
      let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() + bw_d
      let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() + bw_d
      let (ax, ay) = m.map_point(child_ox + pad_l, child_oy + pad_t)
      text_ox = Float::from_double(ax)
      text_oy = Float::from_double(ay)
    }
  }
  self.accepted_hits.push({
    id: { idx: slot, gen: self.slot_gen[slot], },
    rect: node_rect,
    clip,
    has_action,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scrollable,
    control_flags: flags,
    has_style_deltas: self.style_ids[slot] >= 0 ||
    self.has_xform_deltas_for(st_opt, slot),
    text_origin_x: text_ox,
    text_origin_y: text_oy,
    inner_clip: child_clip,
  })
  if child_clip.is_empty() {
    return
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.publish_node_snapshot_presented(
      c, child_ox, child_oy, m, child_clip, st_opt,
    )
    c = self.next_sibling[c]
  }
}

///|
fn Scene::freeze_extra_presented_rect(
  self : Scene,
  st : SpringState,
  id : StableId,
  vp : @nb.Rect,
) -> @nb.Rect? {
  if !self.is_valid(id) {
    return None
  }
  let pk = pack_stable_id(id)
  if st.accepted_extra_presented_rects.get(pk) is Some(r) {
    return Some(r)
  }
  let (ox, oy, m, _) = self.compose_chain_for_slot(
    id.idx,
    Some(st.accepted_local_xforms),
    vp,
  )
  let lr = self.rects[id.idx]
  let (px, py, pw, ph) = m.map_rect_d(
    ox,
    oy,
    lr.w.to_double(),
    lr.h.to_double(),
  )
  let pr = @nb.Rect::new(
    Float::from_double(px),
    Float::from_double(py),
    Float::from_double(pw),
    Float::from_double(ph),
  )
  st.accepted_extra_presented_rects[pk] = pr
  Some(pr)
}

///|
/// Single-pass `on_submit_result` for `element::Runtime` (`docs/phase2-p210-spring-spec.md` §5.1 step 8):
/// - On `Accepted`: commits springs, publishes final layer-filtered & transformed `accepted_hits` /
///   `accepted_layers` / `accepted_extra_presented_rects` ONCE, then calls `refresh_hover_presented` ONCE.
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
  self.commit_springs_accepted()
  self.commit_ext_accepted()

  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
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

  match st_opt {
    Some(st) => {
      st.accepted_extra_presented_rects.clear()
      st.accepted_maps.clear()
    }
    None => ()
  }
  if scold.has_layer_stack && self.is_valid(self.root) {
    scold.accepted_layers.clear()
    scold.accepted_inert_floor = scold.inert_floor
    let xforms_opt = match st_opt {
      Some(st) => Some(st.accepted_local_xforms)
      None => None
    }
    for li = 0; li < scold.layers.length(); li = li + 1 {
      let layer = scold.layers[li]
      if !self.is_valid(layer.id) {
        continue
      }
      let exiting = (layer.flags & layer_flag_exiting) != 0U
      let r = self.rects[layer.id.idx]
      let lrect = @nb.Rect::new(r.x, r.y, r.w, r.h)
      let hit_start = self.accepted_hits.length()
      if li >= scold.inert_floor && !exiting {
        self.publish_node_snapshot_presented(
          layer.id.idx,
          0.0,
          0.0,
          Affine2D::identity(),
          vp,
          st_opt,
        )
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
      let mut anchor_pres = @nb.Rect::zero()
      let mut has_anchor_pres = false
      if layer.has_anchor_rect && layer.anchor.anchor_key != 0UL {
        let aid = self.find_unique_by_key(layer.anchor.anchor_key)
        if self.is_valid(aid) {
          match st_opt {
            Some(st) => {
              let _ = self.freeze_extra_presented_rect(st, aid, vp)
              let (aox, aoy, am, a_anc_clip) = self.compose_chain_for_slot(
                aid.idx,
                Some(st.accepted_local_xforms),
                vp,
              )
              let alr = self.rects[aid.idx]
              let (apx, apy, apw, aph) = am.map_rect_d(
                aox,
                aoy,
                alr.w.to_double(),
                alr.h.to_double(),
              )
              let ap_raw = @nb.Rect::new(
                Float::from_double(apx),
                Float::from_double(apy),
                Float::from_double(apw),
                Float::from_double(aph),
              )
              match ap_raw.intersect(a_anc_clip) {
                Some(cr) if cr.w > 0.0 && cr.h > 0.0 => {
                  anchor_pres = cr
                  has_anchor_pres = true
                }
                _ => ()
              }
            }
            None => ()
          }
        }
      }
      // Also freeze ancestor-clipped presented rect of layer wrapper itself (for empty-hit fallback)
      let layer_pres_raw = match xforms_opt {
        Some(_) => {
          let (ox, oy, m, _) = self.compose_chain_for_slot(
            layer.id.idx,
            xforms_opt,
            vp,
          )
          let (px, py, pw, ph) = m.map_rect_d(
            ox,
            oy,
            r.w.to_double(),
            r.h.to_double(),
          )
          @nb.Rect::new(
            Float::from_double(px),
            Float::from_double(py),
            Float::from_double(pw),
            Float::from_double(ph),
          )
        }
        None => lrect
      }
      let layer_pres = match layer_pres_raw.intersect(vp) {
        Some(cr) => cr
        None => @nb.Rect::zero()
      }
      scold.accepted_layers.push({
        id: layer.id,
        layer_idx: li,
        flags: layer.flags,
        logical_parent_layer: layer.logical_parent_layer,
        rect: layer_pres,
        anchor_id,
        anchor_rect: anc_log_r,
        has_anchor_rect: has_anc_log,
        anchor_presented_rect: anchor_pres,
        has_anchor_presented: has_anchor_pres,
        clipped_regions,
        clipped_region_ids,
        action_scope: layer.action_scope,
        action_slot: layer.action_slot,
      })
    }
  } else if rebuild && self.is_valid(self.root) {
    self.publish_node_snapshot_presented(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      vp,
      st_opt,
    )
  }

  // Freeze focused_node presented rect even if clipped outside viewport (for audit #4 & presented_rect).
  if self.focused_node.is_present() {
    match st_opt {
      Some(st) => {
        let _ = self.freeze_extra_presented_rect(st, self.focused_node, vp)
      }
      None => ()
    }
  }

  let _ = self.refresh_hover_presented()
}
