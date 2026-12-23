///|
pub(all) enum Cap {
  Butt
  Round
  Square
}

///|
pub(all) enum Join {
  Miter
  Round
  Bevel
}

///|
pub struct StrokeStyle {
  width : Double
  cap : Cap
  join : Join
  miter_limit : Double
  dash : Array[Double]
  dash_offset : Double
}

///|
pub fn StrokeStyle::new(
  width : Double,
  cap~ : Cap = Butt,
  join~ : Join = Miter,
  miter_limit~ : Double = 4,
  dash~ : Array[Double] = [],
  dash_offset~ : Double = 0,
) -> StrokeStyle {
  { width, cap, join, miter_limit, dash, dash_offset, }
}

///|
priv struct Segment {
  a : Point
  b : Point
  c : Point
  d : Point
  line : Bool
}

///|
priv struct Run {
  start : Point
  edges : Array[Segment]
  mut drawn : Bool
  mut closed : Bool
}

///|
fn straight(a : Point, d : Point) -> Segment {
  { a, b: d, c: a, d, line: true, }
}

///|
fn Run::push(run : Run, e : Segment) -> Unit {
  run.drawn = true
  if e.a.sub(e.d).norm() > 1.0e-9 {
    run.edges.push(e)
  }
}

///|
fn stroke_runs(p : Path, scale : Double) -> Array[Run] {
  let runs : Array[Run] = []
  let mut run : Run = {
    start: pt(0, 0),
    edges: [],
    drawn: false,
    closed: false,
  }
  let mut prev = run.start
  let mut generated = 0
  let tol = 0.15 / scale
  for cmd in p.commands {
    match cmd {
      Move(a) => {
        run = { start: a, edges: [], drawn: false, closed: false, }
        runs.push(run)
        prev = a
      }
      Line(d) => {
        run.push(straight(prev, d))
        prev = d
      }
      Curve(b, c, d) => {
        subdivide(
          (a, b, c, d) => {
            run.push({ a, b, c, d, line: false, })
            generated += 1
          },
          () => generated,
          prev,
          b,
          c,
          d,
          16 * tol * tol,
          0,
        )
        prev = d
      }
      Close => {
        run.push(straight(prev, run.start))
        run.closed = true
      }
    }
  }
  runs
}

///|
fn Segment::split(e : Segment, t : Double) -> (Segment, Segment) {
  let lerp = (p : Point, q : Point) => p.add(q.sub(p).mul(t))
  if e.line {
    let m = lerp(e.a, e.d)
    return (straight(e.a, m), straight(m, e.d))
  }
  let u = lerp(e.a, e.b)
  let v = lerp(e.b, e.c)
  let w = lerp(e.c, e.d)
  let l = lerp(u, v)
  let r = lerp(v, w)
  let m = lerp(l, r)
  (
    { a: e.a, b: u, c: l, d: m, line: false, },
    { a: m, b: r, c: w, d: e.d, line: false, },
  )
}

///|
fn Segment::length(e : Segment) -> Double {
  if e.line {
    return e.d.sub(e.a).norm()
  }
  // On each flattened cubic the mean of chord and control polygon
  // lengths cancels their leading arc-length errors.
  (
    e.d.sub(e.a).norm() +
    e.b.sub(e.a).norm() +
    e.c.sub(e.b).norm() +
    e.d.sub(e.c).norm()
  ) /
  2
}

///|
fn Segment::cut(e : Segment, at : Double, len : Double) -> (Segment, Segment) {
  if e.line {
    return e.split(at / len)
  }
  let mut lo = 0.0
  let mut hi = 1.0
  for _ in 0..<32 {
    let mid = (lo + hi) / 2
    if e.split(mid).0.length() < at {
      lo = mid
    } else {
      hi = mid
    }
  }
  e.split((lo + hi) / 2)
}

///|
fn dashed(c : Run, s : StrokeStyle, scale~ : Double = 1) -> Array[Run] {
  let d = s.dash
  let n = d.length()
  let mut period = 0.0
  for v in d {
    if !(v >= 0 && v <= 1.0e9) {
      return [c]
    }
    period += v
  }
  if period * scale < 0.25 || c.edges.is_empty() {
    return [c]
  }
  if n % 2 == 1 {
    period *= 2
  }
  let mut distance = 0.0
  for edge in c.edges {
    distance += edge.d.sub(edge.a).norm()
  }
  if distance / period * (if n % 2 == 1 { 2 * n } else { n }).to_double() >
    65536 {
    return [c]
  }
  let mut offset = safe(s.dash_offset)
  offset -= period * (offset / period).floor()
  let mut j = 0
  while offset > 0 && offset >= d[j % n] && j < 2 * n {
    offset -= d[j % n]
    j += 1
  }
  let mut left = d[j % n] - offset
  let result : Array[Run] = []
  let mut run : Run = {
    start: c.start,
    edges: [],
    drawn: false,
    closed: false,
  }
  let first = j % 2 == 0
  let mut steps = 0
  for edge in c.edges {
    let mut e = edge
    let mut dist = e.length()
    while dist > 0 {
      steps += 1
      if steps > 65536 {
        return [c]
      }
      let take = left.min(dist)
      let piece = if take == dist {
        e
      } else {
        let (l, r) = e.cut(take, dist)
        e = r
        l
      }
      if j % 2 == 0 {
        run.push(piece)
      }
      dist -= take
      left -= take
      if left <= 0 {
        if j % 2 == 0 && (!run.edges.is_empty() || !(s.cap is Butt)) {
          result.push(run)
        }
        run = { start: piece.d, edges: [], drawn: false, closed: false, }
        j += 1
        left = d[j % n]
      }
    }
  }
  if j % 2 == 0 && !run.edges.is_empty() {
    if first && c.closed {
      if result.is_empty() {
        return [c]
      }
      run.edges.append(result[0].edges)
      result[0] = run
    } else {
      result.push(run)
    }
  }
  result
}

///|
fn fan(
  out : Array[Point],
  center : Point,
  r : Point,
  angle : Double,
  scale : Double,
) -> Unit {
  let count = (angle.abs() * (r.norm() * scale * 16).sqrt())
    .ceil()
    .to_int()
    .clamp(min=1, max=256)
  for i in 1..<count {
    let t = angle * i.to_double() / count.to_double()
    out.push(center.add(r.mul(@math.cos(t))).add(r.left().mul(@math.sin(t))))
  }
}

///|
fn tangent(a : Point, b : Point, c : Point, d : Point) -> Point {
  let mut v = b.sub(a)
  if v.dot(v) < 1.0e-22 {
    v = c.sub(a)
  }
  if v.dot(v) < 1.0e-22 {
    v = d.sub(a)
  }
  v.mul(1.0 / v.norm())
}

///|
fn Segment::start_dir(e : Segment) -> Point {
  tangent(e.a, e.b, e.c, e.d)
}

///|
fn Segment::end_dir(e : Segment) -> Point {
  tangent(e.d, e.c, e.b, e.a).mul(-1)
}

///|
/// The offset outline around `p` as the direction turns from `u` to `w` within one curve.
fn round_turn(
  out : Array[Point],
  p : Point,
  u : Point,
  w : Point,
  r : Double,
  scale : Double,
) -> Unit {
  if u.cross(w) > 0 {
    out.push(p)
  } else {
    // Coarser than a cap, within 1/32 pixel: a tight curve has many of these, and a pixel row with
    // more than `SparseLimit` edges is resolved less exactly.
    let angle = @math.acos(u.dot(w).clamp(min=-1, max=1))
    fan(out, p, u.left().mul(r), -angle, scale / 4)
  }
  out.push(p.add(w.left().mul(r)))
}

///|
/// Pieces of a curve are flat enough for the curve itself, not for its offset: within one the
/// direction can turn far, where the curve is tighter than the stroke is wide. Such a piece is
/// drawn as its chord with a round turn at each end; the others need nothing here.
fn bend(
  out : Array[Point],
  e : Segment,
  reverse : Bool,
  r : Double,
  scale : Double,
) -> Unit {
  if e.line {
    return
  }
  let (a, d, u, w) = if reverse {
    (e.d, e.a, e.end_dir().mul(-1), e.start_dir().mul(-1))
  } else {
    (e.a, e.d, e.start_dir(), e.end_dir())
  }
  let chord = d.sub(a)
  let c = chord.mul(1.0 / chord.norm())
  if r * (1.0 - u.dot(c).min(w.dot(c))) * scale <= 0.15 &&
    chord.add(w.left().sub(u.left()).mul(r)).dot(c) > 0 {
    return
  }
  round_turn(out, a, u, c, r, scale)
  out.push(d.add(c.left().mul(r)))
  round_turn(out, d, c, w, r, scale)
}

///|
fn side(
  out : Array[Point],
  run : Run,
  reverse : Bool,
  s : StrokeStyle,
  scale : Double,
  flush? : (Array[Point]) -> Unit,
) -> Unit {
  let v = run.edges
  let n = v.length()
  let closed = run.closed
  let r = s.width / 2
  for i in 0..<(if closed { n } else { n + 1 }) {
    if out.length() >= 4096 && flush is Some(emit) {
      emit(out)
    }
    let j = if reverse { n - i } else { i }
    let prev = v[(j + n - 1) % n]
    let next = v[j % n]
    let p = if j == n { prev.d } else { next.a }
    if i > 0 {
      bend(out, if reverse { next } else { prev }, reverse, r, scale)
    }
    if !closed && i == 0 {
      let d = if reverse { prev.end_dir().mul(-1) } else { next.start_dir() }
      out.push(
        p.add(d.left().mul(r)).sub(d.mul(if s.cap is Square { r } else { 0 })),
      )
    } else if !closed && i == n {
      let d = if reverse { next.start_dir().mul(-1) } else { prev.end_dir() }
      let normal = d.left().mul(r)
      out.push(p.add(normal).add(d.mul(if s.cap is Square { r } else { 0 })))
      if s.cap is Round {
        fan(out, p, normal, -Pi, scale)
      }
    } else {
      let a = if reverse { next.start_dir().mul(-1) } else { prev.end_dir() }
      let b = if reverse { prev.end_dir().mul(-1) } else { next.start_dir() }
      if a.dot(b) > 0.999999999999 {
        out.push(p.add(a.left().mul(r)))
        continue
      }
      let u = a.left().mul(r)
      let w = b.left().mul(r)
      let k = 1.0 + a.dot(b)
      let m = u.add(w).mul(1.0 / k.max(0.0000001))
      // An inner corner may shorten each side by half at most, since the corner at its other end does
      // too. Past that the outline turns back on itself and cancels paint; through `p` it never does.
      if k > 0.0000001 &&
        (
          (
            a.cross(b) > 0 &&
            s.width * a.cross(b) / k <=
            prev.a.sub(p).norm().min(next.d.sub(p).norm())
          ) ||
          (a.cross(b) <= 0 && s.join is Miter && m.norm() <= s.miter_limit * r)
        ) {
        out.push(p.add(m))
      } else {
        out.push(p.add(u))
        if s.join is Round && a.cross(b) <= 0 {
          fan(out, p, u, -@math.acos(a.dot(b).clamp(min=-1, max=1)), scale)
        } else if a.cross(b) > 0 {
          out.push(p)
        }
        out.push(p.add(w))
      }
    }
  }
  if closed {
    bend(out, if reverse { v[0] } else { v[n - 1] }, reverse, r, scale)
  }
}

///|
pub fn Canvas::stroke(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : StrokeStyle,
) -> Unit {
  c.stroke_impl(p, paint, style, None)
}

///|
priv struct Outline {
  path : Path
  style : Map[String, String]
  matrix : Affine
  width : Int32
  height : Int32
  cells : Array[(Int32, Double)]
  ranges : Array[(Int32, Int32, Int32)]
}

///|
fn Outline::capture(o : Outline, c : Canvas) -> Unit {
  for y in 0..<o.height {
    let l = c.lo[y]
    let h = c.hi[y]
    if l > h {
      continue
    }
    o.ranges.push((y, l, h))
    for x in l..<(h + 2).min(o.width + 1) {
      let i = y * (o.width + 1) + x
      if c.coverage[i] != 0 {
        if o.cells.length() >= 2048 {
          return
        }
        o.cells.push((i, c.coverage[i]))
      }
    }
  }
  if c.outlines.length() >= 8 {
    ignore(c.outlines.remove(0))
  }
  c.outlines.push(o)
}

///|
fn Canvas::stroke_svg(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : Map[String, String],
) -> Unit {
  // Parsed SVG paths are immutable. Keep only sparse coverage deltas, before
  // clipping and paint, so repeated icons can change color and opacity.
  let m = c.state.matrix
  let width = c.bitmap.width_px
  let height = c.bitmap.height_px
  for entry in c.outlines {
    let t = entry.matrix
    if physical_equal(entry.path, p) &&
      entry.width == width &&
      entry.height == height &&
      t.a == m.a &&
      t.b == m.b &&
      t.c == m.c &&
      t.d == m.d &&
      t.e == m.e &&
      t.f == m.f &&
      entry.style == style {
      for (i, v) in entry.cells {
        c.coverage[i] = v
      }
      for (y, l, h) in entry.ranges {
        c.lo[y] = l
        c.hi[y] = h
      }
      c.shade_rows(shader(paint, m), None, Some(paint), None)
      return
    }
  }
  let record = if p.commands.length() <= 64 && height <= 2048 {
    Some(Outline::{
      path: p,
      style,
      matrix: m,
      width,
      height,
      cells: [],
      ranges: [],
    })
  } else {
    None
  }
  c.stroke_impl(p, paint, stroke_style(style), record)
}

///|
fn Canvas::stroke_impl(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : StrokeStyle,
  record : Outline?,
) -> Unit {
  let width = safe(style.width)
  if width <= 0 {
    return
  }
  let s = { ..style, width, }
  let scale = c.state.matrix.size()
  let sweep = Sweep::new(c)
  for contour in stroke_runs(p, scale) {
    if !c.spend(32 * contour.edges.length()) {
      break
    }
    if !contour.drawn {
      continue
    }
    for run in dashed(contour, s, scale~) {
      if !c.spend(64 + run.edges.length() * 16) {
        break
      }
      let points : Array[Point] = []
      if run.edges.is_empty() {
        let r = width / 2
        match s.cap {
          Butt => continue
          Round => {
            let v = pt(r, 0)
            points.push(run.start.add(v))
            fan(points, run.start, v, -2 * Pi, scale)
          }
          Square =>
            for v in [pt(-r, -r), pt(-r, r), pt(r, r), pt(r, -r)] {
              points.push(run.start.add(v))
            }
        }
        sweep.add(c, points)
        continue
      }
      let mut first : Point? = None
      let emit = fn(chunk : Array[Point]) {
        if first is None {
          first = Some(chunk[0])
        }
        sweep.add(c, chunk, from=chunk[0])
        let last = chunk[chunk.length() - 1]
        chunk.clear()
        chunk.push(last)
      }
      for reverse in [false, true] {
        side(points, run, reverse, s, scale, flush=emit)
        if run.closed || reverse {
          if first is Some(start) {
            points.push(start)
            sweep.add(c, points, from=points[0])
          } else {
            sweep.add(c, points)
          }
          points.clear()
          first = None
        }
      }
    }
  }
  c.raster(
    [],
    NonZero,
    shader(paint, c.state.matrix),
    None,
    sweep~,
    paint~,
    record?,
  )
}
