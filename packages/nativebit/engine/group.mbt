///|
#derive(Eq, Debug)
pub(all) enum Filter {
  Opacity(Float)
  Brightness(Float)
  Contrast(Float)
  Saturate(Float)
  Grayscale(Float)
  Hue(Float)
  Invert(Float)
  Sepia(Float)
  Blur(Float)
  DropShadow(Shadow)
}

///|
#derive(Eq, Debug)
pub(all) enum BlendMode {
  Normal
  Multiply
  Screen
  Overlay
  Darken
  Lighten
  ColorDodge
  ColorBurn
  HardLight
  SoftLight
  Difference
  Exclusion
  Hue
  Saturation
  Color
  Luminosity
}

///|
fn BlendMode::code(self : BlendMode) -> UInt32 {
  for
    i, m in [
      Normal,
      Multiply,
      Screen,
      BlendMode::Overlay,
      Darken,
      Lighten,
      ColorDodge,
      ColorBurn,
      HardLight,
      SoftLight,
      Difference,
      Exclusion,
      Hue,
      Saturation,
      Color,
      Luminosity,
    ] {
    if m == self {
      return i.reinterpret_as_uint()
    }
  }
  0
}

///|
/// Composited once over the node's box, after painting its contents.
/// Fades run from transparent at the edge to opaque at the given distance in points.
#derive(Eq, Debug)
pub struct Group {
  mask : PathClip?
  filters : ReadOnlyArray[Filter]
  blend : BlendMode
  opacity : Float
  left : Float
  top : Float
  right : Float
  bottom : Float
}

///|
pub fn Group::new(
  mask? : PathClip,
  filters~ : Array[Filter] = [],
  blend~ : BlendMode = Normal,
  opacity~ : Float = 1,
  left_pt~ : Float = 0,
  top_pt~ : Float = 0,
  right_pt~ : Float = 0,
  bottom_pt~ : Float = 0,
) -> Group {
  {
    mask,
    filters: ReadOnlyArray::from_array(filters),
    blend,
    opacity: @nb.sanitize_float(opacity).clamp(min=0, max=1),
    left: max_f(0, @nb.sanitize_float(left_pt)),
    top: max_f(0, @nb.sanitize_float(top_pt)),
    right: max_f(0, @nb.sanitize_float(right_pt)),
    bottom: max_f(0, @nb.sanitize_float(bottom_pt)),
  }
}

///|
type OpenGroup = (
  Scene,
  UInt64,
  PacketEncoder,
  SidecarEncoder,
  HostCapture?,
  PixelClip,
  Float,
  Float,
  UInt32,
  Array[Float],
  Double,
) -> PixelClip? raise PacketError

///|
fn Group::opener(self : Group) -> OpenGroup {
  (s, pk, e, side, hosts, box, sx, sy, fx, rounds, scale) => {
    s.open_group(self, pk, e, side, hosts, box, sx, sy, fx, rounds, scale)
  }
}

///|
/// Keep the effect machinery out of apps which never bind a group.
priv struct Groups {
  nodes : Map[UInt64, OpenGroup]
  pictures : Map[UInt64, PictureProgram]
  poses : Map[UInt64, Pose]
  lenses : Map[UInt64, (Scene, Int32, Double, Double, Groups) -> Unit]
  open : OpenGroup
  prune : (Scene) -> Bool
}

///|
pub fn Scene::set_group(self : Scene, id : StableId, group : Group) -> Bool {
  guard self.is_valid(id) else { return false }
  let groups = self.ensure_groups()
  let pk = pack_stable_id(id)
  if group == Group::new() {
    groups.nodes.remove(pk)
  } else {
    groups.nodes[pk] = group.opener()
  }
  self.mark_slot_paint_dirty(id.idx)
  true
}

///|
fn Scene::ensure_groups(self : Scene) -> Groups {
  let ext = self.ensure_cold().ensure_ext()
  if ext.groups is Some(g) {
    return g
  }
  let nodes = Map([])
  let pictures = Map([])
  let poses = Map([])
  let lenses = Map([])
  let g : Groups = {
    nodes,
    pictures,
    poses,
    lenses,
    open: Group::new().opener(),
    prune: scene => {
      let live = (pk : UInt64) => scene.is_valid(unpack_stable_id(pk))
      nodes.retain((pk, _) => live(pk))
      poses.retain((pk, _) => live(pk))
      lenses.retain((pk, _) => live(pk))
      pictures.retain((pk, _) => live(pk))
      pictures.is_empty() &&
      nodes.is_empty() &&
      poses.is_empty() &&
      lenses.is_empty()
    },
  }
  ext.groups = Some(g)
  g
}

///|
fn Scene::open_group(
  self : Scene,
  g : Group,
  pk : UInt64,
  enc : PacketEncoder,
  side : SidecarEncoder,
  hosts : HostCapture?,
  box : PixelClip,
  sx : Float,
  sy : Float,
  caps : UInt32,
  outer : Array[Float],
  scale : Double,
) -> PixelClip? raise PacketError {
  guard !side.open_layers.contains(pk) else { return None }
  let fx = (caps & host_cap_visual) != 0U
  let rounds = self.ensure_cold().ensure_ext().candidate_rounds
  let program : Array[UInt32] = []
  let mut pad = 0
  let mut spatial = false
  let mode = g.blend.code()
  let fail : () -> PixelClip? = () => {
    let (filters, blends, masks) = side.skipped
    side.skipped = (
      filters +
      (if (mode != 0 || g.mask is Some(_)) && g.filters.is_empty() {
        0
      } else {
        1
      }),
      blends + (if mode != 0 { 1 } else { 0 }),
      masks + (if g.mask is Some(_) { 1 } else { 0 }),
    )
    if g.mask is Some(_) {
      rounds.mask(pk, (_, _) => false)
      Some({ x0: 0L, y0: 0L, x1: 0L, y1: 0L, })
    } else {
      None
    }
  }
  if (caps & host_cap_group) == 0U ||
    box.is_empty() ||
    g.filters.length() > 8 ||
    (!fx && (g.mask is Some(_) || mode != 0 || !g.filters.is_empty())) {
    return fail()
  }
  for op in g.filters {
    let mut x = 0.0F
    let mut y = 0.0F
    let mut color = 0U
    let (n, v) : (UInt32, Float) = match op {
      Opacity(a) => (1, a)
      Brightness(a) => (2, a)
      Contrast(a) => (3, a)
      Saturate(a) => (4, a)
      Grayscale(a) => (5, a)
      Hue(a) => (6, a % 360)
      Invert(a) => (7, a)
      Sepia(a) => (8, a)
      Blur(a) => (9, a * min_f(sx, sy))
      DropShadow(sh) => {
        x = sh.offset_x_pt * sx
        y = sh.offset_y_pt * sy
        color = sh.color.to_uint()
        (10, sh.blur_pt * min_f(sx, sy))
      }
    }
    if !valid_filter(n, v, x, y, color) {
      return fail()
    }
    if ((n >= 1 && n <= 4) && v == 1) ||
      ((n >= 5 && n <= 9) && v == 0) ||
      (n == 10 && color >> 24 == 0) {
      continue
    }
    if n >= 9 {
      spatial = true
      pad += (3.0F * v + max_f(x.abs(), y.abs())).ceil().to_int() + 16
    }
    program.append([
      0U,
      3U,
      n,
      mode,
      color,
      v.reinterpret_as_uint(),
      x.reinterpret_as_uint(),
      y.reinterpret_as_uint(),
    ])
  }
  if mode != 0 && program.is_empty() {
    program.append([0U, 3U, 0U, mode, 0U, 0U, 0U, 0U])
  }
  if g.mask is Some(path) {
    guard path.points.length() >= 3 &&
      path.points.length() <= 512 &&
      box.x1 - box.x0 <= 8192L &&
      box.y1 - box.y0 <= 8192L else {
      return fail()
    }
    for p in path.points {
      guard p.1.abs() <= 16 && p.2.abs() <= 16 else { return fail() }
      program.append([
        0U,
        4U,
        if p.0 {
          1U
        } else {
          0U
        },
        if path.odd {
          1U
        } else {
          0U
        },
        0U,
        0U,
        p.1.reinterpret_as_uint(),
        p.2.reinterpret_as_uint(),
      ])
    }
  }
  let slot = unpack_stable_id(pk).idx
  let vw = enc.viewport_w_px.to_int64()
  let vh = enc.viewport_h_px.to_int64()
  let picture = self.ensure_groups().pictures.get(pk)
  let extra = if picture is Some(pic) {
    guard fx else { return fail() }
    pic.slot_mask()
  } else {
    0
  }
  let plane = if fx &&
    self.cold
    is Some(
      {
        turns: { depth: Some(frame), .. },
        ext: Some({ groups: Some(groups), .. }),
        ..
      },
    ) &&
    groups.poses.get(pk) is Some(pose) &&
    frame.cameras.get(self.parents[slot]) is Some(cam) {
    guard pose.plane(cam, box.points(scale)) is Some(p) else {
      frame.planes[slot] = None
      return Some({ x0: 0L, y0: 0L, x1: 0L, y1: 0L, })
    }
    Some((frame, p))
  } else {
    None
  }
  if program.is_empty() &&
    plane is None &&
    picture is None &&
    g.opacity == 1 &&
    g.left + g.right + g.top + g.bottom == 0 {
    return None
  }
  let more = picture.map_or(0, p => 8 * (1 + (p.block.length() + 5) / 6)) +
    (if plane is Some(_) { 16 } else { 0 })
  if side.visual.length() + program.length() + more + 80 > 32768 {
    return fail()
  }
  if extra == 0 &&
    g.mask is None &&
    plane is None &&
    !spatial &&
    mode == 0 &&
    g.opacity == 1 &&
    g.left + g.right + g.top + g.bottom == 0 &&
    self.ensure_cold().ensure_ext().surface_specs.contains(pk) &&
    self.first_child[unpack_stable_id(pk).idx] < 0 {
    side.picture = Some(program)
    return None
  }
  let depth = side.open_layers.length()
  if side.groups >= 64 || depth >= 2 {
    return fail()
  }
  let clip : PixelClip = if enc.clip_depth > 0 {
    enc.clip_stack[enc.clip_depth - 1]
  } else {
    { x0: 0L, y0: 0L, x1: vw, y1: vh, }
  }
  let limit = if plane is Some(_) {
    PixelClip::{ x0: 0L, y0: 0L, x1: vw, y1: vh, }
  } else {
    clip
  }
  let w_visible = clamp_i64(box.x1, limit.x0, limit.x1) -
    clamp_i64(box.x0, limit.x0, limit.x1)
  let h_visible = clamp_i64(box.y1, limit.y0, limit.y1) -
    clamp_i64(box.y0, limit.y0, limit.y1)
  guard w_visible > 0 && h_visible > 0 else { return fail() }
  let margin = 2L * pad.to_int64()
  let area = (w_visible + margin) * (h_visible + margin)
  // Reuse across siblings. Count the union of slots touched by this frame,
  // including the output and upload used by the WebGL color pass.
  let slots = side.group_slots |
    (if g.mask is Some(_) { 4096 } else { 0 }) |
    extra |
    (1 << depth) |
    (if spatial {
      60
    } else if !g.filters.is_empty() || g.blend == SoftLight {
      36
    } else if mode != 0 {
      32
    } else {
      0
    })
  guard vw * vh <= 33554432L / slots.popcnt().to_int64() &&
    side.group_area + area <= 2L * vw * vh else {
    return fail()
  }
  if hosts is Some(h) {
    for _, id in h.nodes {
      if self.slot_has_ancestor(id.idx, slot) {
        return fail()
      }
    }
  }
  // A group needs one more clip, even when the box already clips its children.
  if enc.clip_depth +
    self.clips_in(
      match self.ensure_cold().springs {
        Some(st) => st.candidate_local_xforms
        None => Map([])
      },
      slot,
    ) >=
    max_clip_depth {
    return fail()
  }
  let { x0, y0, x1, y1, } = box
  let x = Float::from_double(x0.to_double())
  let y = Float::from_double(y0.to_double())
  let w = Float::from_double((x1 - x0).to_double())
  let h = Float::from_double((y1 - y0).to_double())
  let fields : FixedArray[Float] = [
    x,
    y,
    w,
    h,
    min_f(w / 2, g.left * sx),
    min_f(h / 2, g.top * sy),
    min_f(w / 2, g.right * sx),
    min_f(h / 2, g.bottom * sy),
    g.opacity,
    0,
  ]
  guard valid_group(fields) else { return fail() }
  if g.mask is Some(path) {
    let scale = enc.scale_factor
    rounds.mask(pk, (px, py) => {
      path.contains((px * scale - x) / w, (py * scale - y) / h)
    })
  }
  if picture is Some(pic) {
    pic.append(self, pk, box, vw, vh, program)
  }
  let inner = if plane is Some((frame, p)) {
    p.append(program, scale)
    frame.planes[slot] = Some({
      plane: Some(p),
      slot,
      xx: 1,
      yy: 1,
      xy: 0,
      yx: 0,
      tx: 0,
      ty: 0,
      outer: None,
      around: clip.points(scale),
      rounds: outer.copy(),
    })
    enc.push_flat_clip(box, box)
    box
  } else {
    enc.push_clip_edges(x0, y0, x1, y1)
  }
  side.open_layers.push(pk)
  side.program(enc.current_cmd_count() - 1, program)
  side.groups += 1
  side.group_slots = slots
  side.group_area += area
  side.req_caps = side.req_caps | host_cap_group
  side.entries.push(
    Group((enc.current_cmd_count() - 1).reinterpret_as_uint(), fields),
  )
  Some(inner)
}

///|
fn valid_group(p : FixedArray[Float]) -> Bool {
  for i in 0..<4 {
    if !(p[i] >= -16777216 &&
      p[i] <= 16777216 &&
      p[4 + i] >= 0 &&
      p[4 + i] <= p[2 + i % 2] / 2) {
      return false
    }
  }
  p[2] > 0 &&
  p[3] > 0 &&
  p[8] >= 0 &&
  p[8] <= 1 &&
  p[9].reinterpret_as_uint() == 0U
}

///|
fn SidecarEncoder::program(
  self : SidecarEncoder,
  ord : Int32,
  program : Array[UInt32],
) -> Unit {
  if program.is_empty() {
    return
  }
  for i = 0; i < program.length(); i = i + 8 {
    program[i] = ord.reinterpret_as_uint()
  }
  self.visual.append(program)
  self.req_caps = self.req_caps | host_cap_visual
}

///|
fn valid_filter(
  n : UInt32,
  v : Float,
  x : Float,
  y : Float,
  color : UInt32,
) -> Bool {
  n <= 10 &&
  (if n == 6 {
    v.abs() <= 360
  } else {
    v >= 0 && v <= (if n >= 9 { 100 } else if n >= 2 && n <= 4 { 8 } else { 1 })
  }) &&
  (if n == 10 {
    x.abs() <= 16384 && y.abs() <= 16384
  } else {
    x == 0 && y == 0 && color == 0
  })
}
