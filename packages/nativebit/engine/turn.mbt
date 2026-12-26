///|
/// Turned nodes.
///
/// A node that `rotate` or `skew` turns opens a group. In the group everything is laid out, clipped,
/// drawn and hit as if nothing were turned: in flat points, which `Affine2D` gives. One matrix at the
/// edge of the group makes window points of them.

///|
/// Turns inside each other. One more is not made, and what it is on stays as it is around it.
pub let max_turn_depth : Int32 = 4

///|
/// The most a side may grow in a turn. A skew, or a turn inside a box scaled much more along one axis,
/// can ask for more, and is then not made: `f32` could not undo it.
let max_turn_stretch : Double = 64.0

///|
let max_turn_shift_px : Double = 1.0e9

///|
/// Flat numbers go no further, so that a host can hold them.
let max_flat_px : Double = 16777216.0

///|
/// Edges this near to a whole pixel are on it.
let turn_edge_px : Double = 0.001

///|
/// How one frame turns nodes, set before anything reads where they are. An encoder begins a new one,
/// and the frame the host accepts keeps the one it was encoded with.
priv struct FrameTurns {
  /// The frame encoded with it, 0 before that.
  mut depth : DepthFrame?
  frame : UInt32
  /// The pixels per point where nodes turn, and 0 where they stay upright.
  scale : Double
  /// The round clips around each group the frame opened, under the node that opened it, and `None`
  /// where the packet had no clip left for one, and the node stays upright.
  rounds : Map[UInt64, Array[Float]?]
}

///|
fn FrameTurns::new(frame : UInt32, scale : Double) -> FrameTurns {
  { frame, scale, rounds: Map([]), depth: None, }
}

///|
/// Whether the frame left every node in the plane of the window.
fn FrameTurns::is_flat(self : FrameTurns) -> Bool {
  self.rounds.is_empty() && self.depth is None
}

///|
let no_turns : FrameTurns = FrameTurns::new(0, 0.0)

///|
#derive(Eq, Debug)
priv struct Turn {
  /// The node that opened the group.
  plane : Plane?
  slot : Int32
  /// Window points from flat ones: `x * xx + y * yx + tx` and `x * xy + y * yy + ty`.
  xx : Double
  xy : Double
  yx : Double
  yy : Double
  tx : Double
  ty : Double
  /// The group around it, and what cuts this one there: a box and round clips, in its flat points.
  outer : Turn?
  around : @nb.Rect
  rounds : Array[Float]
}

///|
/// Whether the node opens a group.
fn TransformStyle::turns(self : TransformStyle) -> Bool {
  self.skew != 0.0 ||
  (self.rotate != 0.0 && self.rotate.to_double() % 360.0 != 0.0)
}

///|
/// The sine and cosine of an angle in degrees, exact for quarter turns. No target's own functions are
/// used, so all of them turn alike, and the Web module need not carry them.
fn sine_cosine(degrees : Double) -> (Double, Double) {
  let degrees = degrees % 360.0
  let quarters = (degrees / 90.0).round()
  let a = (degrees - quarters * 90.0) * (@math.PI / 180.0)
  let mut s = 0.0
  let mut c = 1.0
  let mut term = 1.0
  for i in 1..<20 {
    term = term * a / i.to_double()
    match i & 3 {
      1 => s += term
      2 => c -= term
      3 => s -= term
      _ => c += term
    }
  }
  match quarters.to_int() & 3 {
    0 => (s, c)
    1 => (c, 0.0 - s)
    2 => (0.0 - s, 0.0 - c)
    _ => (0.0 - c, s)
  }
}

///|
/// The group that `xf` opens on `slot`, laid out at `(x, y)` under `m`, or `None` when it opens none.
/// `scale` is how many pixels a point has.
fn Turn::open(
  outer : Turn?,
  slot : Int32,
  xf : TransformStyle,
  m : Affine2D,
  x : Double,
  y : Double,
  r : LayoutRect,
  scale : Double,
  around : @nb.Rect,
  rounds : Array[Float],
) -> Turn? {
  guard xf.turns() && turn_depth(outer) < max_turn_depth else { return None }
  let (sin, cos) = sine_cosine(xf.rotate.to_double())
  let lean = sine_cosine(xf.skew.to_double())
  let tan = lean.0 / lean.1
  // The node's own turn, seen through the scale around it.
  let ratio = m.sy / m.sx
  let (xx, xy) = (cos, sin * ratio)
  let (yx, yy) = ((cos * tan - sin) / ratio, sin * tan + cos)
  let (px, py) = m.map_point(
    x + r.w.to_double() * xf.pivot_x.to_double() + xf.translate_x_pt.to_double(),
    y + r.h.to_double() * xf.pivot_y.to_double() + xf.translate_y_pt.to_double(),
  )
  let tx = px - px * xx - py * yx
  let ty = py - px * xy - py * yy
  let (xx, xy, yx, yy, tx, ty) = match outer {
    Some(o) => {
      let (tx, ty) = (
        tx * o.xx + ty * o.yx + o.tx,
        tx * o.xy + ty * o.yy + o.ty,
      )
      (
        o.xx * xx + o.yx * xy,
        o.xy * xx + o.yy * xy,
        o.xx * yx + o.yx * yy,
        o.xy * yx + o.yy * yy,
        tx,
        ty,
      )
    }
    None => (xx, xy, yx, yy, tx, ty)
  }
  let sides = [xx, xy, yx, yy]
  // Of a quarter turn pixels stay pixels.
  let (tx, ty) = if sides.all(s => s == s.floor()) {
    ((tx * scale).round() / scale, (ty * scale).round() / scale)
  } else {
    (tx, ty)
  }
  guard sides.all(s => s.abs() <= max_turn_stretch) &&
    (tx * scale).abs() <= max_turn_shift_px &&
    (ty * scale).abs() <= max_turn_shift_px else {
    return None
  }
  Some({
    plane: outer.bind(o => o.plane),
    slot,
    xx,
    xy,
    yx,
    yy,
    tx,
    ty,
    outer,
    around,
    rounds,
  })
}

///|
fn turn_depth(turn : Turn?) -> Int32 {
  match turn {
    Some(t) => turn_depth(t.outer) + 1
    None => 0
  }
}

///|
fn Turn::window_point(self : Turn, x : Double, y : Double) -> (Double, Double) {
  let v = (
    x * self.xx + y * self.yx + self.tx,
    x * self.xy + y * self.yy + self.ty,
  )
  guard self.plane is Some(p) else { return v }
  let q = p.project(v.0, v.1)
  if p.outer is Some(o) {
    o.window_point(q.0, q.1)
  } else {
    q
  }
}

///|
/// The way back. Rotating and skewing leave areas as they are, so the determinant is 1.
fn Turn::flat_point(self : Turn, x : Double, y : Double) -> (Double, Double) {
  let (x, y) = if self.plane is Some(p) {
    let q = if p.outer is Some(o) { o.flat_point(x, y) } else { (x, y) }
    p.unproject(q.0, q.1)
  } else {
    (x, y)
  }
  let x = x - self.tx
  let y = y - self.ty
  (x * self.yy - y * self.yx, y * self.xx - x * self.xy)
}

///|
/// The upright box around the corners of `r`, each put through `f`.
fn turned_box(
  r : @nb.Rect,
  f : (Double, Double) -> (Double, Double),
) -> @nb.Rect {
  let (x, y) = (r.x.to_double(), r.y.to_double())
  let (w, h) = (r.w.to_double(), r.h.to_double())
  let (fx, fy) = f(x, y)
  let mut x0 = fx
  let mut y0 = fy
  let mut x1 = fx
  let mut y1 = fy
  for corner in [(x + w, y), (x, y + h), (x + w, y + h)] {
    let (cx, cy) = f(corner.0, corner.1)
    x0 = -max_d(-x0, -cx)
    y0 = -max_d(-y0, -cy)
    x1 = max_d(x1, cx)
    y1 = max_d(y1, cy)
  }
  @nb.Rect::new(
    Float::from_double(x0),
    Float::from_double(y0),
    Float::from_double(x1 - x0),
    Float::from_double(y1 - y0),
  )
}

///|
fn Turn::window_box(self : Turn, r : @nb.Rect) -> @nb.Rect {
  turned_box(r, (x, y) => self.window_point(x, y))
}

///|
/// The clip the group begins with: the upright box around what cuts it and a pixel more. It holds
/// too much, and never decides about an edge: `is_open_at` and `shows` do.
fn Turn::flat_clip(self : Turn, scale : Double) -> @nb.Rect {
  guard !self.around.is_empty() else { return @nb.Rect::zero() }
  let r = turned_box(self.around, (x, y) => {
    let (x, y) = match self.outer {
      Some(o) => o.window_point(x, y)
      None => (x, y)
    }
    self.flat_point(x, y)
  })
  let more = Float::from_double(1.0 / scale)
  @nb.Rect::new(r.x - more, r.y - more, r.w + more * 2.0, r.h + more * 2.0)
}

///|
/// The part of the window that `clip`, in the flat points of `turn`, lets through at most.
fn window_clip(turn : Turn?, clip : @nb.Rect) -> @nb.Rect {
  guard turn is Some(t) else { return clip }
  t
  .window_box(clip)
  .intersect(window_clip(t.outer, t.around))
  .unwrap_or(@nb.Rect::zero())
}

///|
/// Whether what is around the group lets the window point through, all of it, corners cut too.
fn Turn::is_open_at(self : Turn, x : Double, y : Double) -> Bool {
  let (fx, fy) = match self.outer {
    Some(o) => {
      guard o.is_open_at(x, y) else { return false }
      o.flat_point(x, y)
    }
    None => (x, y)
  }
  let (fx, fy) = (Float::from_double(fx), Float::from_double(fy))
  point_in_rect(fx, fy, self.around) &&
  point_in_rclip_floats(
    self.rounds,
    0,
    self.rounds.length() / RoundStride,
    fx,
    fy,
  )
}

///|
/// Whether what is around the group, and the round clips `own` in it, leave any of `r`, a box in its
/// flat points. What only several clips together hide can count as shown.
fn Turn::shows(self : Turn, r : @nb.Rect, own~ : Array[Float] = []) -> Bool {
  let (x, y) = (r.x.to_double(), r.y.to_double())
  let (w, h) = (r.w.to_double(), r.h.to_double())
  let corners = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
  self.shows_shape(cut_by_rounds(corners, own))
}

///|
fn Turn::shows_shape(self : Turn, shape : Array[(Double, Double)]) -> Bool {
  let shape = shape.map(p => {
    let (x, y) = self.window_point(p.0, p.1)
    match self.outer {
      Some(o) => o.flat_point(x, y)
      None => (x, y)
    }
  })
  let a = self.around
  let shape = cut_by_rounds(shape, [a.x, a.y, a.w, a.h, 0.0, 0.0, 0.0, 0.0, 0.0])
  let shape = cut_by_rounds(shape, self.rounds)
  shape.length() > 2 &&
  (match self.outer {
    Some(o) => o.shows_shape(shape)
    None => true
  })
}

///|
/// A convex shape that holds all that `boxes` leave of `shape`, nine numbers for each round clip, and
/// that is empty when one of them leaves nothing.
fn cut_by_rounds(
  shape : Array[(Double, Double)],
  boxes : Array[Float],
) -> Array[(Double, Double)] {
  let mut shape = shape
  for i = 0; i < boxes.length(); i = i + RoundStride {
    let at = k => boxes[i + k].to_double()
    let (x0, y0) = (at(0), at(1))
    let (x1, y1) = (x0 + at(2), y0 + at(3))
    shape = cut_shape(shape, 1.0, 0.0, x0)
    shape = cut_shape(shape, 0.0, 1.0, y0)
    shape = cut_shape(shape, -1.0, 0.0, -x1)
    shape = cut_shape(shape, 0.0, -1.0, -y1)
    if at(8) > 0 {
      continue
    }
    if is_behind(shape, x0, y0, -1.0, -1.0, at(4)) ||
      is_behind(shape, x1, y0, 1.0, -1.0, at(5)) ||
      is_behind(shape, x1, y1, 1.0, 1.0, at(6)) ||
      is_behind(shape, x0, y1, -1.0, 1.0, at(7)) {
      return []
    }
  }
  shape
}

///|
/// Whether a convex shape is all behind the curve of the corner `(x, y)` of a box with the radius `r`,
/// which points to `(right, down)`: it is all there from the middle of the curve, and no edge of it
/// comes as near to that as `r`.
fn is_behind(
  shape : Array[(Double, Double)],
  x : Double,
  y : Double,
  right : Double,
  down : Double,
  r : Double,
) -> Bool {
  let (cx, cy) = (x - right * r, y - down * r)
  for i, p in shape {
    let q = shape[(i + 1) % shape.length()]
    let (px, py) = (p.0 - cx, p.1 - cy)
    let (ex, ey) = (q.0 - p.0, q.1 - p.1)
    let long = ex * ex + ey * ey
    let t = if long > 0.0 { -(px * ex + py * ey) / long } else { 0.0 }
    let t = t.clamp(min=0.0, max=1.0)
    let (x, y) = (px + ex * t, py + ey * t)
    guard px * right >= 0.0 && py * down >= 0.0 && x * x + y * y > r * r else {
      return false
    }
  }
  true
}

///|
/// What is left of a convex shape where `x * a + y * b >= c`.
fn cut_shape(
  shape : Array[(Double, Double)],
  a : Double,
  b : Double,
  c : Double,
) -> Array[(Double, Double)] {
  let left = []
  for i, p in shape {
    let q = shape[(i + 1) % shape.length()]
    let dp = p.0 * a + p.1 * b - c
    let dq = q.0 * a + q.1 * b - c
    if dp >= 0.0 {
      left.push(p)
    }
    if dp * dq < 0.0 {
      let t = dp / (dp - dq)
      left.push((p.0 + (q.0 - p.0) * t, p.1 + (q.1 - p.1) * t))
    }
  }
  left
}

///|
/// The round clips a point in the group has to pass, those around the group too.
fn round_depth(turn : Turn?, own : Array[Float]) -> Int32 {
  own.length() / RoundStride +
  (match turn {
    Some(t) => round_depth(t.outer, t.rounds)
    None => 0
  })
}

///|
/// The nodes that the accepted frame should have turned and did not, on a host that can.
fn Scene::unmade_turns(self : Scene) -> Array[StableId] {
  guard self.cold is Some({ springs: Some(st), accepted_turns, .. }) &&
    accepted_turns.scale > 0.0 else {
    return []
  }
  self.accepted_hits
  .iter()
  .filter(e => {
    st.accepted_local_xforms.get(pack_stable_id(e.id)) is Some(xf) &&
    xf.turns() &&
    !(e.map.turn is Some(t) && t.slot == e.id.idx)
  })
  .map(e => e.id)
  .to_array()
}

///|
/// How a frame puts what is laid out in a node into the window.
#derive(Eq, Debug)
struct NodeMap {
  flat : Affine2D
  turn : Turn?
}

///|
/// The map of everything without a transform around it.
let upright : NodeMap = { flat: laid_out, turn: None, }

///|
/// The window point where `(x, y)` of the layout is shown.
pub fn NodeMap::map_point(
  self : NodeMap,
  x : Float,
  y : Float,
) -> (Float, Float) {
  let (x, y) = self.flat.map_point(x.to_double(), y.to_double())
  let (x, y) = match self.turn {
    Some(t) => t.window_point(x, y)
    None => (x, y)
  }
  (Float::from_double(x), Float::from_double(y))
}

///|
/// The point of the layout shown at `(x, y)` of the window.
pub fn NodeMap::unmap_point(
  self : NodeMap,
  x : Float,
  y : Float,
) -> (Float, Float) {
  let (x, y) = match self.turn {
    Some(t) => t.flat_point(x.to_double(), y.to_double())
    None => (x.to_double(), y.to_double())
  }
  (
    Float::from_double((x - self.flat.tx) / self.flat.sx),
    Float::from_double((y - self.flat.ty) / self.flat.sy),
  )
}

///|
/// The upright box in the window around `r` of the layout.
pub fn NodeMap::map_rect(self : NodeMap, r : @nb.Rect) -> @nb.Rect {
  let r = self.flat.map_rect(r)
  match self.turn {
    Some(t) => t.window_box(r)
    None => r
  }
}

///|
/// The upright box in the layout around `r` of the window.
pub fn NodeMap::unmap_rect(self : NodeMap, r : @nb.Rect) -> @nb.Rect {
  turned_box(r, (x, y) => {
    let (x, y) = self.unmap_point(Float::from_double(x), Float::from_double(y))
    (x.to_double(), y.to_double())
  })
}

///|
/// `r`, a box where the group of this map starts from, as one where the group of `around` does. That
/// one has to be around this one. Only a turn between the two makes the box larger.
pub fn NodeMap::rect_to(
  self : NodeMap,
  around : NodeMap,
  r : @nb.Rect,
) -> @nb.Rect {
  self.group().within(around).map_rect(r)
}

///|
/// How the group the node is in, before it turns, becomes the window: without one, as it is. Boxes
/// that turn together have their rows and columns there.
pub fn NodeMap::group(self : NodeMap) -> NodeMap {
  { ..self, flat: Affine2D::identity(), }
}

///|
/// Whether two nodes of a frame turn together, or neither does.
pub fn NodeMap::same_group(self : NodeMap, other : NodeMap) -> Bool {
  match (self.turn, other.turn) {
    (Some(a), Some(b)) => a.slot == b.slot
    (None, None) => true
    _ => false
  }
}

///|
/// The map to where `group` starts from, in place of the window. What `group` is of has to be around
/// the node.
pub fn NodeMap::within(self : NodeMap, group : NodeMap) -> NodeMap {
  guard group.turn is Some(o) && self.turn is Some(t) else { return self }
  if t.slot == o.slot {
    return { ..self, turn: None, }
  }
  let (tx, ty) = o.flat_point(t.tx, t.ty)
  let side = (x, y) => o.flat_point(x + o.tx, y + o.ty)
  let (xx, xy) = side(t.xx, t.xy)
  let (yx, yy) = side(t.yx, t.yy)
  { ..self, turn: Some({ ..t, xx, xy, yx, yy, tx, ty, }), }
}

///|
/// Points of the window for one of the layout, along the node's own two sides.
pub fn NodeMap::scale(self : NodeMap) -> (Double, Double) {
  (self.flat.sx, self.flat.sy)
}

///|
/// Lets nodes turn, for a host with `caps` that draws `scale` pixels a point, or keeps them upright. A
/// frame says it before its layout, which a turned anchor can change. The encoder says it again.
pub fn Scene::set_turn_host(self : Scene, caps : UInt32, scale : Float) -> Unit {
  if self.cold is Some(cold) {
    cold.turns = { ..cold.turns, scale: turn_scale(caps, scale), }
  }
}

///|
fn turn_scale(caps : UInt32, scale : Float) -> Double {
  if (caps & host_cap_turn) != 0U {
    let scale = @nb.sanitize_float(scale)
    if scale > 0.0 {
      scale.to_double()
    } else {
      1.0
    }
  } else {
    0.0
  }
}

///|
/// Begins the encoding of `frame`. From here on what is accepted is what an encoder made of the
/// transforms, whichever way the answer of the host comes in.
fn SceneColdState::begin_turns(
  self : SceneColdState,
  frame : UInt32,
  scale : Double,
) -> Unit {
  self.turns = FrameTurns::new(frame, scale)
  self.accept_presented = Some((scene, w, h) => scene.accept_presented(w, h))
  self.stage_presented = Some((scene, w, h) => scene.stage_presented(w, h))
}

///|
/// The group `slot` opens in the frame being encoded, `None` when it opens none, or did already.
/// Where not all of it fits into `clips` more clips it stays upright, instead of failing the frame.
fn Scene::open_turn(
  self : Scene,
  turn : Turn?,
  slot : Int32,
  xf : TransformStyle,
  m : Affine2D,
  x : Double,
  y : Double,
  clip : @nb.Rect,
  rounds : Array[Float],
  clips : Int32,
) -> Turn? {
  let pk = self.slot_pack(slot)
  guard self.cold is Some({ springs: Some(st), turns, .. }) &&
    turns.scale > 0.0 &&
    !turns.rounds.contains(pk) &&
    Turn::open(
      turn,
      slot,
      xf,
      m,
      x,
      y,
      self.rects[slot],
      turns.scale,
      clip,
      rounds.copy(),
    )
    is Some(opened) else {
    return None
  }
  let fits = self.clips_in(st.candidate_local_xforms, slot) <= clips
  turns.rounds[pk] = if fits { Some(opened.rounds) } else { None }
  if fits {
    Some(opened)
  } else {
    None
  }
}

///|
/// The group that a node with the transform `xf` is in, and the clip on it there.
fn Scene::enter_turn(
  self : Scene,
  turns : FrameTurns,
  turn : Turn?,
  slot : Int32,
  xf : TransformStyle?,
  m : Affine2D,
  x : Double,
  y : Double,
  clip : @nb.Rect,
) -> (Turn?, @nb.Rect) {
  if turns.depth is Some(d) && d.planes.get(slot) is Some(t) {
    guard t is Some(t) && t.plane is Some(p) else {
      return (None, @nb.Rect::zero())
    }
    return (
      Some({ ..t, outer: turn, plane: Some({ ..p, outer: turn, }), }),
      p.box,
    )
  }
  guard turns.scale > 0.0 && xf is Some(xf) && xf.turns() else {
    return (turn, clip)
  }
  let rounds = match turns.rounds.get(self.slot_pack(slot)) {
    Some(None) => return (turn, clip)
    Some(Some(rounds)) => rounds
    None => []
  }
  match
    Turn::open(
      turn,
      slot,
      xf,
      m,
      x,
      y,
      self.rects[slot],
      turns.scale,
      clip,
      rounds,
    ) {
    Some(t) => (Some(t), t.flat_clip(turns.scale))
    None => (turn, clip)
  }
}

///|
/// The most clips the packet needs at a time for `slot` and what is in it, with groups for all that
/// has a transform to turn it.
fn Scene::clips_in(
  self : Scene,
  xforms : Map[UInt64, TransformStyle],
  slot : Int32,
) -> Int32 {
  let mut most = 0
  let mut c = self.first_child[slot]
  while c >= 0 {
    let n = self.clips_in(xforms, c)
    if n > most {
      most = n
    }
    c = self.next_sibling[c]
  }
  if self.layouts[slot].overflow is Clip {
    most += 1
  }
  if xforms.get(self.slot_pack(slot)) is Some(xf) && xf.turns() {
    most += 1
  }
  most
}

///|
fn PixelClip::points(self : PixelClip, scale : Double) -> @nb.Rect {
  @nb.Rect::new(
    Float::from_double(self.x0.to_double() / scale),
    Float::from_double(self.y0.to_double() / scale),
    Float::from_double((self.x1 - self.x0).to_double() / scale),
    Float::from_double((self.y1 - self.y0).to_double() / scale),
  )
}

///|
/// The whole pixels that hold `r`.
fn pixels_around(r : @nb.Rect, scale : Double) -> PixelClip {
  let whole = (v : Double) => {
    max_d(-max_flat_px, -max_d(-max_flat_px, -v)).to_int64()
  }
  let x = r.x.to_double()
  let y = r.y.to_double()
  let x0 = whole((x * scale + turn_edge_px).floor())
  let y0 = whole((y * scale + turn_edge_px).floor())
  let x1 = whole(((x + r.w.to_double()) * scale - turn_edge_px).ceil())
  let y1 = whole(((y + r.h.to_double()) * scale - turn_edge_px).ceil())
  {
    x0,
    y0,
    x1: if x1 > x0 && !r.is_empty() {
      x1
    } else {
      x0
    },
    y1: if y1 > y0 && !r.is_empty() {
      y1
    } else {
      y0
    },
  }
}

///|
/// Opens the group of `turn` in the packet, and returns the clip it begins with, in flat pixels.
/// The command holds the scissor in the window, and the entry on it the rest.
fn Turn::push(
  self : Turn,
  scale : Double,
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> PixelClip raise PacketError {
  let clip = pixels_around(self.flat_clip(scale), scale)
  enc.push_flat_clip(
    clip,
    pixels_around(window_clip(self.outer, self.around), scale),
  )
  sidecar.push_turn((enc.current_cmd_count() - 1).reinterpret_as_uint(), {
    xx: Float::from_double(self.xx),
    xy: Float::from_double(self.xy),
    yx: Float::from_double(self.yx),
    yy: Float::from_double(self.yy),
    tx: Float::from_double(self.tx * scale),
    ty: Float::from_double(self.ty * scale),
    clip: clip.points(1.0),
  })
  clip
}

///|
/// Pushes `clip` as `shown`. Flat pixels can be outside the viewport, so nothing is cut to it.
fn PacketEncoder::push_flat_clip(
  self : PacketEncoder,
  clip : PixelClip,
  shown : PixelClip,
) -> Unit raise PacketError {
  guard self.clip_depth < max_clip_depth else {
    raise ClipStackOverflow(max_clip_depth)
  }
  self.flush_quad_range()
  if self.clip_stack.length() == 0 {
    self.clip_stack = FixedArray::make(max_clip_depth, clip)
  }
  self.clip_stack[self.clip_depth] = clip
  self.clip_depth += 1
  if clip.is_empty() {
    self.empty_clip_depth += 1
  }
  self.cmds.push(
    PushClip(
      shown.x0.to_int(),
      shown.y0.to_int(),
      (shown.x1 - shown.x0).to_int(),
      (shown.y1 - shown.y0).to_int(),
      0U,
    ),
  )
}

///|
/// `push_clip_edges` for a node that can be in a group, with `clip` what is around it there.
fn PacketEncoder::push_clip_in(
  self : PacketEncoder,
  turn : Turn?,
  clip : PixelClip,
  x0 : Int64,
  y0 : Int64,
  x1 : Int64,
  y1 : Int64,
) -> PixelClip raise PacketError {
  if turn is None {
    return self.push_clip_edges(x0, y0, x1, y1)
  }
  let x0 = clamp_i64(x0, clip.x0, clip.x1)
  let y0 = clamp_i64(y0, clip.y0, clip.y1)
  let inner : PixelClip = {
    x0,
    y0,
    x1: clamp_i64(x1, x0, clip.x1),
    y1: clamp_i64(y1, y0, clip.y1),
  }
  self.push_flat_clip(inner, inner)
  inner
}
