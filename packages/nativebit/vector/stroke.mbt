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
  c.add_stroke(p, style)
  let shape = c.shape(NonZero, shader(paint, c.state.matrix), paint~)
  c.draw_rows(shape, shape.top, shape.bottom)
}

///|
priv struct Outline {
  path : Path
  style : StrokeStyle
  matrix : Affine
  width : Int32
  height : Int32
  cells : Array[(Int32, Double)]
  ranges : Array[(Int32, Int32, Int32)]
}

///|
fn StrokeStyle::same(s : StrokeStyle, t : StrokeStyle) -> Bool {
  s.width == t.width &&
  s.miter_limit == t.miter_limit &&
  s.dash_offset == t.dash_offset &&
  s.dash == t.dash &&
  (s.cap, t.cap) is ((Butt, Butt) | (Round, Round) | (Square, Square)) &&
  (s.join, t.join) is ((Miter, Miter) | (Round, Round) | (Bevel, Bevel))
}

///|
fn Affine::same(m : Affine, t : Affine) -> Bool {
  t.a == m.a &&
  t.b == m.b &&
  t.c == m.c &&
  t.d == m.d &&
  t.e == m.e &&
  t.f == m.f
}

///|
/// Keep the finished rows `top` to `bottom`, unless they have too many cells.
fn Outline::capture(
  o : Outline,
  c : Canvas,
  top : Int32,
  bottom : Int32,
) -> Unit {
  let { lo, hi, coverage, .. } = c.raster
  for y in top..<bottom {
    let l = lo[y]
    let h = hi[y]
    if l > h {
      continue
    }
    o.ranges.push((y, l, h))
    for x in l..<(h + 2).min(o.width + 1) {
      let i = y * (o.width + 1) + x
      if coverage[i] != 0 {
        if o.cells.length() >= 2048 {
          return
        }
        o.cells.push((i, coverage[i]))
      }
    }
  }
  if c.outlines.length() >= 8 {
    ignore(c.outlines.remove(0))
  }
  c.outlines.push(o)
}

///|
/// The stroke of a parsed path. Such paths never change, so the sparse coverage of small ones is
/// kept, before clip and paint: a repeated icon can change its color and opacity.
fn Canvas::stroke_shape(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : StrokeStyle,
) -> Shape {
  let m = c.state.matrix
  let width = c.bitmap.width_px
  let height = c.bitmap.height_px
  let shade = shader(paint, m)
  for entry in c.outlines {
    if physical_equal(entry.path, p) &&
      entry.width == width &&
      entry.height == height &&
      entry.matrix.same(m) &&
      entry.style.same(style) {
      c.ready()
      let { lo, hi, coverage, .. } = c.raster
      for cell in entry.cells {
        coverage[cell.0] = cell.1
      }
      for range in entry.ranges {
        let (y, l, h) = range
        lo[y] = l
        hi[y] = h
      }
      if entry.ranges is [first, .., last] {
        c.raster.touch(first.0, last.0 + 1)
      } else if entry.ranges is [only] {
        c.raster.touch(only.0, only.0 + 1)
      }
      return c.shape(NonZero, shade, paint~, finished=true)
    }
  }
  c.add_stroke(p, style)
  if p.commands.length() > 64 || height > 2048 {
    return c.shape(NonZero, shade, paint~)
  }
  let shape = c.shape(NonZero, shade, paint~, finished=true)
  c.finish_rows(NonZero, shape.top, shape.bottom)
  if c.spend(0) {
    let entry : Outline = {
      path: p,
      style,
      matrix: m,
      width,
      height,
      cells: [],
      ranges: [],
    }
    entry.capture(c, shape.top, shape.bottom)
  }
  shape
}

///|
fn Canvas::add_stroke(c : Canvas, p : Path, style : StrokeStyle) -> Unit {
  let width = safe(style.width)
  if width <= 0 {
    return
  }
  let s = { ..style, width, }
  let scale = c.state.matrix.size()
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
        c.add_edges(points)
        continue
      }
      let mut first : Point? = None
      let emit = fn(chunk : Array[Point]) {
        if first is None {
          first = Some(chunk[0])
        }
        c.add_edges(chunk, from=chunk[0])
        let last = chunk[chunk.length() - 1]
        chunk.clear()
        chunk.push(last)
      }
      for reverse in [false, true] {
        side(points, run, reverse, s, scale, flush=emit)
        if run.closed || reverse {
          if first is Some(start) {
            points.push(start)
            c.add_edges(points, from=points[0])
          } else {
            c.add_edges(points)
          }
          points.clear()
          first = None
        }
      }
    }
  }
}
