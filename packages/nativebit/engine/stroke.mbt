///|
/// One piece of a line: a cubic curve with a width and a colour, in points from the top left corner
/// of the node that draws it. A straight line is a cubic too (`Stroke::line`).
///
/// - The width may change along the way (`tapered`), down to a point for an arrow head. Any other
///   line is never drawn thinner than one device pixel, however far it is zoomed out.
/// - A line may have dashes (`dashed`, `dash_route`). They are measured along the curve, so they
///   are even in a bend.
/// - The ends are flat. Two strokes with the same width join without a seam where one ends and the
///   next of the list begins, as long as the direction does not change there.
/// - A solid line of one width may have round ends (`round_ends`), half a circle beyond each end.
///   Where two of them meet they make a round corner.
/// - A translucent stroke is darker where it lies over another or over itself.
#derive(Eq, Debug)
pub struct Stroke {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
  x2 : Double
  y2 : Double
  x3 : Double
  y3 : Double
  width : Double
  end_width : Double
  /// The length of a dash and of the gap after it; both 0 for a solid line.
  dash : Double
  gap : Double
  /// How far into the pattern the stroke begins.
  phase : Double
  /// Both ends are round.
  round : Bool
  color : @nb.Color
}

///|
/// A curve from `(x0, y0)` to `(x3, y3)`, with the two points between as its control points.
pub fn Stroke::curve(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  x3 : Double,
  y3 : Double,
  width~ : Double,
  color~ : @nb.Color,
) -> Stroke {
  {
    x0,
    y0,
    x1,
    y1,
    x2,
    y2,
    x3,
    y3,
    width,
    end_width: width,
    dash: 0.0,
    gap: 0.0,
    phase: 0.0,
    round: false,
    color,
  }
}

///|
/// A straight line.
pub fn Stroke::line(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  width~ : Double,
  color~ : @nb.Color,
) -> Stroke {
  let dx = (x1 - x0) / 3.0
  let dy = (y1 - y0) / 3.0
  Stroke::curve(
    x0,
    y0,
    x0 + dx,
    y0 + dy,
    x1 - dx,
    y1 - dy,
    x1,
    y1,
    width~,
    color~,
  )
}

///|
/// The same stroke with `end_width` at its end; the width changes evenly. It has no dashes
/// and flat ends.
pub fn Stroke::tapered(self : Stroke, end_width : Double) -> Stroke {
  { ..self, end_width, dash: 0.0, gap: 0.0, phase: 0.0, round: false, }
}

///|
/// The same stroke in dashes of `dash` with gaps of `gap` between them, beginning `phase` into the
/// pattern. The dashes have flat ends. Solid when one of both is not above zero, or when the stroke
/// is tapered.
pub fn Stroke::dashed(
  self : Stroke,
  dash : Double,
  gap : Double,
  phase~ : Double = 0.0,
) -> Stroke {
  guard dash > 0.0 && gap > 0.0 && self.width == self.end_width else {
    return { ..self, dash: 0.0, gap: 0.0, phase: 0.0, }
  }
  let period = dash + gap
  {
    ..self,
    dash,
    gap,
    phase: phase - (phase / period).floor() * period,
    round: false,
  }
}

///|
/// The same stroke with round ends, for a solid line of one width. Any other stroke stays as it is.
pub fn Stroke::round_ends(self : Stroke) -> Stroke {
  { ..self, round: self.dash == 0.0 && self.width == self.end_width, }
}

///|
/// The strokes of one route, each beginning where the one before ends, in dashes that go on from
/// one to the next.
pub fn dash_route(
  route : ArrayView[Stroke],
  dash : Double,
  gap : Double,
  phase~ : Double = 0.0,
) -> Array[Stroke] {
  let mut at = phase
  let out = Array(capacity=route.length())
  for s in route {
    out.push(s.dashed(dash, gap, phase=at))
    at += s.length()
  }
  out
}

///|
/// The point of the curve at `t`, 0 at its start and 1 at its end.
pub fn Stroke::point_at(self : Stroke, t : Double) -> (Double, Double) {
  let u = 1.0 - t
  let a = u * u * u
  let b = 3.0 * u * u * t
  let c = 3.0 * u * t * t
  let d = t * t * t
  (
    a * self.x0 + b * self.x1 + c * self.x2 + d * self.x3,
    a * self.y0 + b * self.y1 + c * self.y2 + d * self.y3,
  )
}

///|
fn Stroke::is_straight(self : Stroke) -> Bool {
  let dx = self.x3 - self.x0
  let dy = self.y3 - self.y0
  (self.x1 - self.x0) * dy == (self.y1 - self.y0) * dx &&
  (self.x2 - self.x0) * dy == (self.y2 - self.y0) * dx
}

///|
/// The length along the curve, in points.
pub fn Stroke::length(self : Stroke) -> Double {
  let n = 64
  let mut total = 0.0
  let mut last = (self.x0, self.y0)
  for i in 1..<=n {
    let p = self.point_at(i.to_double() / n.to_double())
    total += @math.hypot(p.0 - last.0, p.1 - last.1)
    last = p
  }
  total
}

///|
/// The box around the control points, and so around the curve, grown by half the width:
/// `(left, top, right, bottom)`.
pub fn Stroke::bounds(self : Stroke) -> (Double, Double, Double, Double) {
  let half = max_d(self.width, self.end_width) * 0.5
  let low = (a : Double, b : Double, c : Double, d : Double) => {
    -max_d(max_d(-a, -b), max_d(-c, -d)) - half
  }
  let high = (a : Double, b : Double, c : Double, d : Double) => {
    max_d(max_d(a, b), max_d(c, d)) + half
  }
  (
    low(self.x0, self.x1, self.x2, self.x3),
    low(self.y0, self.y1, self.y2, self.y3),
    high(self.x0, self.x1, self.x2, self.x3),
    high(self.y0, self.y1, self.y2, self.y3),
  )
}

///|
/// How far `(x, y)` is from what the stroke covers, 0 on it. A gap between dashes counts as covered.
pub fn Stroke::distance(self : Stroke, x : Double, y : Double) -> Double {
  let off = (t : Double) => {
    let p = self.point_at(t)
    let half = 0.5 * (self.width + (self.end_width - self.width) * t)
    @math.hypot(p.0 - x, p.1 - y) - half
  }
  let n = 32
  let step = 1.0 / n.to_double()
  let mut best = off(0.0)
  let mut near = 0.0
  for i in 1..<=n {
    let t = i.to_double() * step
    let d = off(t)
    if d < best {
      best = d
      near = t
    }
  }
  let mut low = max_d(0.0, near - step)
  let mut high = -max_d(-1.0, -(near + step))
  for _ in 0..<24 {
    let a = low + (high - low) / 3.0
    let b = high - (high - low) / 3.0
    if off(a) < off(b) {
      high = b
    } else {
      low = a
    }
  }
  let refined = off((low + high) * 0.5)
  max_d(0.0, if refined < best { refined } else { best })
}

///|
/// The index of the stroke nearest to `(x, y)`, or of the last such one, the one on top; `None` when
/// none is within `reach`. All of it is in the points of the strokes: under a zoom divide the reach
/// by the scale.
pub fn hit_strokes(
  strokes : ArrayView[Stroke],
  x : Double,
  y : Double,
  reach~ : Double,
) -> Int32? {
  let mut best = reach
  let mut found : Int32? = None
  for i, s in strokes {
    let (x0, y0, x1, y1) = s.bounds()
    guard x >= x0 - best && x <= x1 + best && y >= y0 - best && y <= y1 + best else {
      continue
    }
    let d = s.distance(x, y)
    if d <= best {
      best = d
      found = Some(i)
    }
  }
  found
}
