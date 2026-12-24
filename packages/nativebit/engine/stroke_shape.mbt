///|
/// What a stroke covers, once for everything that asks: straight pieces between these cuts. A piece
/// is the area between the four corners `(x, y) ± half * (nx, ny)` of its two cuts. The hosts draw
/// the same pieces, a hit test measures the distance to them, and the boxes of a host without strokes
/// lie along them. `StrokeSet::encode` sends the box around them.
priv struct StrokeCut {
  /// In px, and the unit normal of the curve there.
  x : Double
  y : Double
  nx : Double
  ny : Double
  half : Double
  /// How far along the curve it is: in the node's own points, which dashes are measured in, and in px.
  along : Double
  along_px : Double
}

///|
/// How far outside its pieces a stroke can colour a pixel, in px: the smoothed side, at most 1 on the
/// slant of a taper, across an end smoothed by half a pixel.
let stroke_fringe_px : Double = 2.0

///|
/// The cuts of a stroke drawn at `place`. A line of one width is at least `thinnest` px wide.
///
/// The number of pieces and the direction at a cut are those of `stroke_wire.mbt`, "A host draws".
fn Stroke::cuts(
  self : Stroke,
  place : StrokePlace,
  thinnest~ : Double,
) -> Array[StrokeCut] {
  let sx = place.sx.to_double()
  let sy = place.sy.to_double()
  let unit = -max_d(-sx, -sy)
  let ax = place.x.to_double() + self.x0 * sx
  let ay = place.y.to_double() + self.y0 * sy
  let bx = place.x.to_double() + self.x1 * sx
  let by = place.y.to_double() + self.y1 * sy
  let cx = place.x.to_double() + self.x2 * sx
  let cy = place.y.to_double() + self.y2 * sy
  let dx = place.x.to_double() + self.x3 * sx
  let dy = place.y.to_double() + self.y3 * sy
  let w0 = self.width * unit
  let w1 = self.end_width * unit
  let bend = max_d(
    @math.hypot(ax - 2.0 * bx + cx, ay - 2.0 * by + cy),
    @math.hypot(bx - 2.0 * cx + dx, by - 2.0 * cy + dy),
  )
  let n = if bend < 0.01 {
    1
  } else {
    (3.0 * (bend + max_d(w0, w1)))
    .sqrt()
    .ceil()
    .clamp(min=1.0, max=128.0)
    .to_int()
  }
  let mut along = 0.0
  let mut along_px = 0.0
  let mut last = (self.x0, self.y0)
  let out = Array(capacity=n + 1)
  for i in 0..<=n {
    let t = i.to_double() / n.to_double()
    let u = 1.0 - t
    let p = self.point_at(t)
    let step_x = p.0 - last.0
    let step_y = p.1 - last.1
    along += @math.hypot(step_x, step_y)
    along_px += @math.hypot(step_x * sx, step_y * sy)
    last = p
    let mut vx = u * u * (bx - ax) + 2.0 * u * t * (cx - bx) + t * t * (dx - cx)
    let mut vy = u * u * (by - ay) + 2.0 * u * t * (cy - by) + t * t * (dy - cy)
    if vx * vx + vy * vy < 1.0e-8 {
      vx = if t < 0.5 { cx - ax } else { dx - bx }
      vy = if t < 0.5 { cy - ay } else { dy - by }
    }
    if vx * vx + vy * vy < 1.0e-8 {
      vx = dx - ax
      vy = dy - ay
    }
    let long = @math.hypot(vx, vy)
    let (vx, vy) = if long > 0.0 { (vx / long, vy / long) } else { (1.0, 0.0) }
    let wide = w0 + (w1 - w0) * t
    out.push({
      x: place.x.to_double() + p.0 * sx,
      y: place.y.to_double() + p.1 * sy,
      nx: -vy,
      ny: vx,
      half: 0.5 *
      (if self.width == self.end_width { max_d(wide, thinnest) } else { wide }),
      along,
      along_px,
    })
  }
  out
}

///|
/// How far `(x, y)` is from the pieces, 0 on one; far more than any reach when they cover nothing.
fn cuts_distance(
  cuts : Array[StrokeCut],
  round : Bool,
  x : Double,
  y : Double,
) -> Double {
  let mut best = 1.0e300
  let less = (d : Double) => if d < best { best = d }
  if round {
    for end in [cuts[0], cuts[cuts.length() - 1]] {
      less(max_d(0.0, @math.hypot(end.x - x, end.y - y) - end.half))
    }
  }
  for i in 1..<cuts.length() {
    let a = cuts[i - 1]
    let b = cuts[i]
    // A flat line that goes nowhere covers nothing.
    guard b.along_px > a.along_px else { continue }
    let p0 = (a.x - a.nx * a.half - x, a.y - a.ny * a.half - y)
    let p1 = (a.x + a.nx * a.half - x, a.y + a.ny * a.half - y)
    let p2 = (b.x - b.nx * b.half - x, b.y - b.ny * b.half - y)
    let p3 = (b.x + b.nx * b.half - x, b.y + b.ny * b.half - y)
    // The two triangles a host draws, seen from the point.
    if around_origin(p0, p1, p2) || around_origin(p1, p2, p3) {
      return 0.0
    }
    less(origin_to_line(p0, p1))
    less(origin_to_line(p1, p3))
    less(origin_to_line(p3, p2))
    less(origin_to_line(p2, p0))
  }
  best
}

///|
fn around_origin(
  a : (Double, Double),
  b : (Double, Double),
  c : (Double, Double),
) -> Bool {
  let side = (p : (Double, Double), q : (Double, Double)) => {
    p.0 * q.1 - p.1 * q.0
  }
  let d = side(a, b)
  let e = side(b, c)
  let f = side(c, a)
  // All zero is a triangle without an area.
  (d >= 0.0 && e >= 0.0 && f >= 0.0 && d + e + f > 0.0) ||
  (d <= 0.0 && e <= 0.0 && f <= 0.0 && d + e + f < 0.0)
}

///|
fn origin_to_line(a : (Double, Double), b : (Double, Double)) -> Double {
  let dx = b.0 - a.0
  let dy = b.1 - a.1
  let long = dx * dx + dy * dy
  let t = if long > 0.0 {
    (-(a.0 * dx + a.1 * dy) / long).clamp(min=0.0, max=1.0)
  } else {
    0.0
  }
  @math.hypot(a.0 + dx * t, a.1 + dy * t)
}

///|
/// The strokes at 100 % on a screen with one pixel for a point.
let stroke_plain_place : StrokePlace = {
  x: 0.0,
  y: 0.0,
  sx: 1.0,
  sy: 1.0,
  opacity_u16: 65535U,
}

///|
/// How far `(x, y)` is from what the stroke covers, 0 on it. A gap between dashes counts as covered;
/// a flat end ends there. A flat line without a length covers nothing and is farther than any reach.
///
/// All of it is in the points of the stroke. `scale` is how large it is shown: a curve is drawn in
/// straight pieces, at most a quarter pixel off, and at a larger scale there are more of them.
pub fn Stroke::distance(
  self : Stroke,
  x : Double,
  y : Double,
  scale~ : Double = 1.0,
) -> Double {
  let k = Float::from_double(scale)
  let place = { ..stroke_plain_place, sx: k, sy: k, }
  cuts_distance(
    self.cuts(place, thinnest=0.0),
    self.round,
    x * scale,
    y * scale,
  ) /
  scale
}

///|
/// The nearest of `count` strokes, the last of equal ones, as `hit_strokes` says. `at` gives a stroke,
/// or `None` for one that is not there to be hit.
fn nearest_stroke(
  count : Int32,
  at : (Int32) -> Stroke?,
  place : StrokePlace,
  thinnest : Double,
  x : Double,
  y : Double,
  reach : Double,
) -> Int32? {
  let mut best = reach
  let mut found : Int32? = None
  let sx = place.sx.to_double()
  let sy = place.sy.to_double()
  for i in 0..<count {
    guard at(i) is Some(s) else { continue }
    let (x0, y0, x1, y1) = s.bounds()
    let room = best + thinnest
    guard x >= place.x.to_double() + x0 * sx - room &&
      x <= place.x.to_double() + x1 * sx + room &&
      y >= place.y.to_double() + y0 * sy - room &&
      y <= place.y.to_double() + y1 * sy + room else {
      continue
    }
    let d = cuts_distance(s.cuts(place, thinnest~), s.round, x, y)
    if d <= best {
      best = d
      found = Some(i)
    }
  }
  found
}

///|
/// The index of the stroke nearest to `(x, y)`, or of the last such one, the one on top; `None` when
/// none is within `reach`. A transparent stroke is not there. All of it is in the points of the
/// strokes. For strokes a window shows, `Scene::stroke_at` asks what is on the screen.
pub fn hit_strokes(
  strokes : ArrayView[Stroke],
  x : Double,
  y : Double,
  reach~ : Double,
) -> Int32? {
  nearest_stroke(
    strokes.length(),
    i => if strokes[i].color.a() > 0 { Some(strokes[i]) } else { None },
    stroke_plain_place,
    0.0,
    x,
    y,
    reach,
  )
}
