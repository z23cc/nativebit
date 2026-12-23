///|
fn finite(x : Double) -> Bool {
  !x.is_nan() && !x.is_inf()
}

///|
fn unit(x : Double) -> Double {
  if finite(x) {
    x.max(0).min(1)
  } else {
    0
  }
}

///|
priv enum ScaleKind {
  Point
  Linear
  Band
}

///|
/// Band values are zero-based indices into categories.
pub struct Scale {
  priv kind : ScaleKind
  domain : (Double, Double)?
  reverse : Bool
  inner : Double
  outer : Double
  cap : Double
  categories : Array[String]
}

///|
pub fn point(reverse~ : Bool = false) -> Scale {
  {
    kind: Point,
    domain: None,
    reverse,
    inner: 0,
    outer: 0,
    cap: 1.0e30,
    categories: [],
  }
}

///|
pub fn linear(domain? : (Double, Double), reverse~ : Bool = false) -> Scale {
  { ..point(reverse~), kind: Linear, domain, }
}

///|
pub fn band(
  categories~ : Array[String] = [],
  inner~ : Double = 0.16,
  outer~ : Double = 0.08,
  max_width~ : Double = 1.0e30,
  reverse~ : Bool = false,
) -> Scale {
  {
    ..point(reverse~),
    kind: Band,
    categories,
    inner: unit(inner),
    outer: unit(outer),
    cap: if finite(max_width) {
      max_width.max(0)
    } else {
      1.0e30
    },
  }
}

///|
pub struct Axis {
  scale : Scale
  lo : Double
  hi : Double
  ticks : Array[Double]
  width : Double
  priv span : Double
  priv step : Double
  priv flip : Bool
}

///|
pub fn Axis::position(self : Axis, v : Double) -> Double {
  let d = self.hi - self.lo
  let p = match self.scale.kind {
    Band => (v - self.hi / 2) * self.step + self.span / 2
    _ if d == 0 => self.span / 2
    _ if d.is_inf() =>
      (v / 2 - self.lo / 2) / (self.hi / 2 - self.lo / 2) * self.span
    _ => (v - self.lo) / d * self.span
  }
  if self.flip {
    self.span - p
  } else {
    p
  }
}

///|
pub fn Scale::resolve(
  self : Scale,
  rows : Int32,
  span : Double,
  extent~ : (Double, Double) = (0, 1),
  vertical~ : Bool = false,
) -> Axis {
  let span = if finite(span) { span.max(0) } else { 0 }
  let n = if self.categories.is_empty() {
    rows.max(0)
  } else {
    self.categories.length()
  }
  let count = n.to_double()
  let step = span / (count - self.inner + 2 * self.outer).max(1)
  let flip = self.reverse != (vertical && self.kind is Linear)
  let base : Axis = {
    scale: self,
    lo: 0,
    hi: (count - 1).max(0),
    ticks: [],
    width: if self.kind is Band {
      (step * (1 - self.inner)).min(self.cap)
    } else {
      0
    },
    span,
    step,
    flip,
  }
  guard self.kind is Linear else {
    let stride = (count / (span / 32).max(1)).ceil().to_int().max(1)
    for i = 0; i < n; i = i + stride {
      base.ticks.push(i.to_double())
    }
    return base
  }
  let (a, b) = self.domain.unwrap_or(extent)
  let (lo, hi) = if finite(a) && finite(b) {
    (a.min(b), a.max(b))
  } else {
    (0.0, 1.0)
  }
  let intervals = (span / 34).round().max(1).min(10)
  let raw = (hi - lo) / intervals
  let power = @math.pow(10, @math.log10(raw).floor())
  let mut gap = power
  let mut best = @double.infinity
  // Compare counts after rounding, since a step can add a tick at each end.
  for k in [1.0, 2.0, 5.0, 10.0] {
    let step = k * power
    if !finite(step) || step <= 0 {
      continue
    }
    let count = (hi / step).ceil() - (lo / step).floor()
    let score = (count - intervals).abs() +
      (if count > intervals { 0.5 } else { 0.0 })
    if score < best {
      best = score
      gap = step
    }
  }
  guard finite(gap) && gap > 0 && finite(lo / gap) else {
    return { ..base, lo, hi, ticks: if lo == hi { [lo] } else { [lo, hi] }, }
  }
  let automatic = self.domain is None
  let first = if automatic { (lo / gap).floor() } else { (lo / gap).ceil() }
  let last = if automatic { (hi / gap).ceil() } else { (hi / gap).floor() }
  let lo = if automatic && finite(first * gap) { tick(first, gap) } else { lo }
  let hi = if automatic && finite(last * gap) { tick(last, gap) } else { hi }
  for i in 0..<18 {
    let t = tick(first + i.to_double(), gap)
    if t > hi {
      break
    }
    if t >= lo {
      base.ticks.push(t)
    }
  }
  if base.ticks.length() < 2 {
    return { ..base, lo, hi, ticks: [lo, hi], step: gap, }
  }
  { ..base, lo, hi, step: gap, }
}

///|
/// Widen both automatic domains by whole ticks.
fn aligned(a : Axis, b : Axis) -> (Axis, Axis) {
  guard a.scale.domain is None &&
    b.scale.domain is None &&
    a.scale.kind is Linear &&
    b.scale.kind is Linear else {
    return (a, b)
  }
  let gap = (v : Axis) => {
    if v.step > 0 && v.hi > v.lo && finite(v.hi - v.lo) {
      v.step
    } else {
      1.0
    }
  }
  let below = (v : Axis) => (v.lo / gap(v)).floor()
  let above = (v : Axis) => (v.hi / gap(v)).ceil()
  let zero = a.lo <= 0 &&
    a.hi >= 0 &&
    b.lo <= 0 &&
    b.hi >= 0 &&
    a.flip == b.flip
  let low = below(a).min(below(b))
  let n = if zero {
    above(a).max(above(b)) - low
  } else {
    (above(a) - below(a)).max(above(b) - below(b))
  }
  guard n >= 1 && n <= 32 else { return (a, b) }
  let widen = (v : Axis) => {
    let start = if zero {
      low
    } else if v.lo == 0 {
      0.0
    } else {
      below(v) - ((n - above(v) + below(v)) / 2).floor()
    }
    let ticks = Array::makei(n.to_int() + 1, i => {
      tick(start + i.to_double(), gap(v))
    })
    { ..v, lo: ticks[0], hi: ticks[n.to_int()], ticks, }
  }
  (widen(a), widen(b))
}

///|
/// Generate fractional ticks from an integer numerator, avoiding 3 * 0.2 noise.
fn tick(i : Double, gap : Double) -> Double {
  if gap >= 1 || gap <= 0 {
    return i * gap
  }
  let factor = @math.pow(10, -@math.log10(gap).floor())
  let numerator = i * (gap * factor).round()
  if finite(numerator) && finite(factor) {
    numerator / factor
  } else {
    i * gap
  }
}
