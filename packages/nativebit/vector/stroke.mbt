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
/// The contours of a path as segments, in steps of a limited size.
priv struct RunReader {
  path : Path
  /// Moves every point first, for a stroke that is drawn in another space than its path.
  place : Affine?
  tolerance : Double
  mut at : Int32
  mut run : Run?
  mut prev : Point
  mut generated : Int32
  /// What the last step cost.
  mut cost : Int32
}

///|
fn RunReader::new(path : Path, scale : Double, place? : Affine) -> RunReader {
  {
    path,
    place,
    tolerance: 0.15 / scale,
    at: 0,
    run: None,
    prev: pt(0, 0),
    generated: 0,
    cost: 0,
  }
}

///|
fn RunReader::is_done(r : RunReader) -> Bool {
  r.at >= r.path.commands.length() && r.run is None
}

///|
/// The next contour, or none when that takes another step.
fn RunReader::next(r : RunReader) -> Run? {
  let list = r.path.commands
  let end = list.length().min(r.at + Piece)
  let (at, generated) = (r.at, r.generated)
  let limit = generated + Piece
  let map = (p : Point) => if r.place is Some(m) { m.map(p) } else { p }
  while r.at < end && r.generated < limit {
    let cmd = list[r.at]
    if cmd is Move(a) {
      if r.run is Some(_) {
        break
      }
      r.prev = map(a)
      r.run = Some({ start: r.prev, edges: [], drawn: false, closed: false, })
      r.at += 1
      continue
    }
    guard r.run is Some(run) else { break }
    match cmd {
      Line(d) => {
        let d = map(d)
        run.push(straight(r.prev, d))
        r.prev = d
      }
      Curve(b, c, d) => {
        let d = map(d)
        subdivide(
          (a, b, c, d) => {
            run.push({ a, b, c, d, line: false, })
            r.generated += 1
          },
          () => r.generated,
          r.prev,
          map(b),
          map(c),
          d,
          16 * r.tolerance * r.tolerance,
          0,
        )
        r.prev = d
      }
      _ => {
        run.push(straight(r.prev, run.start))
        run.closed = true
      }
    }
    r.at += 1
  }
  r.cost = 32 + 32 * (r.at - at) + 48 * (r.generated - generated)
  if r.at >= list.length() || list[r.at] is Move(_) {
    let run = r.run
    r.run = None
    run
  } else {
    None
  }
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
/// Cuts one contour into its dashes, in steps of a limited size.
priv struct Dasher {
  source : Run
  style : StrokeStyle
  result : Array[Run]
  /// Whether the contour starts inside of a dash.
  first : Bool
  mut run : Run
  /// The number of the dash or gap, and what is left of it.
  mut j : Int32
  mut left : Double
  /// The number of the segment, and what is left of it.
  mut at : Int32
  mut rest : (Segment, Double)?
}

///|
/// None when the contour stays whole.
fn Dasher::new(c : Run, s : StrokeStyle, scale : Double) -> Dasher? {
  let d = s.dash
  let n = d.length()
  let mut period = 0.0
  for v in d {
    if !(v >= 0 && v <= 1.0e9) {
      return None
    }
    period += v
  }
  if period * scale < 0.25 || c.edges.is_empty() || c.edges.length() > 65536 {
    return None
  }
  if n % 2 == 1 {
    period *= 2
  }
  let mut distance = 0.0
  for edge in c.edges {
    distance += edge.d.sub(edge.a).norm()
  }
  if distance / period * (if n % 2 == 1 { 2 * n } else { n }).to_double() +
    c.edges.length().to_double() >
    65536 {
    return None
  }
  let mut offset = safe(s.dash_offset)
  offset -= period * (offset / period).floor()
  let mut j = 0
  while offset > 0 && offset >= d[j % n] && j < 2 * n {
    offset -= d[j % n]
    j += 1
  }
  Some({
    source: c,
    style: s,
    result: [],
    first: j % 2 == 0,
    run: { start: c.start, edges: [], drawn: false, closed: false, },
    j,
    left: d[j % n] - offset,
    at: 0,
    rest: None,
  })
}

///|
/// The dashes, or none when that takes another step.
fn Dasher::next(t : Dasher) -> Array[Run]? {
  let { source: c, style: s, result, .. } = t
  let d = s.dash
  let n = d.length()
  for _ in 0..<(Piece / 4) {
    let (e, dist) = match t.rest {
      Some(rest) => rest
      None => {
        if t.at >= c.edges.length() {
          return Some(t.finish())
        }
        let e = c.edges[t.at]
        t.at += 1
        (e, e.length())
      }
    }
    if dist <= 0 {
      t.rest = None
      continue
    }
    let take = t.left.min(dist)
    let (piece, rest) = if take == dist {
      (e, None)
    } else {
      let (l, r) = e.cut(take, dist)
      (l, Some((r, dist - take)))
    }
    t.rest = rest
    if t.j % 2 == 0 {
      t.run.push(piece)
    }
    t.left -= take
    if t.left <= 0 {
      if t.j % 2 == 0 && (!t.run.edges.is_empty() || !(s.cap is Butt)) {
        result.push(t.run)
      }
      t.run = { start: piece.d, edges: [], drawn: false, closed: false, }
      t.j += 1
      t.left = d[t.j % n]
    }
  }
  None
}

///|
fn Dasher::finish(t : Dasher) -> Array[Run] {
  let { source: c, result, run, .. } = t
  if t.j % 2 == 0 && !run.edges.is_empty() {
    if t.first && c.closed {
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
/// One side of an outline from joint `from` on. The answer is where to go on when `out` holds
/// `most` points before the end.
fn side(
  out : Array[Point],
  run : Run,
  reverse : Bool,
  s : StrokeStyle,
  scale : Double,
  from : Int32,
  most : Int32,
) -> Int32? {
  let v = run.edges
  let n = v.length()
  let closed = run.closed
  let r = s.width / 2
  for i in from..<(if closed { n } else { n + 1 }) {
    if out.length() >= most {
      return Some(i)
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
  None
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
  ignore(c.draw_rows(shape, shape.top, shape.bottom))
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
  shade : (Double, Double) -> Pixel,
  style : StrokeStyle,
  paint? : Paint,
) -> Shape {
  let m = c.state.matrix
  let width = c.bitmap.width_px
  let height = c.bitmap.height_px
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
      return c.shape(NonZero, shade, paint?, finished=true)
    }
  }
  c.add_stroke(p, style)
  if height > 2048 {
    return c.shape(NonZero, shade, paint?)
  }
  let shape = c.shape(NonZero, shade, paint?, finished=true)
  let mut row = shape.top
  while row < shape.bottom {
    row = c.finish_rows(NonZero, row, shape.bottom)
  }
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
  let t = Trace::stroke(c.state.matrix.size(), p, style)
  while t.next(c) {

  }
}

///|
/// Turns a path into edges, in steps of a limited size.
priv struct Trace {
  source : Source
  /// The edges to `points` from number `at` on are not added yet.
  mut points : Array[Point]
  mut from : Point?
  mut at : Int32
}

///|
priv enum Source {
  Fill(Flattener)
  Stroke(Stroker)
}

///|
priv struct Stroker {
  style : StrokeStyle
  scale : Double
  reader : RunReader
  mut dasher : Dasher?
  /// Runs from number `at` on are not outlined yet.
  mut runs : Array[Run]
  mut at : Int32
  /// The run in work, its side and the joint on that. The ends of a side in several parts.
  mut reverse : Bool
  mut joint : Int32
  mut last : Point?
  mut first : Point?
}

///|
fn Trace::fill(c : Canvas, p : Path) -> Trace {
  {
    source: Fill(p.flattener(0.15 / c.state.matrix.size())),
    points: [],
    from: None,
    at: 0,
  }
}

///|
/// `place` moves the path first.
fn Trace::stroke(
  scale : Double,
  p : Path,
  style : StrokeStyle,
  place? : Affine,
) -> Trace {
  let style = { ..style, width: safe(style.width), }
  let reader = RunReader::new(
    if style.width > 0 {
      p
    } else {
      Path::new()
    },
    scale,
    place?,
  )
  {
    source: Stroke({
      style,
      scale,
      reader,
      dasher: None,
      runs: [],
      at: 0,
      reverse: false,
      joint: 0,
      last: None,
      first: None,
    }),
    points: [],
    from: None,
    at: 0,
  }
}

///|
/// Do one step. False means that all edges are there.
fn Trace::next(t : Trace, c : Canvas) -> Bool {
  if t.at < t.points.length() {
    t.at = c.add_edges(t.points, from?=t.from, start=t.at)
    return true
  }
  t.points = []
  t.from = None
  t.at = 0
  match t.source {
    Fill(f) => {
      if f.is_done() {
        return false
      }
      if f.next() is Some(contour) {
        t.points = contour.points
      }
      c.spend(f.cost)
    }
    Stroke(s) => s.next(t) is Some(cost) && c.spend(cost)
  }
}

///|
fn Stroker::next(s : Stroker, t : Trace) -> Int32? {
  let { style, scale, .. } = s
  if s.at < s.runs.length() {
    s.outline(t)
    return Some(16 * t.points.length() + 32)
  }
  if s.dasher is Some(d) {
    if d.next() is Some(runs) {
      s.dasher = None
      s.runs = runs
      s.at = 0
    }
    // A cut goes back and forth to find its place.
    return Some(32 * Piece)
  }
  if s.reader.is_done() {
    return None
  }
  guard s.reader.next() is Some(run) else { return Some(s.reader.cost) }
  if run.drawn {
    s.dasher = Dasher::new(run, style, scale)
    s.runs = if s.dasher is None { [run] } else { [] }
    s.at = 0
  }
  Some(s.reader.cost)
}

///|
/// The next part of the outline of a run.
fn Stroker::outline(s : Stroker, t : Trace) -> Unit {
  let { style, scale, .. } = s
  let run = s.runs[s.at]
  let points : Array[Point] = []
  if run.edges.is_empty() {
    s.at += 1
    let r = style.width / 2
    match style.cap {
      Butt => ()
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
    t.points = points
    return
  }
  if s.last is Some(p) {
    points.push(p)
  }
  for ;; {
    if side(points, run, s.reverse, style, scale, s.joint, 4 * Piece)
      is Some(joint) {
      s.joint = joint
      s.last = points.last()
      if s.first is None {
        s.first = Some(points[0])
      }
      t.from = Some(points[0])
      break
    }
    s.joint = 0
    let whole = run.closed || s.reverse
    if s.reverse {
      s.at += 1
    }
    s.reverse = !s.reverse
    if whole {
      if s.first is Some(start) {
        points.push(start)
        t.from = Some(points[0])
      }
      s.first = None
      s.last = None
      break
    }
  }
  t.points = points
}

///|
/// Hit-test the same nonzero outline as a stroke in path coordinates at scale 1.
pub fn Path::contains_stroke(
  p : Path,
  x : Double,
  y : Double,
  style : StrokeStyle,
) -> Bool {
  guard x.is_finite() && y.is_finite() else { return false }
  let t = Trace::stroke(1, p, style)
  guard t.source is Stroke(s) else { return false }
  let mut w = 0
  while s.next(t) is Some(_) {
    if !t.points.is_empty() {
      w += crossings(t.points, t.from, x, y)
      t.points = []
      t.from = None
    }
  }
  w != 0
}
