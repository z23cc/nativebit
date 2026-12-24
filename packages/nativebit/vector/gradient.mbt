///|
const Bins = 4096

///|
/// The units of work for a color that no table has.
const ExactUnits = 8

///|
priv struct RampTable {
  stops : Array[Stop]
  colors : FixedArray[Int32]
  solid_alpha : Bool
}

///|
priv enum Parameter {
  Line(Point, Point, Double)
  Focus(Point, Point, Double)
  Angle(Point, Double)
}

///|
priv struct Gradient {
  table : RampTable
  parameter : Parameter
  inv : Affine
  spread : Spread
}

///|
fn RampTable::matches(t : RampTable, s : Array[Stop]) -> Bool {
  if t.stops.length() != s.length() {
    return false
  }
  for i, a in s {
    let b = t.stops[i]
    if a.offset != b.offset || a.color.to_uint() != b.color.to_uint() {
      return false
    }
  }
  true
}

///|
fn Canvas::table(c : Canvas, s : Array[Stop]) -> RampTable {
  // Paint is a public enum with mutable stop arrays. Key a bounded cache by
  // snapshots so mutating a stop cannot leave a stale table.
  for t in c.ramps {
    if t.matches(s) {
      return t
    }
  }
  let solid_alpha = s.all(a => a.color.a() == 255)
  let stride = if solid_alpha { 1 } else { 4 }
  let colors = FixedArray::make((Bins + 1) * stride, 0)
  for i in 0..<=Bins {
    let p = ramp(s, Pad, i.to_double() / Bins.to_double())
    if solid_alpha {
      colors[i] = byte(p.b).to_int() |
        (byte(p.g).to_int() << 8) |
        (byte(p.r).to_int() << 16)
    } else {
      colors[4 * i] = (p.b * 256 + 0.5).to_int()
      colors[4 * i + 1] = (p.g * 256 + 0.5).to_int()
      colors[4 * i + 2] = (p.r * 256 + 0.5).to_int()
      colors[4 * i + 3] = (p.a * 256 + 0.5).to_int()
    }
  }
  // Half a bin plus atan lookup error is < 0.00017 turns. Across a
  // 1/8-wide ramp this costs < 0.35 per channel before rounding.
  for i in 1..<s.length() {
    let a = s[i - 1].offset
    let b = s[i].offset
    if b - a < 0.125 {
      let lo = (a * 4096).to_int().clamp(min=0, max=Bins)
      let hi = (b * 4096).to_int().clamp(min=0, max=Bins)
      for j in (lo - 2).max(0)..<(hi + 3).min(Bins + 1) {
        colors[j * stride] = -1
      }
    }
  }
  let table : RampTable = { stops: s.copy(), colors, solid_alpha, }
  if c.ramps.length() >= 8 {
    ignore(c.ramps.remove(0))
  }
  c.ramps.push(table)
  table
}

///|
fn Canvas::prepare(c : Canvas, paint : Paint, m : Affine) -> Gradient? {
  let inv = m.invert().unwrap_or(Affine::identity())
  // Incremental stepping assumes that the inverse transform does not hit
  // the coordinate clamp within a span.
  let max_x = c.bitmap.width_px.to_double()
  let max_y = c.bitmap.height_px.to_double()
  if !(inv.a.abs() * max_x + inv.c.abs() * max_y + inv.e.abs() < 1.0e9 &&
    inv.b.abs() * max_x + inv.d.abs() * max_y + inv.f.abs() < 1.0e9) {
    return None
  }
  let (parameter, stops, spread) : (Parameter, Array[Stop], Spread) = match
    paint {
    Transformed(p, t) => return c.prepare(p, m.multiply(t))
    Linear(a, b, s, r) => {
      let d = b.sub(a)
      let n = d.dot(d)
      if !(n > 0) {
        return None
      }
      (Line(a, d, n), s, r)
    }
    Radial(center, r, f, s, spread) => {
      let offset = f.sub(center)
      let v = if offset.norm() >= r {
        offset.mul(r * 0.999999 / offset.norm().max(0.000001))
      } else {
        offset
      }
      let k = r * r - v.dot(v)
      if !(k > r * r * 0.00001) {
        return None
      }
      (Focus(center, v, k), s, spread)
    }
    Conic(center, start, s, r) => (Angle(center, start / (2 * Pi)), s, r)
    _ => return None
  }
  if stops.is_empty() ||
    stops.length() > 4096 ||
    stops[0].offset < 0 ||
    stops[stops.length() - 1].offset > 1 {
    return None
  }
  Some({ parameter, inv, spread, table: c.table(stops), })
}

///|
let angles : FixedArray[Double] = FixedArray::makei(2049, i => {
  @math.atan2(i.to_double(), 2048) / (2 * Pi)
})

///|
fn Gradient::span(
  g : Gradient,
  c : Canvas,
  x : Int32,
  end : Int32,
  y : Int32,
  exact : (Double, Double) -> Pixel,
) -> Unit {
  let ids = c.raster.indices
  let m = g.inv
  let h = y.to_double() + 0.5
  let origin = m.apply(x.to_double() + 0.5, h)
  let step : Point = { x: m.a, y: m.b, }
  match g.parameter {
    Line(a, d, n) => {
      let mut t = origin.sub(a).dot(d) / n * 4096
      let dt = step.dot(d) / n * 4096
      for i in x..<end {
        ids[i] = (t + 0.5).floor().to_int()
        t += dt
      }
    }
    Focus(center, v, k) => {
      let d = origin.sub(center).sub(v)
      let mut b = d.dot(v) / k
      let db = step.dot(v) / k
      // q = (d·v/k)^2 + |d|²/k has constant second difference.
      let mut q = b * b + d.dot(d) / k
      let dd = db * db + step.dot(step) / k
      let mut dq = 2.0 * (b * db + d.dot(step) / k) + dd
      for i in x..<end {
        ids[i] = ((b + q.max(0).sqrt()) * 4096 + 0.5).to_int()
        b += db
        q += dq
        dq += 2 * dd
      }
    }
    Angle(center, start) => {
      let mut u = origin.x - center.x
      let mut v = origin.y - center.y
      let shift = start - start.floor()
      for i in x..<end {
        let a = u.abs()
        let b = v.abs()
        let mut t = if a > b {
          angles[(b / a * 2048 + 0.5).to_int()]
        } else if b > 0 {
          0.25 - angles[(a / b * 2048 + 0.5).to_int()]
        } else {
          0.0
        }
        if u < 0 {
          t = 0.5 - t
        }
        if v < 0 {
          t = -t
        }
        let j = ((t - shift + 2) * 4096 + 0.5).to_int() & 4095
        ids[i] = if j == 0 || a + b < 0.000001 { -1 } else { j }
        u += step.x
        v += step.y
      }
    }
  }
  if !(g.parameter is Angle(_, _)) {
    match g.spread {
      Pad =>
        for i in x..<end {
          ids[i] = ids[i].clamp(min=0, max=Bins)
        }
      Repeat =>
        for i in x..<end {
          let k = ids[i] & 4095
          ids[i] = if k == 0 || ids[i] >= 2147483647 { -1 } else { k }
        }
      Reflect =>
        for i in x..<end {
          let k = ids[i] & 8191
          ids[i] = if ids[i] >= 2147483647 || ids[i] <= -2147483647 {
            -1
          } else if k > Bins {
            8192 - k
          } else {
            k
          }
        }
    }
  }
  let b = c.bitmap
  let bytes = b.bytes
  let colors = g.table.colors
  let base = y * b.stride
  let mut first = end
  let mut last = x
  if c.state.clip is Some(_) || c.state.opacity != 1 {
    for i in x..<end {
      let j = ids[i] * (if g.table.solid_alpha { 1 } else { 4 })
      let t = match c.state.clip {
        None => c.state.opacity
        Some(mask) =>
          c.state.opacity *
          mask.bytes[y * b.width_px + i].to_int().to_double() /
          255
      }
      if t <= 0 {
        continue
      }
      let p = if j < 0 || colors[j] < 0 {
        exact(i.to_double() + 0.5, h)
      } else if g.table.solid_alpha {
        let rgb = colors[j]
        Pixel::{
          b: (rgb & 255).to_double(),
          g: ((rgb >> 8) & 255).to_double(),
          r: (rgb >> 16).to_double(),
          a: 255,
        }
      } else {
        Pixel::{
          b: colors[j].to_double() / 256,
          g: colors[j + 1].to_double() / 256,
          r: colors[j + 2].to_double() / 256,
          a: colors[j + 3].to_double() / 256,
        }
      }
      if p.a > 0 {
        first = first.min(i)
        last = i + 1
        b.blend(base + i * 4, p, t)
      }
    }
  } else if g.table.solid_alpha {
    first = x
    last = end
    for i in x..<end {
      let j = ids[i]
      let rgb = if j < 0 { -1 } else { colors[j] }
      let k = base + i * 4
      if rgb < 0 {
        b.write(k, exact(i.to_double() + 0.5, h))
      } else {
        bytes[k] = rgb.to_byte()
        bytes[k + 1] = (rgb >> 8).to_byte()
        bytes[k + 2] = (rgb >> 16).to_byte()
        bytes[k + 3] = 255
      }
    }
  } else {
    for i in x..<end {
      let j = ids[i] * 4
      let k = base + i * 4
      if j < 0 || colors[j] < 0 {
        let p = exact(i.to_double() + 0.5, h)
        if p.a > 0 {
          first = first.min(i)
          last = i + 1
          b.blend(k, p, 1)
        }
        continue
      }
      if colors[j + 3] == 0 {
        continue
      }
      first = first.min(i)
      last = i + 1
      let inv = 65280 - colors[j + 3]
      for z in 0..<4 {
        bytes[k + z] = ((
          colors[j + z] * 255 + bytes[k + z].to_int() * inv + 32640
        ) /
        65280).to_byte()
      }
    }
  }
  c.mark(first, y, last, y + 1)
}

///|
fn Gradient::draw(
  g : Gradient,
  c : Canvas,
  s : Shape,
  top : Int32,
  bottom : Int32,
) -> Unit {
  let b = c.bitmap
  let w = b.width_px
  let mut samples = 0
  let exact = (x, y) => {
    samples += 1
    (s.shade)(x, y)
  }
  let { lo, hi, coverage, .. } = c.raster
  let mut residual = s.residual
  for y in top..<bottom {
    let base = y * (w + 1)
    let mut x = lo[y]
    let limit = (hi[y] + 2).min(w + 1)
    let mut sum = 0.0
    let mut first = w
    let mut last = 0
    while x < limit {
      sum += coverage[base + x]
      coverage[base + x] = 0
      if x == w {
        break
      }
      let area = sum.abs().min(1)
      let start = x
      x += 1
      if area <= 1.0e-12 {
        continue
      }
      if area >= 1.0 - 1.0e-12 {
        while x < limit && x < w && coverage[base + x] == 0 {
          x += 1
        }
        g.span(c, start, x, y, exact)
        continue
      } else {
        let amount = area * 255 + residual
        let alpha = byte(amount).to_int().to_double()
        residual = amount - alpha
        let i = y * w + start
        let clip = match c.state.clip {
          None => 1.0
          Some(mask) => mask.bytes[i].to_int().to_double() / 255
        }
        let p = exact(start.to_double() + 0.5, y.to_double() + 0.5)
        if alpha * clip * c.state.opacity * p.a <= 0 {
          continue
        }
        b.blend(i * 4, p, alpha / 255 * clip * c.state.opacity)
      }
      first = first.min(start)
      last = x
    }
    c.mark(first, y, last, y + 1)
    lo[y] = NoRow
    hi[y] = -1
  }
  ignore(c.spend(samples * ExactUnits))
  s.residual = residual
}
