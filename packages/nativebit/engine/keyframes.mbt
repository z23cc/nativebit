///|
fn Ease::valid(self : Ease) -> Bool {
  match self {
    Steps(n, JumpNone) => n >= 2
    Steps(n, _) => n >= 1
    Bezier(a, b, c, d) =>
      a >= 0 && a <= 1 && c >= 0 && c <= 1 && b.is_finite() && d.is_finite()
    _ => true
  }
}

///|
/// Stop times are absolute milliseconds from the start of a pass. Each easing
/// leads into its stop. Zero plays repeats indefinitely.
pub fn MotionTrack::frames(
  x : Double,
  stops : Array[(Int32, Double, Ease)],
  plays~ : Int32 = 1,
  alternate~ : Bool = false,
) -> MotionTrack? {
  guard x.is_finite() && !stops.is_empty() && plays >= 0 else { return None }
  let mut prev = 0
  let mut last = x
  for stop in stops {
    let (ms, y, ease) = stop
    guard ms > prev && (y - last).is_finite() && ease.valid() else {
      return None
    }
    prev = ms
    last = y
  }
  let target = if plays == 0 || (alternate && plays % 2 == 0) {
    x
  } else {
    last
  }
  Some({
    x,
    v: 0,
    target,
    travel: Frames(stops.copy(), plays.to_uint64(), alternate),
  })
}

///|
fn sample_frames(
  x : Double,
  stops : Array[(Int32, Double, Ease)],
  pass_ns : UInt64,
  reverse : Bool,
) -> (Double, Double) {
  let mut lo = 0
  let mut hi = stops.length() - 1
  // At a stop use the derivative of the leg we are about to traverse.
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    let at = stops[mid].0.to_uint64() * 1_000_000UL
    if at < pass_ns || (at == pass_ns && !reverse) {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let (ms, y, ease) = stops[lo]
  let (start, from) = if lo == 0 {
    (0, x)
  } else {
    (stops[lo - 1].0, stops[lo - 1].1)
  }
  let duration = (ms - start).to_double()
  let t = (pass_ns - start.to_uint64() * 1_000_000UL).to_double() /
    (duration * 1_000_000)
  let (u, slope) = ease.at(t)
  let pos = if t == 1 { y } else { from + (y - from) * u }
  let v = (y - from) * slope * 1000 / duration
  (pos, if reverse { -v } else { v })
}

///|
struct MotionRamp {
  stops : Array[(Double, @nb.Color, Ease)]
}

///|
/// At least two distinct stops in increasing order. The easing belongs to the upper stop.
pub fn MotionRamp::new(stops : Array[(Double, @nb.Color, Ease)]) -> MotionRamp? {
  guard stops.length() >= 2 else { return None }
  for i, stop in stops {
    guard stop.0.is_finite() && stop.2.valid() else { return None }
    if i > 0 {
      let dx = stop.0 - stops[i - 1].0
      guard dx > 0 && dx.is_finite() else { return None }
    }
  }
  Some({ stops: stops.copy(), })
}

///|
/// Clamp to the ramp and interpolate premultiplied linear colors.
pub fn MotionRamp::color(self : MotionRamp, x : Double) -> @nb.Color {
  let stops = self.stops
  if !(x > stops[0].0) {
    return stops[0].1
  }
  let mut lo = 1
  let mut hi = stops.length() - 1
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if stops[mid].0 < x {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  let (end, b, ease) = stops[lo]
  if x >= end {
    return b
  }
  let (start, a, _) = stops[lo - 1]
  let u = ease.at((x - start) / (end - start)).0
  if u <= 0 {
    return a
  }
  if u >= 1 {
    return b
  }
  let (r, g, blue, alpha) = color_to_linear_premul(a)
  let (r1, g1, b1, a1) = color_to_linear_premul(b)
  linear_premul_to_color(
    r + (r1 - r) * u,
    g + (g1 - g) * u,
    blue + (b1 - blue) * u,
    alpha + (a1 - alpha) * u,
  )
}

///|
pub fn Scene::apply_motion_color(
  self : Scene,
  id : StableId,
  prop : SpringProp,
  color : @nb.Color,
) -> Unit {
  guard self.is_valid(id) && spring_prop_is_color(prop) else { return }
  self.apply_motion_paint(id, prop, 0, color)
}
