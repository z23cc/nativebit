///|
/// Single-producer presentation + capability-negotiated `NBEX` v1 encoder
/// (`docs/phase2-p211-inspector-spec.md` §3.1, §4.1).
/// Returns `(base_v1_bytes, sidecar_bytes, sidecar_required_caps)`.
/// Freezes both intersected child hardware scissors and unsnapped rounded clip chains
/// (`candidate_rounds`) to be
/// atomically promoted strictly on `SubmitResult::Accepted`.
///
/// `surface_revs` are the revisions of the surfaces shown, by `SurfaceRef::pack`: a box that blurs
/// one behind it blurs again when its revision moves.
pub fn Scene::encode_ext(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color : @nb.Color,
  effective_caps : UInt32,
  surface_revs~ : Map[UInt64, UInt64] = Map([]),
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise PacketError {
  self.encode_pass(
    viewport_w_pt,
    viewport_h_pt,
    scale_factor,
    clear_color,
    effective_caps,
    surface_revs,
    sidecar => sidecar,
  )
}

///|
#inline
fn[H : HostPass] Scene::encode_pass(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color : @nb.Color,
  effective_caps : UInt32,
  surface_revs : Map[UInt64, UInt64],
  wrap : (SidecarEncoder) -> H,
  reuse_frame~ : Bool = false,
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise PacketError {
  let clean_scale = @nb.sanitize_float(scale_factor)
  let scale : Float = if clean_scale > 0.0 { clean_scale } else { 1.0 }
  let vw_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_w_pt)), scale)
  let vh_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_h_pt)), scale)
  let vw_i64 = vw_px.to_int64()
  let vh_i64 = vh_px.to_int64()
  let fid = if reuse_frame { self.frame_id() } else { self.next_frame_id() }
  let enc = PacketEncoder::new(fid, vw_px, vh_px, scale, clear_color)

  let scold = self.ensure_cold()
  let st_opt = scold.springs
  let ext = scold.ensure_ext()
  ext.candidate_frame_id = 0U
  ext.candidate_caps_used = effective_caps
  ext.candidate_rounds = FrameRounds::new()
  ext.strokes_rise = self.prune_strokes()
  ext.strokes_shown = self.accepted_strokes()
  ext.strokes_next = None
  ext.reset_candidate_blurs()
  scold.begin_turns(fid, turn_scale(effective_caps, scale))

  let sidecar = SidecarEncoder::new(fid, ext.resolved_icon_epoch)
  let active_rclips : Array[Float] = []

  if self.is_valid(self.root) {
    self.encode_node_ext(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      1.0,
      st_opt,
      ext,
      effective_caps,
      scale,
      { x0: 0L, y0: 0L, x1: vw_i64, y1: vh_i64, },
      active_rclips,
      None,
      enc,
      wrap(sidecar),
    )
  }

  if desktop_popups() {
    self.encode_popups(scold, ext, effective_caps, wrap)
  }
  let base_bytes = enc.finish()
  ext.skipped = sidecar.skipped
  let sidecar_bytes = sidecar.finish()
  if !ext.candidate_blurs.is_empty() {
    ext.seal_blurs(
      base_bytes,
      sidecar_bytes,
      sidecar.entries,
      self.font_epoch,
      surface_revs,
    )
  }
  // Stamp candidate_frame_id strictly after both base and sidecar finish without raising.
  ext.candidate_frame_id = fid
  (base_bytes, sidecar_bytes, sidecar.required_caps())
}

///|
/// Pixels per point of laid out text drawn under `m`. Whatever bounds drawn text is measured with
/// this, never with `sx` or `sy`: a box and the glyphs in it can be drawn at different sizes.
fn text_px_per_pt(m : Affine2D, scale : Double) -> Double {
  shape_zoom(m.text) * scale
}

///|
/// ADR-3: how far outside its box, in pixels, a node drawn under `m` can paint.
///
/// `cull_reach_pt` is a mixed-space scalar. Its shadow and outline part is drawn through `m`
/// and so scales with it, but its glyph ink and text overlay part is as large as the text. The
/// larger of both bounds either. `compose_node_affine` guarantees `sx > 0.0 && sy > 0.0`, so there
/// is no mirrored axis to take an absolute value of.
fn Scene::reach_px(self : Scene, m : Affine2D, scale : Double) -> Double {
  self.cull_reach_pt.to_double() *
  max_d(max_d(m.sx, m.sy) * scale, text_px_per_pt(m, scale))
}

///|
/// ADR-3: true when no node carries a non-identity transform, so every descendant still sits
/// where `layout_box` placed it and the sibling stop rule holds. `evaluate_springs_and_xforms`
/// seeds `candidate_local_xforms` from the static `base_xforms` as well and prunes whatever
/// settled back to identity, so this answers for settled transforms, not just animating ones.
fn Scene::cull_xforms_idle(self : Scene, st_opt : SpringState?) -> Bool {
  ignore(self)
  match st_opt {
    Some(st) => st.candidate_local_xforms.is_empty()
    None => true
  }
}

///|
/// Draws the pictures of a crossfade over each other in one box, laid out at `(abs_x, abs_y)`.
fn[H : HostPass] Scene::encode_faces(
  self : Scene,
  stack : PictureStack,
  draw : Map[Int32, Projection],
  abs_x : Double,
  abs_y : Double,
  w_d : Double,
  h_d : Double,
  parent_m : Affine2D,
  parent_opacity : Float,
  st_opt : SpringState?,
  ext : SceneExtState,
  effective_caps : UInt32,
  scale : Float,
  clip : PixelClip,
  active_rclips : Array[Float],
  turn : Turn?,
  enc : PacketEncoder,
  pass : H,
) -> Unit raise PacketError {
  let sidecar = pass.sidecar()
  let (x, y, w, h) = parent_m.map_rect_d(abs_x, abs_y, w_d, h_d)
  guard w > 0 && h > 0 else { return }
  let depth = active_rclips.length()
  let inner = if stack.clip {
    let k = scale.to_double()
    let l = snap_edge_px_i64_d(x, k)
    let t = snap_edge_px_i64_d(y, k)
    let r = snap_edge_px_i64_d(x + w, k)
    let b = snap_edge_px_i64_d(y + h, k)
    let next = enc.push_clip_in(turn, clip, l, t, r, b)
    if !next.is_empty() &&
      (effective_caps & host_cap_rounded_clip) != 0U &&
      round_depth(turn, active_rclips) < max_rounded_clip_depth {
      let factor = Float::from_double(parent_m.sx.min(parent_m.sy)) * scale
      let radius = stack.radius
      let width = Float::from_double((r - l).to_double())
      let height = Float::from_double((b - t).to_double())
      let corner = (f : Float) => {
        (f * factor).clamp(min=0, max=width.min(height) / 2)
      }
      let rounded = [
        Float::from_double(l.to_double()),
        Float::from_double(t.to_double()),
        width,
        height,
        corner(radius.tl),
        corner(radius.tr),
        corner(radius.br),
        corner(radius.bl),
      ]
      if rounded[4] + rounded[5] + rounded[6] + rounded[7] > 0 {
        sidecar.push_rounded_clip(
          (enc.current_cmd_count() - 1).reinterpret_as_uint(),
          rounded[0],
          rounded[1],
          width,
          height,
          rounded[4],
          rounded[5],
          rounded[6],
          rounded[7],
        )
        for x in rounded {
          active_rclips.push(x / scale)
        }
        active_rclips.push(0)
      }
    }
    next
  } else {
    clip
  }
  // Keep accepted weights independent of draw order. For opaque roots,
  // source-over needs each weight relative to the prefix it covers.
  let solid = stack.faces.all(face => {
    let root = self.candidate_paint_for(st_opt, face.id.idx)
    root.has_quad && root.bg.a() == 255 && root.opacity == 1
  })
  let mut weight = 0.0F
  for face in stack.faces {
    let i = face.id.idx
    let rw = face.rect.w.to_double()
    let rh = face.rect.h.to_double()
    guard rw > 0 && rh > 0 && !inner.is_empty() else { continue }
    let factor = match stack.mode {
      Fit => (w_d / rw).min(h_d / rh)
      Cover => (w_d / rw).max(h_d / rh)
      Unscaled => 1.0
    }
    let sx = parent_m.sx * factor
    let sy = parent_m.sy * factor
    let map = Affine2D::{
      tx: x + (w - rw * sx) / 2,
      ty: y + (h - rh * sy) / 2,
      sx,
      sy,
      text: parent_m.text * factor,
    }
    // Reuse the subtree encoder at its natural size. Clear the stack on
    // this root during recursion, then restore its own projection.
    let old = draw.get(i)
    let r = stack.radius
    let f = Float::from_double(factor)
    let corners = @nb.Corners::{
      tl: r.tl / f,
      tr: r.tr / f,
      br: r.br / f,
      bl: r.bl / f,
    }
    weight += face.alpha
    let divisor = if solid && weight > 0 { weight } else { 1.0F }
    draw[i] = {
      rect: { ..face.rect, x: 0, y: 0, },
      alpha: face.alpha / divisor,
      clip: false,
      stack: None,
      corners: Some(corners),
    }
    self.encode_node_ext(
      i, 0, 0, map, parent_opacity, st_opt, ext, effective_caps, scale, inner, active_rclips,
      turn, enc, pass,
    )
    if old is Some(p) {
      draw[i] = p
    } else {
      draw.remove(i)
    }
  }
  while active_rclips.length() > depth {
    active_rclips.pop() |> ignore
  }
  if stack.clip {
    enc.pop_clip()
  }
}

///|
/// A corner of radius `r_pt` at `k * scale` pixels a point, `inset` pixels inside its box.
fn corner_d(
  r_pt : Float,
  k : Double,
  scale : Double,
  inset : Double,
  half : Double,
) -> Double {
  clamp_d_ext(max_d(0.0, r_pt.to_double() * k * scale - inset), 0.0, half)
}

///|
/// Keeps the rounded shapes a point has to be in to hit the node: those around it, and its own
/// where `own` has its corners.
fn SceneExtState::record_rounds(
  self : SceneExtState,
  pk : UInt64,
  own : @nb.Corners?,
  x : Int64,
  y : Int64,
  w : Int64,
  h : Int64,
  k : Double,
  scale : Double,
  curve : Float,
  around : Array[Float],
) -> Unit {
  let shapes = self.candidate_rounds.shapes
  let first = shapes.length() / RoundStride
  for f in around {
    shapes.push(f)
  }
  if own is Some(r) {
    let w = w.to_double() / scale
    let h = h.to_double() / scale
    let half = (if w < h { w } else { h }) * 0.5
    let tl = corner_d(r.tl, k, 1.0, 0.0, half)
    let tr = corner_d(r.tr, k, 1.0, 0.0, half)
    let br = corner_d(r.br, k, 1.0, 0.0, half)
    let bl = corner_d(r.bl, k, 1.0, 0.0, half)
    if tl > 0.0 || tr > 0.0 || br > 0.0 || bl > 0.0 {
      shapes.push(Float::from_double(x.to_double() / scale))
      shapes.push(Float::from_double(y.to_double() / scale))
      shapes.push(Float::from_double(w))
      shapes.push(Float::from_double(h))
      shapes.push(Float::from_double(tl))
      shapes.push(Float::from_double(tr))
      shapes.push(Float::from_double(br))
      shapes.push(Float::from_double(bl))
      shapes.push(curve)
    }
  }
  let count = shapes.length() / RoundStride - first
  if count > 0 {
    self.candidate_rounds.of[pk] = (first.reinterpret_as_uint() << 4) |
      (count.reinterpret_as_uint() & 0xFU)
  }
}

///|
/// `push_content_clip` for a node that also rounds what it clips, in the box `(px0, py0, pw, ph)` of
/// whole pixels. Corners that are drawn are added to `active_rclips`.
fn Scene::push_round_content_clip(
  self : Scene,
  slot : Int32,
  pk : UInt64,
  r : @nb.Corners,
  abs_y : Double,
  px0 : Int64,
  py0 : Int64,
  pw : Int64,
  ph : Int64,
  border : Double,
  m : Affine2D,
  scale_d : Double,
  turn : Turn?,
  clip : PixelClip,
  curve : Float,
  can_round : Bool,
  active_rclips : Array[Float],
  ext : SceneExtState,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> PixelClip raise PacketError {
  let k = if m.sx <= m.sy { m.sx } else { m.sy }
  let bw_px = max_d(0.0, border * k * scale_d)
  let ix = px0.to_double() + bw_px
  let iy = py0.to_double() + bw_px
  let iw = pw.to_double() - 2.0 * bw_px
  let ih = ph.to_double() - 2.0 * bw_px
  // Collapsed-axis empty clip guard (`docs/phase2-p211-inspector-spec.md` §3.1.2)
  if iw <= 0.0 || ih <= 0.0 {
    enc.push_clip(0, 0, 0, 0)
    ext.candidate_rounds.inner[pk] = @nb.Rect::zero()
    return { x0: 0, y0: 0, x1: 0, y1: 0, }
  }
  let bottom = self.clip_bottom(
    slot,
    abs_y,
    (iy + ih) / scale_d,
    border,
    m,
    scale_d,
    (iy + ih).ceil().to_int64(),
  )
  let inner = enc.push_clip_in(
    turn,
    clip,
    ix.floor().to_int64(),
    iy.floor().to_int64(),
    (ix + iw).ceil().to_int64(),
    bottom,
  )
  if inner.is_empty() {
    ext.candidate_rounds.inner[pk] = @nb.Rect::zero()
    return inner
  }
  // Freeze the actual intersected hardware scissor for descendants (preserving self e.clip = inherited_clip).
  let scissor = inner.points(scale_d)
  ext.candidate_rounds.inner[pk] = if desktop_popups() &&
    self.cold is Some(cold) &&
    cold.popups() is Some({ drawing: Some(b), .. }) {
    { ..scissor, x: scissor.x + b.x, y: scissor.y + b.y, }
  } else {
    scissor
  }
  let half = (if iw < ih { iw } else { ih }) * 0.5
  let tl = corner_d(r.tl, k, scale_d, bw_px, half)
  let tr = corner_d(r.tr, k, scale_d, bw_px, half)
  let br = corner_d(r.br, k, scale_d, bw_px, half)
  let bl = corner_d(r.bl, k, scale_d, bw_px, half)
  if can_round &&
    (tl > 0.0 || tr > 0.0 || br > 0.0 || bl > 0.0) &&
    round_depth(turn, active_rclips) < max_rounded_clip_depth {
    let ord = enc.current_cmd_count() - 1
    sidecar.push_rounded_clip(
      ord.reinterpret_as_uint(),
      Float::from_double(ix),
      Float::from_double(iy),
      Float::from_double(iw),
      Float::from_double(ih),
      Float::from_double(tl),
      Float::from_double(tr),
      Float::from_double(br),
      Float::from_double(bl),
    )
    active_rclips.push(Float::from_double(ix / scale_d))
    active_rclips.push(Float::from_double(iy / scale_d))
    active_rclips.push(Float::from_double(iw / scale_d))
    active_rclips.push(Float::from_double(ih / scale_d))
    active_rclips.push(Float::from_double(tl / scale_d))
    active_rclips.push(Float::from_double(tr / scale_d))
    active_rclips.push(Float::from_double(br / scale_d))
    active_rclips.push(Float::from_double(bl / scale_d))
    active_rclips.push(curve)
    if curve > 0 {
      sidecar.visual_param(ord, curve)
    }
  }
  inner
}

///|
fn[H : HostPass] Scene::encode_node_ext(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  parent_m : Affine2D,
  parent_opacity : Float,
  st_opt : SpringState?,
  ext : SceneExtState,
  effective_caps : UInt32,
  scale : Float,
  clip : PixelClip,
  active_rclips : Array[Float],
  turn : Turn?,
  enc : PacketEncoder,
  pass : H,
) -> Unit raise PacketError {
  let sidecar = pass.sidecar()
  let projections = pass.projections()
  let glide : Projection? = match projections {
    None => None
    Some(draw) => draw.get(slot)
  }
  let r = match glide {
    None => self.rects[slot]
    Some(g) => g.rect
  }
  let abs_x = parent_layout_x + r.x.to_double()
  let abs_y = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  if glide is Some({ stack: Some(stack), .. }) && projections is Some(draw) {
    self.encode_faces(
      stack, draw, abs_x, abs_y, w_d, h_d, parent_m, parent_opacity, st_opt, ext,
      effective_caps, scale, clip, active_rclips, turn, enc, pass,
    )
    return
  }
  let xforms_opt = match st_opt {
    Some(st) => Some(st.candidate_local_xforms)
    None => None
  }
  let local_xf = self.local_xform_from(xforms_opt, slot)
  let m = match local_xf {
    Some(lxf) => compose_node_affine(parent_m, abs_x, abs_y, w_d, h_d, lxf)
    None => parent_m
  }

  let base = self.candidate_paint_for(st_opt, slot)
  let rp = if glide is Some({ corners: Some(radius), .. }) {
    { ..base, radius, }
  } else {
    base
  }
  let own_op = @nb.sanitize_float(rp.opacity).clamp(min=0.0, max=1.0)
  let inherited = parent_opacity
  let parent_opacity = match glide {
    None => parent_opacity
    Some(g) => parent_opacity * g.alpha
  }
  let eff_opacity : Float = (parent_opacity * own_op).clamp(min=0.0, max=1.0)
  if eff_opacity <= 0.0 {
    return
  }

  if local_xf is Some(xf) &&
    xf.turns() &&
    self.open_turn(
      turn,
      slot,
      xf,
      parent_m,
      abs_x,
      abs_y,
      clip.points(scale.to_double()),
      active_rclips,
      max_clip_depth - enc.clip_depth,
    )
    is Some(opened) {
    // The node again, now in its own group.
    let inner = opened.push(scale.to_double(), enc, sidecar)
    self.encode_node_ext(
      slot,
      parent_layout_x,
      parent_layout_y,
      parent_m,
      parent_opacity,
      st_opt,
      ext,
      effective_caps,
      scale,
      inner,
      [],
      Some(opened),
      enc,
      pass,
    )
    enc.pop_clip()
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
  let flags = self.control_flags[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()
  let min_ms_d = if m.sx <= m.sy { m.sx } else { m.sy }
  let min_ms_f = Float::from_double(min_ms_d)
  let msx_f = Float::from_double(m.sx)
  let msy_f = Float::from_double(m.sy)

  let (px0_pt, py0_pt, pw_pt, ph_pt) = m.map_rect_d(abs_x, abs_y, w_d, h_d)
  let px0 = snap_edge_px_i64_d(px0_pt, scale_d)
  let py0 = snap_edge_px_i64_d(py0_pt, scale_d)
  let px1 = snap_edge_px_i64_d(px0_pt + pw_pt, scale_d)
  let py1 = snap_edge_px_i64_d(py0_pt + ph_pt, scale_d)
  let pw = if px1 > px0 { px1 - px0 } else { 0L }
  let ph = if py1 > py0 { py1 - py0 } else { 0L }
  // ADR-3 on the transformed box: `Affine2D` carries only translation and scale, so
  // `map_rect_d` is the exact axis-aligned box and the reach scales with the larger axis.
  // In a turned group box and clip are both flat.
  let visual = if (effective_caps & host_cap_visual) != 0U &&
    ext.visual is Some(items) {
    items.get(self.slot_pack(slot))
  } else {
    None
  }
  let ink = visual.bind(v => v.ink)
  // Shadow reach adds to the shaped ink bound, including after a later reflow.
  let reach = self.reach_px(m, scale_d) +
    ext.shadow_reach_pt.to_double() * text_px_per_pt(m, scale_d)
  let own_visible = node_touches_clip(
    clip, px0_pt, py0_pt, pw_pt, ph_pt, reach, scale_d,
  )

  let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
  if ext.groups is Some(g) &&
    (g.nodes.contains(pk) || g.poses.contains(pk) || g.pictures.contains(pk)) &&
    g.nodes.get(pk).unwrap_or(g.open)(
      self,
      pk,
      enc,
      sidecar,
      pass.capture(),
      { x0: px0, y0: py0, x1: px1, y1: py1, },
      scale * msx_f,
      scale * msy_f,
      if turn is None {
        effective_caps
      } else {
        0U
      },
      active_rclips,
      scale_d,
    )
    is Some(inner) {
    if inner.is_empty() {
      return
    }
    let projected = self.ensure_cold().turns.depth is Some(d) &&
      d.planes.contains(slot)
    self.encode_node_ext(
      slot,
      parent_layout_x,
      parent_layout_y,
      parent_m,
      inherited,
      st_opt,
      ext,
      effective_caps & host_cap_backdrop_blur.lnot(),
      scale,
      inner,
      if projected {
        []
      } else {
        active_rclips
      },
      turn,
      enc,
      pass,
    )
    sidecar.open_layers.pop() |> ignore
    enc.pop_clip()
    return
  }
  let picture = sidecar.picture
  sidecar.picture = None
  let curve = if visual is Some(v) && sidecar.visual.length() <= 32768 - 80 {
    v.curve
  } else {
    0
  }
  let cap_rclip_on = (effective_caps & host_cap_rounded_clip) != 0U
  let is_opt_in_rounded = (flags & ctrl_clip_rounded) != 0U

  let own_round = if cap_rclip_on && is_opt_in_rounded && pw > 0L && ph > 0L {
    Some(rp.radius)
  } else {
    None
  }
  if own_round is Some(_) || !active_rclips.is_empty() {
    ext.record_rounds(
      pk, own_round, px0, py0, pw, ph, min_ms_d, scale_d, curve, active_rclips,
    )
  }

  let capture = pass.capture()
  if capture is Some(hosts) {
    hosts.block(self, slot, pk, turn, clip, px0, py0, pw, ph, scale, ext)
  }
  let surface_opt : SurfaceSpec? = if ext.surface_specs.is_empty() {
    None
  } else {
    ext.surface_specs.get(pk)
  }
  let watch : DrawnWatch? = if ext.drawn.is_empty() {
    None
  } else {
    ext.drawn.get(pk)
  }
  if (
      own_visible &&
      (rp.has_quad || (capture is Some(h) && h.nodes.contains(pk)))
    ) ||
    surface_opt is Some(_) ||
    watch is Some(_) {
    let mut start = enc.begin_curve(curve)
    let first = rp.first_shadow()
    let layers = own_visible &&
      rp.has_quad &&
      (effective_caps & host_cap_shadow) != 0U &&
      rp.needs_shadow_layers()
    let sh = if layers || first.inset { no_shadow } else { first }
    let quad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: rp.radius.tl * min_ms_f * scale,
      r_tr: rp.radius.tr * min_ms_f * scale,
      r_br: rp.radius.br * min_ms_f * scale,
      r_bl: rp.radius.bl * min_ms_f * scale,
      fill: if desktop_popups() &&
        self.blur_count > 0 &&
        self.cold is Some(cold) &&
        cold.popups() is Some({ drawing: Some(_), .. }) &&
        self.paints[slot] is Some(paint) &&
        paint.blurs() {
        @nb.Color(paint.backdrop_tint.to_uint() | 0xff000000U)
      } else {
        rp.bg
      },
      border: rp.border_color,
      border_width: bw_pt * min_ms_f * scale,
      shadow_blur: sh.blur_pt * min_ms_f * scale,
      shadow: sh.color,
      shadow_offset_y: sh.offset_y_pt * msy_f * scale,
      shadow_offset_x: sh.offset_x_pt * msx_f * scale,
    }
    if own_visible {
      if capture is Some(hosts) &&
        hosts.nodes.contains(pk) &&
        hosts.emit(
          self, pk, quad, turn, clip, eff_opacity, m, scale, ext, enc, st_opt,
        ) {
        return
      }
      if layers {
        enc.shadow_layers(
          sidecar,
          quad,
          rp.shadows,
          false,
          msx_f * scale,
          msy_f * scale,
          eff_opacity,
          clip,
        )
      }
    }
    if own_visible && rp.has_quad && surface_opt is None {
      // A blur has an upright source: in a group the box shows its `bg`.
      if !(turn is None &&
        self.push_blurred_quad(
          slot,
          quad,
          min_ms_f * scale,
          eff_opacity,
          clip,
          ext,
          effective_caps,
          enc,
          pass,
        )) &&
        !self.push_filled_quad(
          slot,
          pk,
          quad,
          min_ms_f * scale,
          eff_opacity,
          clip,
          ext,
          effective_caps,
          enc,
          sidecar,
        ) {
        enc.push_clipped_quad(quad, eff_opacity, clip)
      }
    }

    if (surface_opt is Some(_) || watch is Some(_)) && pw > 0L && ph > 0L {
      let before = sidecar.entries.length()
      if picture is Some(_) {
        enc.end_curve(sidecar, start, curve)
        start = enc.current_cmd_count()
      }
      self.draw_surface(
        pk,
        surface_opt,
        ink,
        watch,
        quad,
        eff_opacity,
        scale_d,
        clip,
        active_rclips,
        turn,
        { x0: px0, y0: py0, x1: px1, y1: py1, },
        effective_caps,
        enc,
        sidecar,
      )
      if picture is Some(program) && sidecar.entries.length() > before {
        enc.end_curve(sidecar, start, curve)
        sidecar.program(start, program)
        start = enc.current_cmd_count()
      }
      if surface_opt is Some(_) && rp.has_quad && own_visible {
        enc.push_clipped_quad(
          { ..quad, fill: @nb.Color::transparent(), },
          eff_opacity,
          clip,
        )
      }
    }
    if layers {
      enc.shadow_layers(
        sidecar,
        quad,
        rp.shadows,
        true,
        msx_f * scale,
        msy_f * scale,
        eff_opacity,
        clip,
      )
    }
    enc.end_curve(sidecar, start, curve)
  }
  // Declarative R8 icon box (`docs/phase2-p211-inspector-spec.md` §4.1)
  if ext.icon_sources.contains(pk) && pw > 0L && ph > 0L && own_visible {
    let tint = if rp.has_text_color {
      rp.text_color
    } else {
      self.text_styles[slot].color
    }
    let iquad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: tint,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    let iscaled = sanitize_quad(iquad, eff_opacity)
    if iscaled.w > 0.0 && iscaled.h > 0.0 && !quad_is_fully_transparent(iscaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(iscaled)
      if clip.intersects(qx0, qy0, qx1, qy1) {
        let cap_icon_on = (effective_caps & host_cap_r8_icon_atlas) != 0U
        match ext.resolved_icons.get(pk) {
          Some(icon_id) if cap_icon_on &&
            icon_id > 0U &&
            ext.resolved_icon_epoch > 0U => {
            let ord = enc.push_isolated_quad(iscaled)
            let op_u16 = (eff_opacity.clamp(min=0.0, max=1.0) *
              (65535.0 : Float))
              .round()
              .to_int()
              .clamp(min=0, max=65535)
              .reinterpret_as_uint()
            sidecar.push_icon_quad(
              ord.reinterpret_as_uint(),
              icon_id,
              tint,
              op_u16,
            )
          }
          _ => enc.quads.push(iscaled)
        }
      }
    }
  }

  let outline = if own_visible && rp.outline_width_pt > 0 {
    rp.outline_box(m, abs_x, abs_y, w_d, h_d, scale)
  } else {
    None
  }
  if outline is Some(quad) && rp.outline_reach() > 0 {
    let start = enc.begin_curve(curve)
    enc.push_clipped_quad(quad, eff_opacity, clip)
    enc.end_curve(sidecar, start, curve)
  }

  let clipped = st.overflow is Clip || glide is Some({ clip: true, .. })
  if !own_visible && clipped {
    // The inner clip box sits inside this rect, so `push_clip_edges` would have intersected
    // to empty and taken the whole subtree with it -- including any transformed descendant,
    // which is still scissored to `child_clip`. Publishing the same zero child scissor keeps
    // `publish_node_snapshot_presented` reading exactly what the empty-clip path left it.
    if is_opt_in_rounded {
      ext.candidate_rounds.inner[pk] = @nb.Rect::zero()
    }
    return
  }
  let depth_outside = active_rclips.length()
  let child_clip = if clipped {
    let inner = if is_opt_in_rounded {
      self.push_round_content_clip(
        slot,
        pk,
        rp.radius,
        abs_y,
        px0,
        py0,
        pw,
        ph,
        bw_d,
        m,
        scale_d,
        turn,
        clip,
        curve,
        cap_rclip_on,
        active_rclips,
        ext,
        enc,
        sidecar,
      )
    } else {
      self.push_content_clip(
        slot, abs_x, abs_y, w_d, h_d, bw_d, m, scale_d, turn, clip, enc,
      )
    }
    if inner.is_empty() {
      enc.pop_clip()
      return
    }
    inner
  } else {
    clip
  }

  if ext.strokes is Some(sets) && sets.get(pk) is Some(set) {
    set.encode(
      pk, abs_x, abs_y, m, eff_opacity, scale_d, turn, child_clip, active_rclips,
      effective_caps, ext, enc, sidecar,
    )
  }

  if self.kinds[slot] is Text {
    match self.shaped[slot] {
      Some(sp) =>
        if own_visible && sp.font_epoch == self.font_epoch {
          let (tx_px_d, ty_px_d) = self.text_anchor_px(
            slot, st, bw_d, abs_x, abs_y, m, scale_d,
          )
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          let first_cmd = enc.current_cmd_count()
          let child_clip = match ink {
            None => child_clip
            Some(effect) =>
              (effect.clip)(
                child_clip,
                Float::from_double(text_px_per_pt(m, scale_d)),
              )
          }
          self.encode_text_layers(
            slot, sp, color, tx_px_d, ty_px_d, scale_d, m, eff_opacity, child_clip,
            enc,
          )
          if ink is Some(effect) {
            (effect.emit)(
              enc,
              sidecar,
              Some(sp),
              first_cmd,
              Float::from_double(text_px_per_pt(m, scale_d)),
            )
          }
          let fill = self.text_fill(slot, effective_caps)
          if !fill.is_none() {
            self.push_text_fill(
              slot,
              fill,
              ext.fill_motions.get(pk),
              sp,
              color,
              (px0.to_double(), py0.to_double(), pw.to_double(), ph.to_double()),
              min_ms_d * scale_d,
              (tx_px_d, ty_px_d),
              text_px_per_pt(m, scale_d),
              first_cmd,
              child_clip,
              ext,
              enc,
              sidecar,
            )
          }
        }
      None => ()
    }
  }

  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x, abs_y)
  // ADR-3: same stop rule as the plain path, additionally retired while any spring holds a
  // candidate transform, because a transformed descendant is not bound by the top
  // `layout_box` placed it at.
  if turn is None &&
    (effective_caps & (host_cap_visual | host_cap_group)) ==
    (host_cap_visual | host_cap_group) &&
    ext.groups is Some(g) &&
    g.lenses.get(pk) is Some(prepare) {
    prepare(self, slot, px0_pt + pw_pt / 2, py0_pt + ph_pt / 2, g)
  }
  let depth = self.ensure_cold().turns.depth
  let can_stop = depth is None &&
    projections is None &&
    self.cull_layout_ordered &&
    self.children_y_sorted[slot] &&
    self.cull_xforms_idle(st_opt) &&
    !ext.strokes_rise
  let stop_below = child_clip.y1.to_double() + reach + 3.0
  let order = if depth is Some(d) && d.order.get(slot) is Some(o) {
    Some(o)
  } else {
    self.measure_cache[slot].order
  }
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
    if !(desktop_popups() &&
      slot == self.root.idx &&
      self.cold is Some(cold) &&
      cold.popups() is Some(p) &&
      p.planes.contains(self.slot_pack(c))) {
      self.encode_node_ext(
        c, child_ox, child_oy, m, eff_opacity, st_opt, ext, effective_caps, scale,
        child_clip, active_rclips, turn, enc, pass,
      )
    }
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

  if pass.trailing(slot) is Some(roots) {
    for child in roots {
      self.encode_node_ext(
        child, child_ox, child_oy, m, eff_opacity, st_opt, ext, effective_caps, scale,
        child_clip, active_rclips, turn, enc, pass,
      )
    }
  }
  if outline is Some(quad) && rp.outline_reach() <= 0 {
    let start = enc.begin_curve(curve)
    enc.push_clipped_quad(quad, eff_opacity, child_clip)
    enc.end_curve(sidecar, start, curve)
  }
  while active_rclips.length() > depth_outside {
    active_rclips.pop() |> ignore
  }
  if clipped {
    enc.pop_clip()
  }
}

///|
/// A surface that shows through the clip needs a quad even when the fallback colour is clear.
fn Scene::draw_surface(
  self : Scene,
  pk : UInt64,
  surface_opt : SurfaceSpec?,
  ink : InkStyle?,
  watch : DrawnWatch?,
  quad : NbQuad,
  eff_opacity : Float,
  scale_d : Double,
  clip : PixelClip,
  active_rclips : Array[Float],
  turn : Turn?,
  own : PixelClip,
  effective_caps : UInt32,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Unit {
  let squad = {
    ..quad,
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_blur: 0.0,
    shadow_offset_x: 0.0,
    shadow_offset_y: 0.0,
  }
  let op_u16 = (eff_opacity * (65535.0 : Float))
    .round()
    .to_int()
    .clamp(min=0, max=65535)
    .reinterpret_as_uint()
  if op_u16 > 0U &&
    clip.shows_through(squad, active_rclips, scale_d) &&
    (match turn {
      Some(t) =>
        own.points(scale_d).intersect(clip.points(scale_d)) is Some(seen) &&
        t.shows(seen, own=active_rclips)
      None => true
    }) {
    if watch is Some(w) && (effective_caps & w.need) == w.need {
      w.encoded = self.frame_id
    }
    if surface_opt is Some(spec) {
      let need = spec.fit.caps()
      let cap_surface_on = (effective_caps & need) == need
      if cap_surface_on && spec.surface.is_valid() {
        let ord = enc.push_surface_quad(squad, eff_opacity)
        if ord >= 0 {
          // The quad is in device pixels before rotation, so a turn cannot change magnification.
          let flags = if watch is Some(w) && w.enlarged(quad) {
            spec.wire_flags() | surface_nearest
          } else {
            spec.wire_flags()
          }
          if ink is Some(effect) {
            (effect.emit)(enc, sidecar, None, ord, 1)
          }
          sidecar.req_caps = sidecar.req_caps | need
          if (effective_caps & host_cap_picture_matrix) != 0U &&
            self.cold is Some({ ext: Some({ matrices: Some(m), .. }), .. }) &&
            m.get(pk) is Some(matrix) {
            sidecar.req_caps = sidecar.req_caps | host_cap_picture_matrix
            sidecar.entries.push(
              PictureQuad(
                ord.reinterpret_as_uint(),
                spec.surface.id,
                spec.surface.gen,
                op_u16,
                flags,
                matrix,
              ),
            )
            return
          }
          sidecar.entries.push(
            SurfaceQuad(
              ord.reinterpret_as_uint(),
              spec.surface.id,
              spec.surface.gen,
              op_u16,
              flags,
            ),
          )
        }
      } else {
        enc.push_quad(squad, eff_opacity)
      }
    }
  }
}
