///|
/// Where an edge meets a port: the point, the side of the node it is on, and the node's box. `lane` is
/// 0 for an only edge and tells edges between the same two ports apart, one step of 1 each, evenly
/// around 0.
pub struct RouteEnd {
  x : Double
  y : Double
  side : Side
  top : Double
  middle : Double
  lane : Double
  node : UInt64
}

///|
fn RouteEnd::of(n : Node, p : Port, lane : Double) -> RouteEnd {
  let (x, y) = n.port_point(p)
  { x, y, side: p.side, top: n.y, middle: n.x + n.w * 0.5, lane, node: n.key, }
}

///|
/// Where the port is in the document, held on its side of the node.
pub fn Node::port_point(self : Node, p : Port) -> (Double, Double) {
  match p.side {
    Left => (self.x, self.y + p.at.clamp(min=0, max=self.h))
    Right => (self.x + self.w, self.y + p.at.clamp(min=0, max=self.h))
    Top => (self.x + p.at.clamp(min=0, max=self.w), self.y)
    Bottom => (self.x + p.at.clamp(min=0, max=self.w), self.y + self.h)
  }
}

///|
fn Side::away(self : Side) -> (Double, Double) {
  match self {
    Left => (-1, 0)
    Right => (1, 0)
    Top => (0, -1)
    Bottom => (0, 1)
  }
}

///|
/// How an edge runs: curves in points of the document, each beginning where the one before ends. What
/// is drawn, the box an edge is found by, the distance to the pointer and the place of the label all
/// come from it.
pub struct Route {
  curves : Array[@engine.Stroke]
}

///|
const EdgeWidth : Double = 2

///|
/// The length of an arrow head; it is as wide.
const Head : Double = 9

///|
/// The dot of a port with its rim.
const PortDot : Double = 11

///|
/// Points between the lanes of edges that join the same ports.
const LaneGap : Double = 24

///|
fn arc(
  a : (Double, Double),
  b : (Double, Double),
  c : (Double, Double),
  d : (Double, Double),
) -> @engine.Stroke {
  @engine.Stroke::curve(
    a.0,
    a.1,
    b.0,
    b.1,
    c.0,
    c.1,
    d.0,
    d.1,
    width=EdgeWidth,
    color=@nb.Color::transparent(),
  )
}

///|
fn segment(a : (Double, Double), b : (Double, Double)) -> @engine.Stroke {
  @engine.Stroke::line(
    a.0,
    a.1,
    b.0,
    b.1,
    width=EdgeWidth,
    color=@nb.Color::transparent(),
  )
}

///|
/// The built in ways: a curve that leaves and enters straight, right angles with round corners, or
/// one straight line.
fn run_edge(e : Edge, a : RouteEnd, b : RouteEnd) -> Array[@engine.Stroke] {
  let from = (a.x, a.y)
  let to = (b.x, b.y)
  let u = a.side.away()
  let v = b.side.away()
  let shift = a.lane * LaneGap
  if a.node == b.node && a.side != b.side {
    // Over the top of the node and back in.
    let y = a.top - 40.0 - shift * 0.5
    let top = (a.middle, y)
    return [
      arc(from, (a.x + u.0 * 60, a.y + u.1 * 60), (a.x + u.0 * 20, y), top),
      arc(top, (b.x + v.0 * 20, y), (b.x + v.0 * 60, b.y + v.1 * 60), to),
    ]
  }
  let dx = b.x - a.x
  let dy = b.y - a.y
  let far = @math.hypot(dx, dy)
  // Lanes lie beside each other across the way from one end to the other. The middle of a cubic goes
  // three quarters as far as its inner points.
  let (sx, sy) = if far > 0 && shift != 0 {
    (-dy / far * shift * 4 / 3, dx / far * shift * 4 / 3)
  } else {
    (0.0, 0.0)
  }
  match e.line {
    Straight =>
      if shift == 0 {
        [segment(from, to)]
      } else {
        [
          arc(
            from,
            (a.x + dx / 3 + sx, a.y + dy / 3 + sy),
            (b.x - dx / 3 + sx, b.y - dy / 3 + sy),
            to,
          ),
        ]
      }
    Curve => {
      let pull = (far * 0.5).clamp(min=30, max=180)
      [
        arc(
          from,
          (a.x + u.0 * pull + sx, a.y + u.1 * pull + sy),
          (b.x + v.0 * pull + sx, b.y + v.1 * pull + sy),
          to,
        ),
      ]
    }
    Step => corners(step_points(a, b, shift))
  }
}

///|
/// The corners of a way of level and upright lines.
fn step_points(
  a : RouteEnd,
  b : RouteEnd,
  shift : Double,
) -> Array[(Double, Double)] {
  let stub = 20.0
  let u = a.side.away()
  let v = b.side.away()
  let from = (a.x, a.y)
  let to = (b.x, b.y)
  let p = (a.x + u.0 * stub, a.y + u.1 * stub)
  let q = (b.x + v.0 * stub, b.y + v.1 * stub)
  let level = u.0 != 0
  if level != (v.0 != 0) {
    return if level {
      [from, p, (p.0, q.1), q, to]
    } else {
      [from, p, (q.0, p.1), q, to]
    }
  }
  // Both leave to the same axis: across between them if there is room, else around.
  let mx = (a.x + b.x) * 0.5 + shift
  let my = (a.y + b.y) * 0.5 + shift
  if level {
    if (mx - a.x) * u.0 >= 8 && (mx - b.x) * v.0 >= 8 {
      [from, (mx, a.y), (mx, b.y), to]
    } else {
      [from, p, (p.0, my), (q.0, my), q, to]
    }
  } else if (my - a.y) * u.1 >= 8 && (my - b.y) * v.1 >= 8 {
    [from, (a.x, my), (b.x, my), to]
  } else {
    [from, p, (mx, p.1), (mx, q.1), q, to]
  }
}

///|
/// Lines through `points`, round at the corners.
fn corners(points : Array[(Double, Double)]) -> Array[@engine.Stroke] {
  let out = []
  let mut at = points[0]
  let n = points.length()
  for i in 1..<n {
    let to = points[i]
    let long = @math.hypot(to.0 - at.0, to.1 - at.1)
    if long == 0 {
      continue
    }
    let d = ((to.0 - at.0) / long, (to.1 - at.1) / long)
    if i + 1 == n {
      out.push(segment(at, to))
      break
    }
    let next = points[i + 1]
    let after = @math.hypot(next.0 - to.0, next.1 - to.1)
    // Straight on, or back: no corner to round.
    let turns = after > 0 &&
      ((next.0 - to.0) * d.1 - (next.1 - to.1) * d.0).abs() > 0
    if !turns {
      out.push(segment(at, to))
      at = to
      continue
    }
    let r = 8.0.min(long * 0.5).min(after * 0.5)
    let cut = (to.0 - d.0 * r, to.1 - d.1 * r)
    let end = (
      to.0 + (next.0 - to.0) / after * r,
      to.1 + (next.1 - to.1) / after * r,
    )
    out.push(segment(at, cut))
    out.push(
      arc(
        cut,
        (cut.0 + d.0 * r * 0.55, cut.1 + d.1 * r * 0.55),
        (
          end.0 - (next.0 - to.0) / after * r * 0.55,
          end.1 - (next.1 - to.1) / after * r * 0.55,
        ),
        end,
      ),
    )
    at = end
  }
  out
}

///|
/// The box around the curves, with room for the arrow heads.
fn Route::bounds(self : Route) -> Box? {
  let mut all : Box? = None
  for c in self.curves {
    let (x0, y0, x1, y1) = c.bounds()
    let b : Box = {
      x0: x0 - Head * 0.5,
      y0: y0 - Head * 0.5,
      x1: x1 + Head * 0.5,
      y1: y1 + Head * 0.5,
    }
    all = Some(
      match all {
        Some(a) => a.join(b)
        None => b
      },
    )
  }
  all
}

///|
/// How far a point is from the edge, 0 on it.
pub fn Route::distance(self : Route, x : Double, y : Double) -> Double {
  self.curves.fold(init=double_max, (best, c) => best.min(c.distance(x, y)))
}

///|
let double_max : Double = 1.0e300

///|
/// The point halfway along, where the label is.
pub fn Route::middle(self : Route) -> (Double, Double) {
  let mut left = self.curves.fold(init=0.0, (n, c) => n + c.length()) * 0.5
  for c in self.curves {
    let long = c.length()
    if left > long {
      left -= long
      continue
    }
    let mut last = c.point_at(0)
    for i in 1..<=64 {
      let p = c.point_at(i.to_double() / 64)
      let step = @math.hypot(p.0 - last.0, p.1 - last.1)
      if left <= step && step > 0 {
        let k = left / step
        return (last.0 + (p.0 - last.0) * k, last.1 + (p.1 - last.1) * k)
      }
      left -= step
      last = p
    }
    return last
  }
  (0, 0)
}

///|
fn backwards(c : @engine.Stroke) -> @engine.Stroke {
  arc((c.x3, c.y3), (c.x2, c.y2), (c.x1, c.y1), (c.x0, c.y0))
}

///|
/// The curve up to where it is `room` points from its end; `None` when all of it is nearer.
fn shorter(c : @engine.Stroke, room : Double) -> @engine.Stroke? {
  let far = (t : Double) => {
    let p = c.point_at(t)
    @math.hypot(p.0 - c.x3, p.1 - c.y3)
  }
  guard far(0) > room else { return None }
  let mut low = 0.0
  let mut high = 1.0
  for _ in 0..<20 {
    let t = (low + high) * 0.5
    if far(t) > room {
      low = t
    } else {
      high = t
    }
  }
  let t = low
  let mix = (a : (Double, Double), b : (Double, Double)) => {
    (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
  }
  let p = (c.x0, c.y0)
  let q = mix(p, (c.x1, c.y1))
  let m = mix((c.x1, c.y1), (c.x2, c.y2))
  let r = mix(q, m)
  let s = mix(r, mix(m, mix((c.x2, c.y2), (c.x3, c.y3))))
  Some(arc(p, q, r, s))
}

///|
/// The curve without its last part, and the arrow head there. Its tip is at the rim of the port. On a
/// curve too short for that only the head is left, from its start.
fn headed(c : @engine.Stroke) -> (@engine.Stroke?, @engine.Stroke) {
  let line = shorter(c, PortDot * 0.5).unwrap_or(c)
  let rest = shorter(line, Head)
  let (x, y) = match rest {
    Some(r) => (r.x3, r.y3)
    None => (c.x0, c.y0)
  }
  (
    rest,
    @engine.Stroke::line(
      x,
      y,
      line.x3,
      line.y3,
      width=Head,
      color=@nb.Color::transparent(),
    ).tapered(0),
  )
}

///|
/// The strokes that draw it. `plain` leaves out heads and dashes, for an edge too small to show them.
fn Route::draw(
  self : Route,
  e : Edge,
  color : @nb.Color,
  plain~ : Bool,
) -> Array[@engine.Stroke] {
  let paint = (c : @engine.Stroke) => {
    @engine.Stroke::curve(
      c.x0,
      c.y0,
      c.x1,
      c.y1,
      c.x2,
      c.y2,
      c.x3,
      c.y3,
      width=c.width,
      color~,
    )
  }
  let n = self.curves.length()
  if plain || n == 0 {
    return self.curves.map(paint)
  }
  let curves = self.curves.copy()
  let heads = []
  if e.arrows != NoArrow {
    let (rest, head) = headed(curves[n - 1])
    curves.pop() |> ignore
    if rest is Some(c) {
      curves.push(c)
    }
    heads.push(paint(head).tapered(0))
  }
  if e.arrows == AtBoth && !curves.is_empty() {
    let (rest, head) = headed(backwards(curves[0]))
    match rest {
      Some(c) => curves[0] = backwards(c)
      None => curves.remove(0) |> ignore
    }
    heads.push(paint(head).tapered(0))
  }
  let line = curves.map(paint)
  let line = if e.dashed { @engine.dash_route(line, 6, 5) } else { line }
  [..line, ..heads]
}
