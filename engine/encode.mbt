///|
/// Edge-consistent physical pixel snapping in Int64 (`docs/phase1-spec.md` §3.1)
/// so huge coordinates never wrap Int32 during `px1 - px0` subtraction.
pub fn snap_edge_px_i64(pt : Float, scale : Float) -> Int64 {
  let prod = @nb.sanitize_float(pt).to_double() *
    @nb.sanitize_float(scale).to_double()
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
  parent_origin_x : Float,
  parent_origin_y : Float,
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
  let abs_x = parent_origin_x + r.x
  let abs_y = parent_origin_y + r.y
  let st = self.layouts[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))

  let px0 = snap_edge_px_i64(abs_x, scale)
  let py0 = snap_edge_px_i64(abs_y, scale)
  let px1 = snap_edge_px_i64(abs_x + r.w, scale)
  let py1 = snap_edge_px_i64(abs_y + r.h, scale)
  let pw = if px1 > px0 { px1 - px0 } else { 0L }
  let ph = if py1 > py0 { py1 - py0 } else { 0L }

  let mut node_opacity : Float = 1.0
  match self.paints[slot] {
    Some(p) => {
      node_opacity = p.opacity
      let quad : NbQuad = {
        x: Float::from_double(px0.to_double()),
        y: Float::from_double(py0.to_double()),
        w: Float::from_double(pw.to_double()),
        h: Float::from_double(ph.to_double()),
        r_tl: p.radius.tl * scale,
        r_tr: p.radius.tr * scale,
        r_br: p.radius.br * scale,
        r_bl: p.radius.bl * scale,
        fill: p.bg,
        border: p.border_color,
        border_width: bw_pt * scale,
        shadow_blur: p.shadow_blur_pt * scale,
        shadow: p.shadow_color,
        shadow_offset_y: p.shadow_offset_y_pt * scale,
        shadow_offset_x: p.shadow_offset_x_pt * scale,
      }
      // Cull quads (including their 3*sigma shadow outset) completely outside the active clip rect
      let b = quad_paint_bounds_px(quad)
      if b.w > 0.0 &&
        b.h > 0.0 &&
        rect_intersects_clip_i64(
          b.x.to_double(),
          b.y.to_double(),
          (b.x + b.w).to_double(),
          (b.y + b.h).to_double(),
          clip_x0,
          clip_y0,
          clip_x1,
          clip_y1,
        ) {
        enc.push_quad(quad, node_opacity)
      }
    }
    None => ()
  }

  let (sx, sy) = self.effective_scroll(slot)
  let clipped = st.overflow is Clip
  let mut child_cx0 = clip_x0
  let mut child_cy0 = clip_y0
  let mut child_cx1 = clip_x1
  let mut child_cy1 = clip_y1
  if clipped {
    let raw_cx0 = snap_edge_px_i64(abs_x + bw_pt, scale)
    let raw_cy0 = snap_edge_px_i64(abs_y + bw_pt, scale)
    let raw_cx1 = snap_edge_px_i64(abs_x + r.w - bw_pt, scale)
    let raw_cy1 = snap_edge_px_i64(abs_y + r.h - bw_pt, scale)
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
        if sp.font_epoch == self.font_epoch && sp.lines.length() > 0 {
          let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)) + bw_pt
          let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)) + bw_pt
          let tx_px = Float::from_double(
            snap_edge_px_i64(abs_x + pad_l - sx, scale).to_double(),
          )
          let ty_px = Float::from_double(
            snap_edge_px_i64(abs_y + pad_t - sy, scale).to_double(),
          )
          let color = self.text_styles[slot].color
          let scale_d = scale.to_double()
          let font_pad = max_f(
              8.0,
              @nb.sanitize_float(self.text_styles[slot].font_size_pt) *
              (0.5 : Float),
            ).to_double() *
            scale_d
          // Spec §4.2: M1.1 emits one DrawShape per visible visual line (line_start=i, line_count=1).
          for li = 0; li < sp.lines.length(); li = li + 1 {
            let ln = sp.lines[li]
            let l_top = ty_px.to_double() +
              (ln.baseline_y_pt - ln.ascent_pt).to_double() * scale_d -
              font_pad
            let l_bot = ty_px.to_double() +
              (ln.baseline_y_pt + ln.descent_pt + ln.leading_pt).to_double() *
              scale_d +
              font_pad
            let l_left = tx_px.to_double() - font_pad
            let l_right = tx_px.to_double() +
              ln.width_pt.to_double() * scale_d +
              font_pad
            if rect_intersects_clip_i64(
                l_left, l_top, l_right, l_bot, child_cx0, child_cy0, child_cx1, child_cy1,
              ) {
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
        }
      None => ()
    }
    if clipped {
      enc.pop_clip()
    }
    return
  }

  let child_origin_x = abs_x - sx
  let child_origin_y = abs_y - sy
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
