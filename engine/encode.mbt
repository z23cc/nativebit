///|
/// Edge-consistent physical pixel snapping in Int64 from `Double` logical pt.
fn snap_edge_px_i64_d(pt : Double, scale : Double) -> Int64 {
  let prod = sanitize_double(pt) * sanitize_double(scale)
  let rounded = prod.round()
  let max_d = 9_007_199_254_740_991.0
  let clamped = if rounded > max_d {
    max_d
  } else if rounded < -max_d {
    -max_d
  } else {
    rounded
  }
  clamped.to_int64()
}

///|
/// Edge-consistent physical pixel snapping in Int64 (`docs/phase1-spec.md` §3.1)
/// so huge coordinates never wrap Int32 during `px1 - px0` subtraction.
pub fn snap_edge_px_i64(pt : Float, scale : Float) -> Int64 {
  snap_edge_px_i64_d(
    @nb.sanitize_float(pt).to_double(),
    @nb.sanitize_float(scale).to_double(),
  )
}

///|
/// Edge-consistent physical pixel snapping narrowed to Int32 (clamped to viewport/Int32 range).
pub fn snap_edge_px(pt : Float, scale : Float) -> Int32 {
  let v = snap_edge_px_i64(pt, scale)
  clamp_i64(v, -2_147_483_648L, 2_147_483_647L).to_int()
}

///|
fn push_clamped_clip_i64(
  enc : PacketEncoder,
  x0 : Int64,
  y0 : Int64,
  x1 : Int64,
  y1 : Int64,
  vw : Int64,
  vh : Int64,
) -> Unit raise PacketError {
  let cx0 = clamp_i64(x0, 0L, vw)
  let cy0 = clamp_i64(y0, 0L, vh)
  let cx1 = clamp_i64(x1, 0L, vw)
  let cy1 = clamp_i64(y1, 0L, vh)
  let cw = if cx1 > cx0 { (cx1 - cx0).to_int() } else { 0 }
  let ch = if cy1 > cy0 { (cy1 - cy0).to_int() } else { 0 }
  enc.push_clip(cx0.to_int(), cy0.to_int(), cw, ch)
}

///|
fn rect_intersects_clip_i64(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  clip_x0 : Int64,
  clip_y0 : Int64,
  clip_x1 : Int64,
  clip_y1 : Int64,
) -> Bool {
  clip_x1 > clip_x0 &&
  clip_y1 > clip_y0 &&
  x1 > clip_x0.to_double() &&
  x0 < clip_x1.to_double() &&
  y1 > clip_y0.to_double() &&
  y0 < clip_y1.to_double()
}

///|
/// Emit a pure flat overlay quad (selection highlight, marked underline, or caret) anchored to
/// the exact `DrawShape` pixel origin `(tx_px, ty_px)` with independent clip culling.
fn push_overlay_quad(
  enc : PacketEncoder,
  tx_px : Double,
  ty_px : Double,
  local_rect : @nb.Rect,
  scale_d : Double,
  color : @nb.Color,
  node_opacity : Float,
  min_w_px : Int64,
  min_h_px : Int64,
  clip_x0 : Int64,
  clip_y0 : Int64,
  clip_x1 : Int64,
  clip_y1 : Int64,
) -> Unit {
  if color.a() == 0 || local_rect.w <= 0.0 || local_rect.h <= 0.0 {
    return
  }
  let x0 = (tx_px + local_rect.x.to_double() * scale_d).round()
  let y0 = (ty_px + local_rect.y.to_double() * scale_d).round()
  let x1_raw = (tx_px + (local_rect.x + local_rect.w).to_double() * scale_d).round()
  let y1_raw = (ty_px + (local_rect.y + local_rect.h).to_double() * scale_d).round()
  let w_px = if x1_raw - x0 < min_w_px.to_double() {
    min_w_px.to_double()
  } else {
    x1_raw - x0
  }
  let h_px = if y1_raw - y0 < min_h_px.to_double() {
    min_h_px.to_double()
  } else {
    y1_raw - y0
  }
  if w_px <= 0.0 || h_px <= 0.0 {
    return
  }
  if !rect_intersects_clip_i64(
      x0,
      y0,
      x0 + w_px,
      y0 + h_px,
      clip_x0,
      clip_y0,
      clip_x1,
      clip_y1,
    ) {
    return
  }
  let q : NbQuad = {
    x: Float::from_double(x0),
    y: Float::from_double(y0),
    w: Float::from_double(w_px),
    h: Float::from_double(h_px),
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: color,
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  enc.push_quad(q, node_opacity)
}

///|
/// Encode the entire `Scene` in strict paint order into an NBFP v1 binary packet.
/// Increments `scene.frame_id` monotonically on every encode.
pub fn Scene::encode(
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
  if self.is_valid(self.root) {
    self.encode_node(
      self.root.idx,
      0.0,
      0.0,
      scale,
      vw_i64,
      vh_i64,
      0L,
      0L,
      vw_i64,
      vh_i64,
      enc,
    )
  }
  enc.finish()
}

///|
fn Scene::encode_node(
  self : Scene,
  slot : Int32,
  parent_origin_x : Double,
  parent_origin_y : Double,
  scale : Float,
  vw_px : Int64,
  vh_px : Int64,
  clip_x0 : Int64,
  clip_y0 : Int64,
  clip_x1 : Int64,
  clip_y1 : Int64,
  enc : PacketEncoder,
) -> Unit raise PacketError {
  let r = self.rects[slot]
  let abs_x = parent_origin_x + r.x.to_double()
  let abs_y = parent_origin_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let scale_d = scale.to_double()
  let st = self.layouts[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()

  let px0 = snap_edge_px_i64_d(abs_x, scale_d)
  let py0 = snap_edge_px_i64_d(abs_y, scale_d)
  let px1 = snap_edge_px_i64_d(abs_x + w_d, scale_d)
  let py1 = snap_edge_px_i64_d(abs_y + h_d, scale_d)
  let pw = if px1 > px0 { px1 - px0 } else { 0L }
  let ph = if py1 > py0 { py1 - py0 } else { 0L }

  let rp = self.resolved_paints[slot]
  let node_opacity : Float = rp.opacity
  if rp.has_quad {
    let quad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: rp.radius.tl * scale,
      r_tr: rp.radius.tr * scale,
      r_br: rp.radius.br * scale,
      r_bl: rp.radius.bl * scale,
      fill: rp.bg,
      border: rp.border_color,
      border_width: bw_pt * scale,
      shadow_blur: rp.shadow_blur_pt * scale,
      shadow: rp.shadow_color,
      shadow_offset_y: rp.shadow_offset_y_pt * scale,
      shadow_offset_x: rp.shadow_offset_x_pt * scale,
    }
    // Apply node_opacity BEFORE computing 64-bit Double min/max paint extents so shadows
    // quantized to alpha=0 do not distort extents and Float x0+w cancellation cannot drop quads.
    let scaled = sanitize_quad(quad, node_opacity)
    if scaled.w > 0.0 && scaled.h > 0.0 && !quad_is_fully_transparent(scaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(scaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(quad, node_opacity)
      }
    }
  }
  // M1.2 non-layout focus outline Quad: expands outward by outline_offset + outline_width,
  // draws as a pure stroked Quad (fill.a == 0 && shadow.a == 0), subject to parent clip stack.
  let ow_pt = max_f(0.0, @nb.sanitize_float(rp.outline_width_pt))
  if ow_pt > 0.0 && rp.outline_color.a() > 0 && r.w > 0.0 && r.h > 0.0 {
    let ooff_pt = @nb.sanitize_float(rp.outline_offset_pt)
    let expand_pt = ooff_pt + ow_pt
    let expand_d = expand_pt.to_double()
    let ox0 = snap_edge_px_i64_d(abs_x - expand_d, scale_d)
    let oy0 = snap_edge_px_i64_d(abs_y - expand_d, scale_d)
    let ox1 = snap_edge_px_i64_d(abs_x + w_d + expand_d, scale_d)
    let oy1 = snap_edge_px_i64_d(abs_y + h_d + expand_d, scale_d)
    let ow_px = if ox1 > ox0 { ox1 - ox0 } else { 0L }
    let oh_px = if oy1 > oy0 { oy1 - oy0 } else { 0L }
    let expand_px = max_f(0.0, expand_pt * scale)
    let or_tl = if rp.radius.tl > 0.0 {
      rp.radius.tl * scale + expand_px
    } else {
      0.0
    }
    let or_tr = if rp.radius.tr > 0.0 {
      rp.radius.tr * scale + expand_px
    } else {
      0.0
    }
    let or_br = if rp.radius.br > 0.0 {
      rp.radius.br * scale + expand_px
    } else {
      0.0
    }
    let or_bl = if rp.radius.bl > 0.0 {
      rp.radius.bl * scale + expand_px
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
      border_width: ow_pt * scale,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    let oscaled = sanitize_quad(oquad, node_opacity)
    if oscaled.w > 0.0 && oscaled.h > 0.0 && !quad_is_fully_transparent(oscaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(oscaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(oquad, node_opacity)
      }
    }
  }

  let (sx, sy) = self.effective_scroll(slot)
  let clipped = st.overflow is Clip
  let mut child_cx0 = clip_x0
  let mut child_cy0 = clip_y0
  let mut child_cx1 = clip_x1
  let mut child_cy1 = clip_y1
  if clipped {
    let raw_cx0 = snap_edge_px_i64_d(abs_x + bw_d, scale_d)
    let raw_cy0 = snap_edge_px_i64_d(abs_y + bw_d, scale_d)
    let raw_cx1 = snap_edge_px_i64_d(abs_x + w_d - bw_d, scale_d)
    let raw_cy1 = snap_edge_px_i64_d(abs_y + h_d - bw_d, scale_d)
    push_clamped_clip_i64(enc, raw_cx0, raw_cy0, raw_cx1, raw_cy1, vw_px, vh_px)
    let clamped_x0 = clamp_i64(raw_cx0, 0L, vw_px)
    let clamped_y0 = clamp_i64(raw_cy0, 0L, vh_px)
    let clamped_x1 = clamp_i64(raw_cx1, 0L, vw_px)
    let clamped_y1 = clamp_i64(raw_cy1, 0L, vh_px)
    if clamped_x0 > child_cx0 {
      child_cx0 = clamped_x0
    }
    if clamped_y0 > child_cy0 {
      child_cy0 = clamped_y0
    }
    if clamped_x1 < child_cx1 {
      child_cx1 = clamped_x1
    }
    if clamped_y1 < child_cy1 {
      child_cy1 = clamped_y1
    }
    if child_cx1 <= child_cx0 || child_cy1 <= child_cy0 {
      enc.pop_clip()
      return
    }
  }

  if self.kinds[slot] is Text {
    match self.shaped[slot] {
      Some(sp) =>
        if sp.font_epoch == self.font_epoch {
          let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() +
            bw_d
          let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() +
            bw_d
          let tx_px_d = snap_edge_px_i64_d(abs_x + pad_l - sx, scale_d).to_double()
          let ty_px_d = snap_edge_px_i64_d(abs_y + pad_t - sy, scale_d).to_double()
          let tx_px = Float::from_double(tx_px_d)
          let ty_px = Float::from_double(ty_px_d)
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          // Validate TextOverlay strictly against current (shape_id, font_epoch) so stale overlays
          // are never painted across NeedReshape or Retry.
          let valid_ov : TextOverlay? = match self.text_overlays.get(slot) {
            Some(ov) if ov.shape_id == sp.shape_id &&
              ov.font_epoch == sp.font_epoch => Some(ov)
            _ => None
          }
          // Layer 2 (below glyphs): selection highlight quads
          match valid_ov {
            Some(ov) =>
              for sq in ov.selection_rects {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  sq.rect,
                  scale_d,
                  sq.color,
                  node_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
            None => ()
          }
          // Layer 3: DrawShape visual lines (culled independently from overlays)
          for li = 0; li < sp.lines.length(); li = li + 1 {
            let ln = sp.lines[li]
            let has_ink = ln.ink_right_pt > ln.ink_left_pt &&
              ln.ink_bottom_pt > ln.ink_top_pt
            let visible = if has_ink {
              let baseline_y_px = (ty_px_d +
              ln.baseline_y_pt.to_double() * scale_d).round()
              let gutter = 2.0
              let l_left = tx_px_d +
                ln.ink_left_pt.to_double() * scale_d -
                gutter
              let l_right = tx_px_d +
                ln.ink_right_pt.to_double() * scale_d +
                gutter
              let l_top = baseline_y_px +
                ln.ink_top_pt.to_double() * scale_d -
                gutter
              let l_bot = baseline_y_px +
                ln.ink_bottom_pt.to_double() * scale_d +
                gutter
              rect_intersects_clip_i64(
                l_left, l_top, l_right, l_bot, child_cx0, child_cy0, child_cx1, child_cy1,
              )
            } else {
              // Empty/whitespace lines have zero ink; if a custom shaper omitted ink bounds
              // for non-empty text, keep conservatively without culling.
              ln.utf16_len > 0 && child_cx1 > child_cx0 && child_cy1 > child_cy0
            }
            if visible {
              enc.push_shape(
                sp.shape_id,
                li.reinterpret_as_uint(),
                1U,
                tx_px,
                ty_px,
                color,
                node_opacity,
              )
            }
          }
          // Layer 4 (above glyphs): marked underlines and caret bar (paints even on empty text!)
          match valid_ov {
            Some(ov) => {
              for uq in ov.marked_underlines {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  uq.rect,
                  scale_d,
                  uq.color,
                  node_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
              match ov.caret_rect {
                Some(cr) =>
                  push_overlay_quad(
                    enc,
                    tx_px_d,
                    ty_px_d,
                    cr,
                    scale_d,
                    ov.caret_color,
                    node_opacity,
                    1L,
                    1L,
                    child_cx0,
                    child_cy0,
                    child_cx1,
                    child_cy1,
                  )
                None => ()
              }
            }
            None => ()
          }
        }
      None => ()
    }
    if clipped {
      enc.pop_clip()
    }
    return
  }

  let (child_origin_x, child_origin_y) = self.child_origin_d(slot, abs_x, abs_y)
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.encode_node(
      c, child_origin_x, child_origin_y, scale, vw_px, vh_px, child_cx0, child_cy0,
      child_cx1, child_cy1, enc,
    )
    c = self.next_sibling[c]
  }
  if clipped {
    enc.pop_clip()
  }
}
