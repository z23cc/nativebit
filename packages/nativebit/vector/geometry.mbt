///|
const Pi : Double = 3.141592653589793

///|
fn safe(x : Double) -> Double {
  if x.is_nan() {
    0.0
  } else {
    x.clamp(min=-1.0e9, max=1.0e9)
  }
}

///|
fn unit(x : Double) -> Double {
  safe(x).clamp(min=0.0, max=1.0)
}

///|
pub(all) struct Point {
  x : Double
  y : Double
}

///|
fn pt(x : Double, y : Double) -> Point {
  { x: safe(x), y: safe(y), }
}

///|
fn Point::add(p : Point, q : Point) -> Point {
  { x: p.x + q.x, y: p.y + q.y, }
}

///|
fn Point::sub(p : Point, q : Point) -> Point {
  { x: p.x - q.x, y: p.y - q.y, }
}

///|
fn Point::mul(p : Point, k : Double) -> Point {
  { x: p.x * k, y: p.y * k, }
}

///|
fn Point::dot(p : Point, q : Point) -> Double {
  p.x * q.x + p.y * q.y
}

///|
fn Point::cross(p : Point, q : Point) -> Double {
  p.x * q.y - p.y * q.x
}

///|
fn Point::norm(p : Point) -> Double {
  p.dot(p).sqrt()
}

///|
fn Point::left(p : Point) -> Point {
  { x: -p.y, y: p.x, }
}

///|
pub(all) struct VectorRect {
  x : Double
  y : Double
  w : Double
  h : Double
}

///|
pub(all) struct Affine {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
pub fn Affine::identity() -> Affine {
  { a: 1, b: 0, c: 0, d: 1, e: 0, f: 0, }
}

///|
pub fn Affine::translate(x : Double, y : Double) -> Affine {
  { ..Affine::identity(), e: x, f: y, }
}

///|
pub fn Affine::scale(x : Double, y : Double) -> Affine {
  { ..Affine::identity(), a: x, d: y, }
}

///|
pub fn Affine::rotate(r : Double) -> Affine {
  let a = @math.cos(r)
  let b = @math.sin(r)
  { a, b, c: -b, d: a, e: 0, f: 0, }
}

///|
pub fn Affine::skew(x : Double, y : Double) -> Affine {
  { ..Affine::identity(), b: @math.tan(y), c: @math.tan(x), }
}

///|
pub fn Affine::multiply(m : Affine, n : Affine) -> Affine {
  {
    a: m.a * n.a + m.c * n.b,
    b: m.b * n.a + m.d * n.b,
    c: m.a * n.c + m.c * n.d,
    d: m.b * n.c + m.d * n.d,
    e: m.a * n.e + m.c * n.f + m.e,
    f: m.b * n.e + m.d * n.f + m.f,
  }
}

///|
pub fn Affine::invert(m : Affine) -> Affine? {
  let k = m.a * m.d - m.b * m.c
  if !(k.abs() > 0.0) {
    None
  } else {
    Some({
      a: m.d / k,
      b: -m.b / k,
      c: -m.c / k,
      d: m.a / k,
      e: (m.c * m.f - m.d * m.e) / k,
      f: (m.b * m.e - m.a * m.f) / k,
    })
  }
}

///|
pub fn Affine::apply(m : Affine, x : Double, y : Double) -> Point {
  pt(m.a * x + m.c * y + m.e, m.b * x + m.d * y + m.f)
}

///|
fn Affine::map(m : Affine, p : Point) -> Point {
  m.apply(p.x, p.y)
}

///|
fn Affine::size(m : Affine) -> Double {
  safe((m.a * m.a + m.b * m.b + m.c * m.c + m.d * m.d).sqrt()).max(0.001)
}

///|
pub(all) enum FillRule {
  NonZero
  EvenOdd
}

///|
priv enum Cmd {
  Move(Point)
  Line(Point)
  Curve(Point, Point, Point)
  Close
}

///|
struct Path {
  commands : Array[Cmd]
  mut current : Point
  mut start : Point
}

///|
pub fn Path::new() -> Path {
  { commands: [], current: pt(0, 0), start: pt(0, 0), }
}

///|
pub fn Path::move_to(p : Path, x : Double, y : Double) -> Unit {
  p.current = pt(x, y)
  p.start = p.current
  p.commands.push(Move(p.current))
}

///|
fn Path::ensure(p : Path) -> Unit {
  if p.commands.last() is None || p.commands.last() is Some(Close) {
    p.move_to(p.current.x, p.current.y)
  }
}

///|
pub fn Path::line_to(p : Path, x : Double, y : Double) -> Unit {
  p.ensure()
  p.current = pt(x, y)
  p.commands.push(Line(p.current))
}

///|
pub fn Path::cubic_to(
  p : Path,
  a : Double,
  b : Double,
  c : Double,
  d : Double,
  x : Double,
  y : Double,
) -> Unit {
  p.ensure()
  p.current = pt(x, y)
  p.commands.push(Curve(pt(a, b), pt(c, d), p.current))
}

///|
pub fn Path::quad_to(
  p : Path,
  a : Double,
  b : Double,
  x : Double,
  y : Double,
) -> Unit {
  let q = pt(a, b).mul(2)
  let u = p.current.add(q).mul(1.0 / 3)
  let v = pt(x, y).add(q).mul(1.0 / 3)
  p.cubic_to(u.x, u.y, v.x, v.y, x, y)
}

///|
pub fn Path::close(p : Path) -> Unit {
  if !p.commands.is_empty() && !(p.commands.last() is Some(Close)) {
    p.commands.push(Close)
    p.current = p.start
  }
}

///|
fn Path::sweep(
  p : Path,
  o : Point,
  rx : Double,
  ry : Double,
  r : Double,
  t : Double,
  delta : Double,
) -> Unit {
  let m = Affine::translate(o.x, o.y)
    .multiply(Affine::rotate(r))
    .multiply(Affine::scale(rx, ry))
  let n = (safe(delta).abs() / (Pi / 2)).ceil().to_int().clamp(min=1, max=4)
  let h = delta / n.to_double()
  let k = 4.0 / 3 * @math.tan(h / 4)
  for i in 0..<n {
    let a = t + h * i.to_double()
    let b = a + h
    let u = m.apply(
      @math.cos(a) - k * @math.sin(a),
      @math.sin(a) + k * @math.cos(a),
    )
    let v = m.apply(
      @math.cos(b) + k * @math.sin(b),
      @math.sin(b) - k * @math.cos(b),
    )
    let w = m.apply(@math.cos(b), @math.sin(b))
    p.cubic_to(u.x, u.y, v.x, v.y, w.x, w.y)
  }
}

///|
pub fn Path::arc(
  p : Path,
  x : Double,
  y : Double,
  r : Double,
  start : Double,
  end : Double,
) -> Unit {
  let a = x + r * @math.cos(start)
  let b = y + r * @math.sin(start)
  if p.commands.is_empty() {
    p.move_to(a, b)
  } else {
    p.line_to(a, b)
  }
  p.sweep(
    pt(x, y),
    r,
    r,
    0,
    start,
    safe(end - start).clamp(min=-2 * Pi, max=2 * Pi),
  )
}

///|
pub fn Path::arc_to(
  p : Path,
  rx : Double,
  ry : Double,
  rotation : Double,
  large : Bool,
  sweep : Bool,
  x : Double,
  y : Double,
) -> Unit {
  let end = pt(x, y)
  let diff = p.current.sub(end)
  if diff.norm() == 0 {
    return
  }
  if !(rx.abs() > 1.0e-10 && ry.abs() > 1.0e-10) {
    p.line_to(x, y)
    return
  }
  let d = Affine::rotate(-rotation).map(diff.mul(0.5))
  let v = pt(d.x / rx.abs(), d.y / ry.abs())
  let scale = v.norm().max(1)
  let u = v.mul(1 / scale)
  let c = u
    .left()
    .mul(
      (1.0 / u.dot(u) - 1).max(0).sqrt() *
      (if large == sweep { 1.0 } else { -1.0 }),
    )
  let a = u.sub(c)
  let b = u.mul(-1).sub(c)
  let delta = @math.atan2(a.cross(b), a.dot(b))
  let h = rx.abs() * scale
  let k = ry.abs() * scale
  let center = p.current
    .add(end)
    .mul(0.5)
    .add(Affine::rotate(rotation).apply(c.x * h, c.y * k))
  p.sweep(
    center,
    h,
    k,
    rotation,
    @math.atan2(a.y, a.x),
    if sweep && delta < 0 {
      delta + 2 * Pi
    } else if !sweep && delta > 0 {
      delta - 2 * Pi
    } else {
      delta
    },
  )
  if p.commands.last() is Some(Curve(a, b, _)) {
    p.commands[p.commands.length() - 1] = Curve(a, b, end)
    p.current = end
  }
}

///|
pub fn Path::ellipse(
  p : Path,
  x : Double,
  y : Double,
  rx : Double,
  ry : Double,
) -> Unit {
  p.move_to(x + rx, y)
  p.sweep(pt(x, y), rx, ry, 0, 0, 2 * Pi)
  p.close()
}

///|
pub fn Path::circle(p : Path, x : Double, y : Double, r : Double) -> Unit {
  p.ellipse(x, y, r, r)
}

///|
pub fn Path::rect(p : Path, r : VectorRect) -> Unit {
  p.move_to(r.x, r.y)
  p.line_to(r.x + r.w, r.y)
  p.line_to(r.x + r.w, r.y + r.h)
  p.line_to(r.x, r.y + r.h)
  p.close()
}

///|
pub fn Path::round_rect(
  p : Path,
  r : VectorRect,
  tl : Double,
  tr : Double,
  br : Double,
  bl : Double,
) -> Unit {
  let limit = r.w.min(r.h).max(0) / 2
  let a = tl.max(0).min(limit)
  p.move_to(r.x + a, r.y)
  for i, v in [tr, br, bl, a] {
    let k = v.max(0).min(limit)
    let t = (i - 1).to_double() * Pi / 2
    p.arc(
      r.x + (if i < 2 { r.w - k } else { k }),
      r.y + (if i == 0 || i == 3 { k } else { r.h - k }),
      k,
      t,
      t + Pi / 2,
    )
  }
  p.close()
}

///|
pub fn Path::transform(p : Path, m : Affine) -> Path {
  let q = Path::new()
  for cmd in p.commands {
    q.commands.push(
      match cmd {
        Move(a) => Move(m.map(a))
        Line(a) => Line(m.map(a))
        Curve(a, b, c) => Curve(m.map(a), m.map(b), m.map(c))
        Close => Close
      },
    )
  }
  q.start = m.map(p.start)
  q.current = m.map(p.current)
  q
}

///|
pub struct Contour {
  points : Array[Point]
  closed : Bool
}

///|
fn subdivide(
  emit : (Point, Point, Point, Point) -> Unit,
  count : () -> Int32,
  a : Point,
  b : Point,
  c : Point,
  d : Point,
  tol : Double,
  depth : Int32,
) -> Unit {
  let u = b.mul(3).sub(a.mul(2)).sub(d)
  let v = c.mul(3).sub(d.mul(2)).sub(a)
  if depth >= 12 || u.dot(u).max(v.dot(v)) <= tol || count() >= 65536 {
    emit(a, b, c, d)
    return
  }
  let e = a.add(b).mul(0.5)
  let f = b.add(c).mul(0.5)
  let g = c.add(d).mul(0.5)
  let h = e.add(f).mul(0.5)
  let i = f.add(g).mul(0.5)
  let j = h.add(i).mul(0.5)
  subdivide(emit, count, a, e, h, j, tol, depth + 1)
  subdivide(emit, count, j, i, g, d, tol, depth + 1)
}

///|
/// How many commands or pieces of a path one step works through.
const Piece = 1024

///|
/// The contours of a path one after the other, in steps of a limited size.
priv struct Flattener {
  path : Path
  tolerance : Double
  mut at : Int32
  mut points : Array[Point]
  mut completed : Int32
  /// What the last step cost.
  mut cost : Int32
}

///|
fn Path::flattener(path : Path, tolerance : Double) -> Flattener {
  { path, tolerance, at: 0, points: [], completed: 0, cost: 0, }
}

///|
fn Flattener::is_done(f : Flattener) -> Bool {
  f.at >= f.path.commands.length() && f.points.is_empty()
}

///|
/// The next contour, or none when that takes another step.
fn Flattener::next(f : Flattener) -> Contour? {
  let list = f.path.commands
  let end = list.length().min(f.at + Piece)
  let (at, count) = (f.at, f.points.length())
  let limit = count + Piece
  let mut closed = false
  while f.at < end && f.points.length() < limit {
    match list[f.at] {
      Move(a) => {
        if !f.points.is_empty() {
          break
        }
        f.points.push(a)
      }
      Line(a) => f.points.push(a)
      Curve(a, b, c) => {
        let points = f.points
        subdivide(
          (_, _, _, end) => points.push(end),
          () => f.completed + points.length(),
          points[points.length() - 1],
          a,
          b,
          c,
          16 * f.tolerance * f.tolerance,
          0,
        )
      }
      Close => closed = true
    }
    f.at += 1
    if closed {
      break
    }
  }
  f.cost = 32 + 8 * (f.at - at) + 16 * (f.points.length() - count)
  if closed || f.at >= list.length() || list[f.at] is Move(_) {
    let points = f.points
    f.completed += points.length()
    f.points = []
    Some({ points, closed, })
  } else {
    None
  }
}

///|
pub fn Path::flatten(p : Path, tolerance : Double) -> Array[Contour] {
  let result : Array[Contour] = []
  let f = p.flattener(tolerance)
  while !f.is_done() {
    if f.next() is Some(c) {
      result.push(c)
    }
  }
  result
}

///|
pub fn Path::bounds(p : Path, tolerance~ : Double = 0.001) -> VectorRect {
  let mut x = 1.0e10
  let mut y = 1.0e10
  let mut r = -1.0e10
  let mut b = -1.0e10
  for c in p.flatten(tolerance) {
    for a in c.points {
      x = x.min(a.x)
      y = y.min(a.y)
      r = r.max(a.x)
      b = b.max(a.y)
    }
  }
  if x > r {
    { x: 0, y: 0, w: 0, h: 0, }
  } else {
    { x, y, w: r - x, h: b - y, }
  }
}

///|
pub fn Path::contains(
  p : Path,
  x : Double,
  y : Double,
  rule : FillRule,
  tolerance~ : Double = 0.01,
) -> Bool {
  let mut w = 0
  for c in p.flatten(tolerance) {
    w += crossings(c.points, None, x, y)
  }
  match rule {
    NonZero => w != 0
    EvenOdd => w % 2 != 0
  }
}

///|
fn Path::measure(
  p : Path,
  target : Double,
  tolerance : Double,
) -> (Double, Point) {
  let mut s = 0.0
  let mut a = pt(0, 0)
  for c in p.flatten(tolerance) {
    a = c.points[0]
    for i in 1..<(c.points.length() + (if c.closed { 1 } else { 0 })) {
      let b = c.points[i % c.points.length()]
      let d = b.sub(a)
      let n = d.norm()
      if s + n >= target && n > 0 {
        return (target, a.add(d.mul((target - s) / n)))
      }
      s += n
      a = b
    }
  }
  (s, a)
}

///|
pub fn Path::length(p : Path, tolerance~ : Double = 0.001) -> Double {
  p.measure(1.0e100, tolerance).0
}

///|
pub fn Path::point_at_length(
  p : Path,
  s : Double,
  tolerance~ : Double = 0.001,
) -> Point {
  p.measure(s.max(0), tolerance).1
}

///|
pub fn Path::clear(p : Path) -> Unit {
  p.commands.clear()
  p.start = pt(0, 0)
  p.current = p.start
}

///|
/// A partial contour starts at its previous vertex instead of closing itself.
fn crossings(
  points : Array[Point],
  from : Point?,
  x : Double,
  y : Double,
) -> Int32 {
  guard points.last() is Some(last) else { return 0 }
  let mut a = from.unwrap_or(last)
  let mut w = 0
  for b in points {
    if (a.y > y) != (b.y > y) && x < a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y) {
      w += if b.y > a.y { 1 } else { -1 }
    }
    a = b
  }
  w
}
