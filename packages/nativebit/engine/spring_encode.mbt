///|
fn Scene::has_any_container_sub_opacity(self : Scene) -> Bool {
  for s = 0; s < self.alive.length(); s = s + 1 {
    if self.alive[s] &&
      self.first_child[s] >= 0 &&
      self.resolved_paints[s].opacity < 1.0 {
      return true
    }
  }
  false
}

///|
/// Returns true iff this frame must use `Scene::encode_presented` instead of fast `Scene::encode`.
pub fn Scene::needs_presented_encode(self : Scene) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.springs {
        Some(st) =>
          if !st.candidate_paints.is_empty() ||
            !st.candidate_local_xforms.is_empty() {
            return true
          }
        None => ()
      }
    None => ()
  }
  self.has_any_container_sub_opacity()
}

///|
fn Scene::candidate_paint_for(
  self : Scene,
  st_opt : SpringState?,
  slot : Int32,
) -> PaintProps {
  match st_opt {
    Some(st) => {
      let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
      match st.candidate_paints.get(pk) {
        Some(p) => p
        None => self.resolved_paints[slot]
      }
    }
    None => self.resolved_paints[slot]
  }
}

///|
fn Scene::local_xform_from(
  self : Scene,
  xforms : Map[UInt64, TransformStyle]?,
  slot : Int32,
) -> TransformStyle? {
  match xforms {
    Some(m) => m.get(pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }))
    None => None
  }
}

///|
/// Presentation-aware NBFP v1 encoder (`docs/phase2-p210-spring-spec.md` §4.2):
/// - Carries untransformed layout origin `(parent_layout_x, parent_layout_y)`, composed `Affine2D`,
///   and hierarchical `parent_opacity` separately down the tree.
/// - Transforms quads, focus outlines, and clips via `M`; keeps `DrawShape` and `TextOverlay` in
///   `M(text_anchor) + 1.0x glyph-local` space, or `M.text` times as large under a zoom.
pub fn Scene::encode_presented(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color : @nb.Color,
) -> FixedArray[Byte] raise PacketError {
  let clean_scale = @nb.sanitize_float(scale_factor)
  let scale : Float = if clean_scale > 0.0 { clean_scale } else { 1.0 }
  let vw_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_w_pt)), scale)
  let vh_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_h_pt)), scale)
  let vw_i64 = vw_px.to_int64()
  let vh_i64 = vh_px.to_int64()
  let fid = self.next_frame_id()
  let enc = PacketEncoder::new(fid, vw_px, vh_px, scale, clear_color)
  let scold = self.ensure_cold()
  scold.begin_turns(fid, 0.0)
  let st_opt = scold.springs
  if self.is_valid(self.root) {
    self.encode_node_presented(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      1.0,
      st_opt,
      scale,
      { x0: 0L, y0: 0L, x1: vw_i64, y1: vh_i64, },
      enc,
    )
  }
  enc.finish()
}

///|
fn Scene::encode_node_presented(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  parent_m : Affine2D,
  parent_opacity : Float,
  st_opt : SpringState?,
  scale : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit raise PacketError {
  let r = self.rects[slot]
  let abs_x = parent_layout_x + r.x.to_double()
  let abs_y = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let xforms_opt = match st_opt {
    Some(st) => Some(st.candidate_local_xforms)
    None => None
  }
  let m = match self.local_xform_from(xforms_opt, slot) {
    Some(lxf) => compose_node_affine(parent_m, abs_x, abs_y, w_d, h_d, lxf)
    None => parent_m
  }

  let rp = self.candidate_paint_for(st_opt, slot)
  let own_op = @nb.sanitize_float(rp.opacity).clamp(min=0.0, max=1.0)
  let eff_opacity : Float = (parent_opacity * own_op).clamp(min=0.0, max=1.0)
  if eff_opacity <= 0.0 {
    return
  }

  if (self.control_flags[slot] & ctrl_text_line_numbers) != 0U {
    self.encode_text_line_numbers(
      slot, parent_layout_x, parent_layout_y, m, eff_opacity, scale, clip, enc,
    )
    return
  }

  let scale_d = scale.to_double()
  let st = self.layouts[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()
  let min_ms_f = Float::from_double(if m.sx <= m.sy { m.sx } else { m.sy })
  let msx_f = Float::from_double(m.sx)
  let msy_f = Float::from_double(m.sy)
  let (bx_pt, by_pt, bw_box, bh_box) = m.map_rect_d(abs_x, abs_y, w_d, h_d)
  // ADR-3, same rule as `encode_node_ext`.
  let own_visible = node_touches_clip(
    clip,
    bx_pt,
    by_pt,
    bw_box,
    bh_box,
    self.reach_px(m, scale_d),
    scale_d,
  )

  if rp.has_quad && own_visible {
    let (px0_pt, py0_pt, pw_pt, ph_pt) = m.map_rect_d(abs_x, abs_y, w_d, h_d)
    let px0 = snap_edge_px_i64_d(px0_pt, scale_d)
    let py0 = snap_edge_px_i64_d(py0_pt, scale_d)
    let px1 = snap_edge_px_i64_d(px0_pt + pw_pt, scale_d)
    let py1 = snap_edge_px_i64_d(py0_pt + ph_pt, scale_d)
    let pw = if px1 > px0 { px1 - px0 } else { 0L }
    let ph = if py1 > py0 { py1 - py0 } else { 0L }
    let sh = rp.first_shadow()
    let quad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: rp.radius.tl * min_ms_f * scale,
      r_tr: rp.radius.tr * min_ms_f * scale,
      r_br: rp.radius.br * min_ms_f * scale,
      r_bl: rp.radius.bl * min_ms_f * scale,
      fill: rp.bg,
      border: rp.border_color,
      border_width: bw_pt * min_ms_f * scale,
      shadow_blur: sh.blur_pt * min_ms_f * scale,
      shadow: if sh.inset {
        @nb.Color::transparent()
      } else {
        sh.color
      },
      shadow_offset_y: sh.offset_y_pt * msy_f * scale,
      shadow_offset_x: sh.offset_x_pt * msx_f * scale,
    }
    enc.push_clipped_quad(quad, eff_opacity, clip)
  }

  let mut inset : NbQuad? = None
  let ow_pt = max_f(0.0, @nb.sanitize_float(rp.outline_width_pt))
  if ow_pt > 0.0 &&
    rp.outline_color.a() > 0 &&
    r.w > 0.0 &&
    r.h > 0.0 &&
    own_visible {
    let ooff_pt = @nb.sanitize_float(rp.outline_offset_pt)
    let expand_pt = ooff_pt + ow_pt
    let expand_d = expand_pt.to_double()
    let (ox0_pt, oy0_pt, ow_pt_m, oh_pt_m) = m.map_rect_d(
      abs_x - expand_d,
      abs_y - expand_d,
      w_d + expand_d * 2.0,
      h_d + expand_d * 2.0,
    )
    let ox0 = snap_edge_px_i64_d(ox0_pt, scale_d)
    let oy0 = snap_edge_px_i64_d(oy0_pt, scale_d)
    let ox1 = snap_edge_px_i64_d(ox0_pt + ow_pt_m, scale_d)
    let oy1 = snap_edge_px_i64_d(oy0_pt + oh_pt_m, scale_d)
    let ow_px = if ox1 > ox0 { ox1 - ox0 } else { 0L }
    let oh_px = if oy1 > oy0 { oy1 - oy0 } else { 0L }
    let expand_px = max_f(0.0, expand_pt * min_ms_f * scale)
    let or_tl = if rp.radius.tl > 0.0 {
      rp.radius.tl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_tr = if rp.radius.tr > 0.0 {
      rp.radius.tr * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_br = if rp.radius.br > 0.0 {
      rp.radius.br * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_bl = if rp.radius.bl > 0.0 {
      rp.radius.bl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let oquad : NbQuad = {
      x: Float::from_double(ox0.to_double()),
      y: Float::from_double(oy0.to_double()),
      w: Float::from_double(ow_px.to_double()),
      h: Float::from_double(oh_px.to_double()),
      r_tl: or_tl,
      r_tr: or_tr,
      r_br: or_br,
      r_bl: or_bl,
      fill: @nb.Color::transparent(),
      border: rp.outline_color,
      border_width: ow_pt * min_ms_f * scale,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    if expand_pt <= 0 {
      inset = Some(oquad)
    } else {
      enc.push_clipped_quad(oquad, eff_opacity, clip)
    }
  }

  let clipped = st.overflow is Clip
  if !own_visible && clipped {
    return
  }
  let mut child_clip = clip
  if clipped {
    let (icx_pt, icy_pt, icw_pt, ich_pt) = m.map_rect_d(
      abs_x + bw_d,
      abs_y + bw_d,
      max_d(0.0, w_d - bw_d * 2.0),
      max_d(0.0, h_d - bw_d * 2.0),
    )
    let raw_cx0 = snap_edge_px_i64_d(icx_pt, scale_d)
    let raw_cy0 = snap_edge_px_i64_d(icy_pt, scale_d)
    let raw_cx1 = snap_edge_px_i64_d(icx_pt + icw_pt, scale_d)
    let raw_cy1 = self.clip_bottom(
      slot,
      abs_y,
      icy_pt + ich_pt,
      bw_d,
      m,
      scale_d,
      snap_edge_px_i64_d(icy_pt + ich_pt, scale_d),
    )
    child_clip = enc.push_clip_edges(raw_cx0, raw_cy0, raw_cx1, raw_cy1)
    if child_clip.is_empty() {
      enc.pop_clip()
      return
    }
  }

  if self.kinds[slot] is Text {
    match self.shaped[slot] {
      Some(sp) =>
        if own_visible && sp.font_epoch == self.font_epoch {
          let (sx, sy) = self.effective_scroll(slot)
          let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() +
            bw_d
          let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() +
            bw_d
          // Transform ONLY the text anchor via M; keep glyph-local offsets at 1.0x (NBFP v1 contract).
          let (tx_pt, ty_pt) = m.map_point(
            abs_x + pad_l - sx,
            abs_y + pad_t - sy,
          )
          let tx_px_d = snap_edge_px_i64_d(tx_pt, scale_d).to_double()
          let ty_px_d = snap_edge_px_i64_d(ty_pt, scale_d).to_double()
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          self.encode_text_layers(
            slot, sp, color, tx_px_d, ty_px_d, scale_d, m, eff_opacity, child_clip,
            enc,
          )
        }
      None => ()
    }
  }

  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x, abs_y)
  // ADR-3, same stop rule as `encode_node_ext`.
  let can_stop = self.cull_layout_ordered &&
    self.children_y_sorted[slot] &&
    self.cull_xforms_idle(st_opt)
  let stop_below = child_clip.y1.to_double() + self.reach_px(m, scale_d) + 3.0
  let order = self.measure_cache[slot].order
  let mut pos = 0
  let mut c = if order is Some(ids) { ids[0] } else { self.first_child[slot] }
  while c >= 0 {
    if can_stop &&
      m.map_point(
        child_ox + self.rects[c].x.to_double(),
        child_oy + self.rects[c].y.to_double(),
      ).1 *
      scale_d >
      stop_below {
      break
    }
    self.encode_node_presented(
      c, child_ox, child_oy, m, eff_opacity, st_opt, scale, child_clip, enc,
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

  if inset is Some(q) {
    enc.push_clipped_quad(q, eff_opacity, child_clip)
  }
  if clipped {
    enc.pop_clip()
  }
}

///|
/// Compute composed `Affine2D`, layout origin `(abs_x, abs_y)`, and presented ancestor clip
/// for `slot` by walking its ancestor chain top-down using `xforms`. In a turned group, which comes
/// last, map and clip are its own.
fn Scene::compose_chain_for_slot(
  self : Scene,
  slot : Int32,
  frame : FrameXforms,
  vp : @nb.Rect,
) -> (Double, Double, Affine2D, @nb.Rect, Turn?) {
  let chain : Array[Int32] = []
  let mut cur = slot
  let mut steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && self.alive[cur] && steps < limit {
    chain.push(cur)
    cur = self.parents[cur]
    steps = steps + 1
  }
  let mut parent_ox = 0.0
  let mut parent_oy = 0.0
  let mut m = Affine2D::identity()
  let mut clip = vp
  let mut turn : Turn? = None
  let turns = match frame {
    Laid => no_turns
    Frame(_, turns) | Settled(_, turns) => turns
  }
  let mut idx = chain.length() - 1
  while idx >= 0 {
    let s = chain[idx]
    let r = self.rects[s]
    let ox = parent_ox + r.x.to_double()
    let oy = parent_oy + r.y.to_double()
    let w_d = r.w.to_double()
    let h_d = r.h.to_double()
    let local_xf = self.xform_in(frame, s)
    let (own_turn, own_clip) = self.enter_turn(
      turns, turn, s, local_xf, m, ox, oy, clip,
    )
    turn = own_turn
    clip = own_clip
    m = match local_xf {
      Some(lxf) => compose_node_affine(m, ox, oy, w_d, h_d, lxf)
      None => m
    }
    if idx == 0 {
      return (ox, oy, m, clip, turn)
    }
    let st = self.layouts[s]
    if st.overflow is Clip {
      let bw = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
      let (cx, cy, cw, ch) = m.map_rect_d(
        ox + bw,
        oy + bw,
        max_d(0.0, w_d - bw * 2.0),
        max_d(0.0, h_d - bw * 2.0),
      )
      let inner = @nb.Rect::new(
        Float::from_double(cx),
        Float::from_double(cy),
        Float::from_double(cw),
        Float::from_double(ch),
      )
      clip = match clip.intersect(inner) {
        Some(ic) => ic
        None => @nb.Rect::zero()
      }
    }
    let (next_ox, next_oy) = self.child_origin_d(s, ox, oy)
    parent_ox = next_ox
    parent_oy = next_oy
    idx = idx - 1
  }
  (0.0, 0.0, Affine2D::identity(), @nb.Rect::zero(), None)
}

///|
/// Pure read-only post-transform of `CaretGeometry` after all mutating phases & `evaluate_springs_and_xforms`
/// (`docs/phase2-p210-spring-spec.md` §5.1 step 6): computes `M(text_anchor) + local_caret.origin`
/// with `1.0x` caret width/height, all of the caret as much larger as the glyphs under a zoom, and
/// presented ancestor clip visibility. A field that is its own text node is one too.
pub fn Scene::materialize_presented_caret(
  self : Scene,
  outer_id : StableId,
  base_geom : CaretGeometry?,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> CaretGeometry? {
  let base_cg = match base_geom {
    Some(cg) => cg
    None => return None
  }
  if !self.is_valid(outer_id) {
    return None
  }
  let named = self.text_slot_of(outer_id)
  let ts_id = if self.is_valid(named) { named } else { outer_id }
  let text_slot = ts_id.idx
  let ov = match self.text_overlays.get(text_slot) {
    Some(o) => o
    None => return None
  }
  match self.shaped[text_slot] {
    Some(sp) if sp.shape_id == ov.shape_id && sp.font_epoch == self.font_epoch =>
      ()
    _ => return None
  }
  let local_caret = match ov.caret_rect {
    Some(lc) => lc
    None => return None
  }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  let (ox, oy, m, anc_clip, turn) = self.compose_chain_for_slot(
    text_slot,
    self.next_xforms(),
    vp,
  )
  let tst = self.layouts[text_slot]
  let tbw = max_f(0.0, @nb.sanitize_float(tst.border_width)).to_double()
  let (text_x, text_y) = self.text_start_d(text_slot, ox, oy)
  let (anchor_x, anchor_y) = m.map_point(text_x, text_y)
  let zoom = shape_zoom(m.text)
  // Intersect with text slot's own Clip if present
  let clip = if tst.overflow is Clip {
    let tr = self.rects[text_slot]
    let (cx, cy, cw, ch) = m.map_rect_d(
      ox + tbw,
      oy + tbw,
      max_d(0.0, tr.w.to_double() - tbw * 2.0),
      max_d(0.0, tr.h.to_double() - tbw * 2.0),
    )
    match
      anc_clip.intersect(
        @nb.Rect::new(
          Float::from_double(cx),
          Float::from_double(cy),
          Float::from_double(cw),
          Float::from_double(ch),
        ),
      ) {
      Some(ic) => ic
      None => @nb.Rect::zero()
    }
  } else {
    anc_clip
  }
  let vp_caret = @nb.Rect::new(
    Float::from_double(anchor_x + local_caret.x.to_double() * zoom),
    Float::from_double(anchor_y + local_caret.y.to_double() * zoom),
    local_caret.w * Float::from_double(zoom),
    local_caret.h * Float::from_double(zoom),
  )
  let visible = vp_caret.intersect(clip) is Some(_)
  guard turn is Some(t) else {
    return Some({
      caret_utf16: base_cg.caret_utf16,
      rect_pt: vp_caret,
      visible,
    })
  }
  let rect_pt = t.window_box(vp_caret)
  let visible = visible && rect_pt.intersect(window_clip(turn, clip)) is Some(_)
  Some({ caret_utf16: base_cg.caret_utf16, rect_pt, visible, })
}
