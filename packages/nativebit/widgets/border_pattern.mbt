///|
#derive(Eq, Debug)
pub enum BorderPattern {
  Solid
  Dashes(Float, Float)
  Dots(Float)
}

///|
/// Dash length and gap in points. Invalid lengths leave a solid border.
pub fn Border::dashed(
  self : Border,
  length_pt : Float,
  gap_pt : Float,
) -> Border {
  let length = @nb.sanitize_float(length_pt)
  let gap = @nb.sanitize_float(gap_pt)
  {
    ..self,
    pattern: if length > 0 && gap > 0 {
      Dashes(length, gap)
    } else {
      Solid
    },
  }
}

///|
/// Round dots as wide as their side. The widest side sets the pitch.
pub fn Border::dotted(self : Border, gap_pt : Float) -> Border {
  let gap = @nb.sanitize_float(gap_pt)
  { ..self, pattern: if gap > 0 { Dots(gap) } else { Solid }, }
}

///|
/// Measure clockwise on one closed path so a new side never restarts the pattern.
/// Its origin is the top tangent of the upper-left corner.
fn BorderPattern::mask(
  self : BorderPattern,
  scale : Double,
  w : Double,
  h : Double,
  l : Double,
  t : Double,
  r : Double,
  b : Double,
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
) -> (Double, Double, Int32) -> Bool {
  let (ink, gap, dots) = match self {
    Solid => return (_, _, _) => true
    Dashes(a, b) => (a.to_double() * scale, b.to_double() * scale, false)
    Dots(g) => (l.max(t).max(r).max(b), g.to_double() * scale, true)
  }
  let width = (w - (l + r) * 0.5).max(0)
  let height = (h - (t + b) * 0.5).max(0)
  let side = [t, r, b, l]
  let lengths = [width, height, width, height]
  let half = width.min(height) * 0.5
  let radii = [tl, tr, br, bl].mapi((i, v) => {
    if v > 0 {
      (v + side[i].max(side[(i + 3) % 4]) * 0.5).min(half)
    } else {
      0.0
    }
  })
  let starts : Array[Double] = []
  let mut total = 0.0
  for i in 0..<4 {
    starts.push(total - radii[i])
    total += lengths[i] -
      radii[i] -
      radii[(i + 1) % 4] +
      radii[(i + 1) % 4] * @math.PI / 2
  }
  guard total > 0 && ink + gap > 0 else { return (_, _, _) => true }
  let step = total / (total / (ink + gap)).round().max(1)
  let run = step * ink / (ink + gap)
  (x, y, i) => {
    let dx = x - l * 0.5
    let dy = y - t * 0.5
    let (u, v) = match i {
      0 => (dx, dy)
      1 => (dy, width - dx)
      2 => (width - dx, height - dy)
      _ => (height - dy, dx)
    }
    let length = lengths[i]
    let after = u > length * 0.5
    let rad = radii[if after { (i + 1) % 4 } else { i }]
    let along = if after { length - u } else { u }
    let (s, normal) = if rad > 0 && along < rad && v < rad {
      let a = rad - along
      let c = rad - v
      let arc = rad * @math.atan2(a, c)
      (
        if after {
          length - rad + arc
        } else {
          rad - arc
        },
        rad - (a * a + c * c).sqrt(),
      )
    } else {
      (u, v)
    }
    let z = starts[i] + s
    let d = z - step * (z / step).round()
    if dots {
      d * d + normal * normal <= side[i] * side[i] * 0.25
    } else {
      d.abs() <= run * 0.5
    }
  }
}
