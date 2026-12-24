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
  snap_edge_px_i64_d(pt.to_double(), scale.to_double())
}

///|
/// Edge-consistent physical pixel snapping narrowed to Int32 (clamped to viewport/Int32 range).
pub fn snap_edge_px(pt : Float, scale : Float) -> Int32 {
  let v = snap_edge_px_i64_d(pt.to_double(), scale.to_double())
  clamp_i64(v, -2_147_483_648L, 2_147_483_647L).to_int()
}

///|
/// Emit a pure flat overlay quad (selection highlight, marked underline, or caret) anchored to
/// the exact `DrawShape` pixel origin `(tx_px, ty_px)` with independent clip culling, at least one
/// pixel wide and high.
fn push_overlay_quad(
  enc : PacketEncoder,
  tx_px : Double,
  ty_px : Double,
  local_rect : @nb.Rect,
  scale_d : Double,
  color : @nb.Color,
  node_opacity : Float,
  clip : PixelClip,
) -> Unit {
  if color.a() == 0 || local_rect.w <= 0.0 || local_rect.h <= 0.0 {
    return
  }
  let x0 = (tx_px + local_rect.x.to_double() * scale_d).round()
  let y0 = (ty_px + local_rect.y.to_double() * scale_d).round()
  let x1_raw = (tx_px + (local_rect.x + local_rect.w).to_double() * scale_d).round()
  let y1_raw = (ty_px + (local_rect.y + local_rect.h).to_double() * scale_d).round()
  let w_px = if x1_raw - x0 < 1.0 { 1.0 } else { x1_raw - x0 }
  let h_px = if y1_raw - y0 < 1.0 { 1.0 } else { y1_raw - y0 }
  if !clip.intersects(x0, y0, x0 + w_px, y0 + h_px) {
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
/// ADR-3: can anything this node paints still touch `clip`?
///
/// `reach_px` is `Scene::cull_reach_pt` in physical pixels: the largest distance any live
/// node's own paint is known to reach outside its layout rect. On top of it sits a 3 px
/// gutter, which covers both the 1 px asymmetric pad in `quad_paint_extents_px_d` and the
/// half pixel `snap_edge_px_i64_d` can move an edge, so a `false` answer proves every
/// primitive the node could emit was already being culled one by one. A rect that is not
/// finite, or inside out, answers `true`.
fn node_touches_clip(
  clip : PixelClip,
  abs_x : Double,
  abs_y : Double,
  w_d : Double,
  h_d : Double,
  reach_px : Double,
  scale_d : Double,
) -> Bool {
  guard w_d >= 0.0 && h_d >= 0.0 && reach_px >= 0.0 else { return true }
  let pad = reach_px + 3.0
  let x0 = abs_x * scale_d
  let y0 = abs_y * scale_d
  let x1 = (abs_x + w_d) * scale_d
  let y1 = (abs_y + h_d) * scale_d
  guard x1 >= x0 && y1 >= y0 else { return true }
  clip.intersects(x0 - pad, y0 - pad, x1 + pad, y1 + pad)
}

///|
/// Exact per-line visibility shared by the ADR-3 pre-pass and the emission loop: a visual
/// line paints iff its inked box (2 px gutter) still touches `clip`. A line whose shaper
/// reported no ink bounds for non-empty text is kept conservatively.
fn shaped_line_touches_clip(
  ln : ShapedLine,
  tx_px_d : Double,
  ty_px_d : Double,
  scale_d : Double,
  clip : PixelClip,
) -> Bool {
  let has_ink = ln.ink_right_pt > ln.ink_left_pt &&
    ln.ink_bottom_pt > ln.ink_top_pt
  if !has_ink {
    return ln.utf16_len > 0 && !clip.is_empty()
  }
  let baseline_y_px = (ty_px_d + ln.baseline_y_pt.to_double() * scale_d).round()
  let gutter = 2.0
  clip.intersects(
    tx_px_d + ln.ink_left_pt.to_double() * scale_d - gutter,
    baseline_y_px + ln.ink_top_pt.to_double() * scale_d - gutter,
    tx_px_d + ln.ink_right_pt.to_double() * scale_d + gutter,
    baseline_y_px + ln.ink_bottom_pt.to_double() * scale_d + gutter,
  )
}

///|
/// `tint` replaces the color of the quads that have none, and leaves them out when it is
/// transparent too.
fn push_text_quads(
  enc : PacketEncoder,
  quads : Array[OverlayQuad],
  tint : @nb.Color,
  tx_px : Double,
  ty_px : Double,
  scale_d : Double,
  opacity : Float,
  clip : PixelClip,
) -> Unit {
  for q in quads {
    push_overlay_quad(
      enc,
      tx_px,
      ty_px,
      q.rect,
      scale_d,
      if q.color.a() == 0 {
        tint
      } else {
        q.color
      },
      opacity,
      clip,
    )
  }
}

///|
/// Shared NBFP v1 text emission for all three encode paths: selection highlight quads
/// below the glyphs, the `DrawShape` visual lines, then marked underlines and the caret
/// above them, each culled independently against `clip`.
///
/// Callers reach here only once ADR-3 has found the node's grown rect to touch `clip`;
/// `cull_reach_pt` covers glyph ink and the overlay rects, so no separate paragraph-level
/// cull is needed and the per-line test below stays the only one.
///
/// `m` is what the node is drawn under. The anchor is mapped already; from there everything here,
/// the quads as well as the glyphs, is as large as `m` makes text.
fn Scene::encode_text_layers(
  self : Scene,
  slot : Int32,
  sp : ShapedParagraph,
  color : @nb.Color,
  tx_px_d : Double,
  ty_px_d : Double,
  scale_d : Double,
  m : Affine2D,
  opacity : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit {
  let zoom = shape_zoom(m.text)
  let scale_d = text_px_per_pt(m, scale_d)
  // Validate TextOverlay strictly against current (shape_id, font_epoch) so stale overlays
  // are never painted across NeedReshape or Retry.
  let valid_ov : TextOverlay? = match self.text_overlays.get(slot) {
    Some(ov) if ov.shape_id == sp.shape_id && ov.font_epoch == sp.font_epoch =>
      Some(ov)
    _ => None
  }
  let runs = self.text_styles[slot].format.runs
  if runs is Some(r) {
    push_text_quads(
      enc,
      r.below,
      color,
      tx_px_d,
      ty_px_d,
      scale_d,
      opacity,
      clip,
    )
  }
  // Layer 2 (below glyphs): selection highlight quads
  if valid_ov is Some(ov) {
    push_text_quads(
      enc,
      ov.selection_rects,
      @nb.Color::transparent(),
      tx_px_d,
      ty_px_d,
      scale_d,
      opacity,
      clip,
    )
  }
  // Layer 3: DrawShape visual lines (culled independently from overlays)
  for li = 0; li < sp.lines.length(); li = li + 1 {
    let ln = sp.lines[li]
    if shaped_line_touches_clip(ln, tx_px_d, ty_px_d, scale_d, clip) {
      enc.push_shape(
        sp.shape_id,
        li.reinterpret_as_uint(),
        1U,
        Float::from_double(tx_px_d + ln.x_pt.to_double() * scale_d),
        Float::from_double(ty_px_d + ln.y_pt.to_double() * scale_d),
        color,
        opacity,
        zoom~,
      )
    }
  }
  if runs is Some(r) {
    push_text_quads(
      enc,
      r.above,
      color,
      tx_px_d,
      ty_px_d,
      scale_d,
      opacity,
      clip,
    )
  }
  // Layer 4 (above glyphs): marked underlines and caret bar (paints even on empty text!)
  match valid_ov {
    Some(ov) => {
      push_text_quads(
        enc,
        ov.marked_underlines,
        @nb.Color::transparent(),
        tx_px_d,
        ty_px_d,
        scale_d,
        opacity,
        clip,
      )
      match ov.caret_rect {
        Some(cr) =>
          push_overlay_quad(
            enc,
            tx_px_d,
            ty_px_d,
            cr,
            scale_d,
            ov.caret_color,
            opacity,
            clip,
          )
        None => ()
      }
    }
    None => ()
  }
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
  if desktop_popups() && self.has_popup_planes() {
    return self.encode_ext(
        viewport_w_pt, viewport_h_pt, scale_factor, clear_color, 0U,
      ).0
  }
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
      1.0,
      0.0,
      0.0,
      scale,
      { x0: 0L, y0: 0L, x1: vw_i64, y1: vh_i64, },
      enc,
    )
  }
  enc.finish()
}

///|
fn Scene::encode_text_line_numbers(
  self : Scene,
  slot : Int32,
  origin_x : Double,
  origin_y : Double,
  transform : Affine2D,
  opacity : Float,
  scale : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit {
  let source_slot = self.next_sibling[slot]
  guard source_slot >= 0 &&
    self.shaped[slot] is Some(numbers) &&
    self.shaped[source_slot] is Some(source) &&
    numbers.font_epoch == self.font_epoch &&
    source.font_epoch == self.font_epoch else {
    return
  }
  let text = self.texts[source_slot]
  let source_style = self.layouts[source_slot]
  let rect = self.rects[source_slot]
  let parent_slot = self.parents[slot]
  let scroll_x = if parent_slot >= 0 {
    self.effective_scroll(parent_slot).0
  } else {
    0.0
  }
  let scale_d = scale.to_double()
  let (right_pt, top_pt) = transform.map_point(
    origin_x +
    scroll_x +
    rect.x.to_double() +
    (source_style.pad_l - 8.0).to_double(),
    origin_y + rect.y.to_double() + source_style.pad_t.to_double(),
  )
  let right = snap_edge_px_i64_d(right_pt, scale_d).to_double()
  let top = snap_edge_px_i64_d(top_pt, scale_d).to_double()
  let zoom = shape_zoom(transform.text)
  let scale_d = text_px_per_pt(transform, scale_d)
  let source_lines = editable_visual_lines(
    text,
    source,
    self.text_styles[source_slot].font_size_pt,
  )
  let mut index = 0
  for line in source_lines {
    let at = line.utf16_start
    if at > 0 && text[at - 1] != 0x0A {
      continue
    }
    if index >= numbers.lines.length() {
      break
    }
    let label = numbers.lines[index]
    let baseline = (top + line.baseline_y_pt.to_double() * scale_d).round()
    let left = right - label.width_pt.to_double() * scale_d
    if clip.intersects(
        left - 2.0,
        baseline + label.ink_top_pt.to_double() * scale_d - 2.0,
        right + 2.0,
        baseline + label.ink_bottom_pt.to_double() * scale_d + 2.0,
      ) {
      enc.push_shape(
        numbers.shape_id,
        index.reinterpret_as_uint(),
        1U,
        Float::from_double(left),
        Float::from_double(
          baseline - (label.baseline_y_pt - label.y_pt).to_double() * scale_d,
        ),
        self.text_styles[slot].color,
        opacity,
        zoom~,
      )
    }
    index += 1
  }
}

///|
/// The glyph anchor snaps independently of the box. Preserve the final
/// pixel row only for fitting text, before intersecting the parent clip.
fn Scene::clip_bottom(
  self : Scene,
  slot : Int32,
  y : Double,
  bottom : Double,
  bw : Double,
  m : Affine2D,
  scale : Double,
  edge : Int64,
) -> Int64 {
  guard self.kinds[slot] is Text && self.shaped[slot] is Some(sp) else {
    return edge
  }
  let st = self.layouts[slot]
  let top = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() + bw
  let origin = m.ty + m.sy * (y + top)
  let height = sp.height_pt.to_double() * text_px_per_pt(m, scale)
  guard height > 0.0 && height <= (bottom - origin + 0.015625) * scale else {
    return edge
  }
  let (_, scroll) = self.effective_scroll(slot)
  let anchor = snap_edge_px_i64_d(m.ty + m.sy * (y + top - scroll), scale)
  let needed = anchor + height.ceil().to_int64()
  if needed > edge {
    needed
  } else {
    edge
  }
}

///|
fn Scene::encode_node(
  self : Scene,
  slot : Int32,
  parent_opacity : Float,
  parent_origin_x : Double,
  parent_origin_y : Double,
  scale : Float,
  clip : PixelClip,
  enc : PacketEncoder,
) -> Unit raise PacketError {
  let rp = self.resolved_paints[slot]
  let node_opacity = parent_opacity *
    @nb.sanitize_float(rp.opacity).clamp(min=0.0, max=1.0)
  if node_opacity <= 0.0 {
    return
  }
  if (self.control_flags[slot] & ctrl_text_line_numbers) != 0U {
    self.encode_text_line_numbers(
      slot, parent_origin_x, parent_origin_y, laid_out, node_opacity, scale, clip,
      enc,
    )
    return
  }
  let r = self.rects[slot]
  let abs_x = parent_origin_x + r.x.to_double()
  let abs_y = parent_origin_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let scale_d = scale.to_double()
  let st = self.layouts[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()

  // ADR-3: everything this node can paint -- body quad, shadow spread, focus outline, glyph
  // ink and the text overlays anchored with it -- lies inside its layout rect grown by
  // `cull_reach_pt`, so one intersection decides whether it contributes a single byte.
  let own_visible = node_touches_clip(
    clip,
    abs_x,
    abs_y,
    w_d,
    h_d,
    self.cull_reach_pt.to_double() * scale_d,
    scale_d,
  )
  if rp.has_quad && own_visible {
    let px0 = snap_edge_px_i64_d(abs_x, scale_d)
    let py0 = snap_edge_px_i64_d(abs_y, scale_d)
    let px1 = snap_edge_px_i64_d(abs_x + w_d, scale_d)
    let py1 = snap_edge_px_i64_d(abs_y + h_d, scale_d)
    let pw = if px1 > px0 { px1 - px0 } else { 0L }
    let ph = if py1 > py0 { py1 - py0 } else { 0L }
    let sh = if rp.shadows.length() == 0 { no_shadow } else { rp.shadows[0] }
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
      shadow_blur: sh.blur_pt * scale,
      shadow: if sh.inset {
        @nb.Color::transparent()
      } else {
        sh.color
      },
      shadow_offset_y: sh.offset_y_pt * scale,
      shadow_offset_x: sh.offset_x_pt * scale,
    }
    enc.push_clipped_quad(quad, node_opacity, clip)
  }
  // M1.2 non-layout focus outline Quad: expands outward by outline_offset + outline_width,
  // draws as a pure stroked Quad (fill.a == 0 && shadow.a == 0), subject to parent clip stack.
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
    if expand_pt <= 0 {
      inset = Some(oquad)
    } else {
      enc.push_clipped_quad(oquad, node_opacity, clip)
    }
  }

  let clipped = st.overflow is Clip
  if !own_visible && clipped {
    // A clipping container's inner clip box is inside its own rect, so `push_clip_edges`
    // would have intersected to empty and dropped the whole subtree. Returning here skips
    // the empty `PushClip` / `PopClip` pair that path still emits: same pixels, fewer bytes.
    return
  }
  let mut child_clip = clip
  if clipped {
    let raw_cx0 = snap_edge_px_i64_d(abs_x + bw_d, scale_d)
    let raw_cy0 = snap_edge_px_i64_d(abs_y + bw_d, scale_d)
    let raw_cx1 = snap_edge_px_i64_d(abs_x + w_d - bw_d, scale_d)
    let raw_cy1 = self.clip_bottom(
      slot,
      abs_y,
      abs_y + h_d - bw_d,
      bw_d,
      laid_out,
      scale_d,
      snap_edge_px_i64_d(abs_y + h_d - bw_d, scale_d),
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
          let tx_px_d = snap_edge_px_i64_d(abs_x + pad_l - sx, scale_d).to_double()
          let ty_px_d = snap_edge_px_i64_d(abs_y + pad_t - sy, scale_d).to_double()
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          self.encode_text_layers(
            slot, sp, color, tx_px_d, ty_px_d, scale_d, laid_out, node_opacity, child_clip,
            enc,
          )
        }
      None => ()
    }
  }

  let first = self.first_child[slot]
  if !own_visible && first < 0 {
    return
  }
  let (child_origin_x, child_origin_y) = self.child_origin_d(slot, abs_x, abs_y)
  // ADR-3: when `layout_box` placed these children at non-decreasing tops and no style has
  // ever asked for a negative margin, padding or gap, the first child that starts below the
  // clip box proves every child after it does too, so the walk stops instead of visiting
  // each one. Descendants cannot climb above their own ancestor's top under those styles,
  // and `cull_reach_pt` bounds how far above its rect any node's paint can reach.
  let can_stop = self.cull_layout_ordered && self.children_y_sorted[slot]
  let stop_below = child_clip.y1.to_double() +
    self.cull_reach_pt.to_double() * scale_d +
    3.0
  let order = self.measure_cache[slot].order
  let mut pos = 0
  let mut c = if order is Some(ids) { ids[0] } else { self.first_child[slot] }
  while c >= 0 {
    if can_stop &&
      (child_origin_y + self.rects[c].y.to_double()) * scale_d > stop_below {
      break
    }
    self.encode_node(
      c, node_opacity, child_origin_x, child_origin_y, scale, child_clip, enc,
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
    enc.push_clipped_quad(q, node_opacity, child_clip)
  }
  if clipped {
    enc.pop_clip()
  }
}
