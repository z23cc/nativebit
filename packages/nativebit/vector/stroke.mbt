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
pub(all) struct StrokeStyle {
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
  mut closed : Bool
}

///|
fn straight(a : Point, d : Point) -> Segment {
  { a, b: d, c: a, d, line: true, }
}

///|
fn Run::push(run : Run, e : Segment) -> Unit {
  if e.a.sub(e.d).norm() > 1.0e-9 {
    run.edges.push(e)
  }
}

///|
fn stroke_runs(p : Path, scale : Double) -> Array[Run] {
  let runs : Array[Run] = []
  let mut run : Run = { start: pt(0, 0), edges: [], closed: false, }
  let mut prev = run.start
  let mut budget = 262144
  let tol = 0.15 / scale
  for cmd in p.commands {
    if budget <= 0 {
      break
    }
    match cmd {
      Move(a) => {
        run = { start: a, edges: [], closed: false, }
        runs.push(run)
        prev = a
      }
      Line(d) => {
        run.push(straight(prev, d))
        prev = d
        budget -= 1
      }
      Curve(b, c, d) => {
        subdivide(
          (a, b, c, d) => {
            run.push({ a, b, c, d, line: false, })
            budget -= 1
          },
          () => run.edges.length(),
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
fn dashed(c : Run, s : StrokeStyle) -> Array[Run] {
  let d = s.dash
  let n = d.length()
  let mut period = 0.0
  for v in d {
    if !(v >= 0 && v <= 1.0e9) {
      return [c]
    }
    period += v
  }
  if period < 0.000001 || c.edges.is_empty() {
    return [c]
  }
  if n % 2 == 1 {
    period *= 2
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
  let mut run : Run = { start: c.start, edges: [], closed: false, }
  let first = j % 2 == 0
  let mut steps = 0
  for edge in c.edges {
    let mut e = edge
    let mut dist = e.length()
    while dist > 0 {
      steps += 1
      if steps > 65536 {
        return result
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
        if j % 2 == 0 {
          result.push(run)
        }
        run = { start: piece.d, edges: [], closed: false, }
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
    .clamp(min=4, max=256)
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
fn side(
  out : Array[Point],
  run : Run,
  reverse : Bool,
  s : StrokeStyle,
  scale : Double,
) -> Unit {
  let v = run.edges
  let n = v.length()
  let closed = run.closed
  let r = s.width / 2
  for i in 0..<(if closed { n } else { n + 1 }) {
    if out.length() > 262144 {
      return
    }
    let j = if reverse { n - i } else { i }
    let prev = v[(j + n - 1) % n]
    let next = v[j % n]
    let p = if j == n { prev.d } else { next.a }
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
      if k > 0.0000001 &&
        (
          (
            a.cross(b) > 0 &&
            m.norm() <= r + prev.a.sub(p).norm().min(next.d.sub(p).norm())
          ) ||
          (s.join is Miter && m.norm() <= s.miter_limit * r)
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
}

///|
pub fn Canvas::stroke(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : StrokeStyle,
) -> Unit {
  let width = safe(style.width)
  if width <= 0 {
    return
  }
  let s = { ..style, width, }
  let scale = c.state.matrix.size()
  let paths : Array[Contour] = []
  let mut budget = 262144
  let mut direct = true
  for contour in stroke_runs(p, scale) {
    for run in dashed(contour, s) {
      if budget <= 0 {
        return
      }
      let mut increasing = true
      let mut decreasing = true
      for e in run.edges {
        increasing = increasing && e.d.x > e.a.x
        decreasing = decreasing && e.d.x < e.a.x
      }
      direct = direct && (increasing || decreasing)
      let points : Array[Point] = []
      if run.edges.is_empty() {
        if s.cap is Round {
          let r = pt(width / 2, 0)
          points.push(run.start.add(r))
          fan(points, run.start, r, -2 * Pi, scale)
          budget -= points.length()
        }
      } else {
        side(points, run, false, s, scale)
        if run.closed {
          paths.push({ points, closed: true, })
        }
        let other = if run.closed { [] } else { points }
        side(other, run, true, s, scale)
        budget -= other.length() +
          (if run.closed { points.length() } else { 0 })
        paths.push({ points: other, closed: true, })
        continue
      }
      paths.push({ points, closed: true, })
    }
  }
  c.raster(
    paths,
    NonZero,
    shader(paint, c.state.matrix),
    None,
    outline=direct,
    paint~,
  )
}
