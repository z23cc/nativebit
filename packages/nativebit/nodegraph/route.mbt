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
/// come from it. It is only the way: the width of the curves is that of every edge, and they have no
/// colour.
pub struct Route {
  curves : ReadOnlyArray[@engine.Stroke]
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
  if a.node == b.node {
    let more = outward(a.lane) * LaneGap
    if a.side != b.side {
      // Over the top of the node and back in.
      let y = a.top - 40.0 - more
      let top = (a.middle, y)
      let far = 60.0 + more
      let near = 20.0 + more
      // Upright ends lean away from the other one.
      let s = if u.0 == 0 { -v.0 } else { u.0 }
      let t = if v.0 == 0 { -u.0 } else { v.0 }
      return [
        arc(from, (a.x + u.0 * far, a.y + u.1 * far), (a.x + s * near, y), top),
        arc(top, (b.x + t * near, y), (b.x + v.0 * far, b.y + v.1 * far), to),
      ]
    }
    let far = 60.0 + more * 4 / 3
    let wide = (20.0 + more) * (if b.x < a.x || b.y < a.y { -1 } else { 1 })
    let (tx, ty) = (u.1.abs() * wide, u.0.abs() * wide)
    return [
      arc(
        from,
        (a.x + u.0 * far - tx, a.y + u.1 * far - ty),
        (b.x + v.0 * far + tx, b.y + v.1 * far + ty),
        to,
      ),
    ]
  }
  let dx = b.x - a.x
  let dy = b.y - a.y
  let shift = a.lane * LaneGap
  // Lanes lie beside each other across the way where it is halfway. The middle of a cubic goes three
  // quarters as far as its inner points.
  let lane = (p : (Double, Double), q : (Double, Double)) => {
    let along = (dx + q.0 - p.0, dy + q.1 - p.1)
    let long = @math.hypot(along.0, along.1)
    let (nx, ny) = if long > 0.01 {
      (-along.1 / long, along.0 / long)
    } else {
      (0.0, 1.0)
    }
    let s = shift * 4 / 3
    arc(from, (p.0 + nx * s, p.1 + ny * s), (q.0 + nx * s, q.1 + ny * s), to)
  }
  match e.line {
    Straight =>
      if shift == 0 {
        [segment(from, to)]
      } else {
        [lane((a.x + dx / 3, a.y + dy / 3), (b.x - dx / 3, b.y - dy / 3))]
      }
    Curve => {
      let pull = (@math.hypot(dx, dy) * 0.5).clamp(min=30, max=180)
      [
        lane(
          (a.x + u.0 * pull, a.y + u.1 * pull),
          (b.x + v.0 * pull, b.y + v.1 * pull),
        ),
      ]
    }
    Step => corners(step_points(a, b))
  }
}

///|
/// A lane as a whole number from 0, for ways that can only make room to one side: another one for each
/// of the lanes between the same ports.
fn outward(lane : Double) -> Double {
  let n = lane.abs() * 2
  if lane < 0 {
    n - 1
  } else {
    n
  }
}

///|
/// The corners of a way of level and upright lines.
fn step_points(a : RouteEnd, b : RouteEnd) -> Array[(Double, Double)] {
  let shift = a.lane * LaneGap
  let more = outward(a.lane) * LaneGap
  let u = a.side.away()
  let v = b.side.away()
  let level = u.0 != 0
  if level != (v.0 != 0) {
    let p = (a.x + u.0 * (20 + more), a.y + u.1 * (20 + more))
    let q = (b.x + v.0 * (20 + more), b.y + v.1 * (20 + more))
    let corner = if level { (p.0, q.1) } else { (q.0, p.1) }
    return [(a.x, a.y), p, corner, q, (b.x, b.y)]
  }
  // Both ends leave along one axis: x is along it here, y across.
  let turn = (p : (Double, Double)) => if level { p } else { (p.1, p.0) }
  let (ax, ay) = turn((a.x, a.y))
  let (bx, by) = turn((b.x, b.y))
  let d = u.0 + u.1
  let f = v.0 + v.1
  let middle = (ax + bx) * 0.5
  let room = if d == f { 0.0 } else { (bx - ax) * d }
  let points = if shift == 0 && room >= 16 {
    [(ax, ay), (middle, ay), (middle, by), (bx, by)]
  } else if shift != 0 && room >= 56 + 2 * shift.abs() {
    // Beside the others all along. The lane that is on the outside of the first turn is on the inside
    // of the next.
    let s = ax + d * 20
    let t = bx - d * 20
    let m = middle - (if (by - ay) * d < 0 { -shift } else { shift })
    let (y0, y1) = (ay + shift, by + shift)
    [(ax, ay), (s, ay), (s, y0), (m, y0), (m, y1), (t, y1), (t, by), (bx, by)]
  } else {
    let stub = 20.0 + (if (by - ay).abs() >= LaneGap { more } else { 0 })
    let p = ax + d * stub
    let q = bx + f * stub
    let y = (ay + by) * 0.5 + shift
    [(ax, ay), (p, ay), (p, y), (q, y), (q, by), (bx, by)]
  }
  points.map(turn)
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
fn backwards(route : Array[@engine.Stroke]) -> Array[@engine.Stroke] {
  route
  .rev()
  .map(c => arc((c.x3, c.y3), (c.x2, c.y2), (c.x1, c.y1), (c.x0, c.y0)))
}

///|
/// Cuts off the end of `route`: back from its tip to the first point that is `room` away from the
/// tip. That is where it ends then. `None` and nothing left when all of it is nearer.
fn trim(route : Array[@engine.Stroke], room : Double) -> (Double, Double)? {
  guard route.last() is Some(end) else { return None }
  while route.pop() is Some(c) {
    let far = (t : Double) => {
      let p = c.point_at(t)
      @math.hypot(p.0 - end.x3, p.1 - end.y3) >= room
    }
    let mut near = 1.0
    for i in 1..<=32 {
      let mut t = 1.0 - i.to_double() / 32
      if !far(t) {
        near = t
        continue
      }
      for _ in 0..<20 {
        let half = (t + near) * 0.5
        if far(half) {
          t = half
        } else {
          near = half
        }
      }
      route.push(up_to(c, t))
      return Some(c.point_at(t))
    }
  }
  None
}

///|
/// The point of the way that is `room` from one of its ends, halfway on one too short for that.
fn Route::handle(self : Route, input : Bool, room : Double) -> (Double, Double) {
  let way = [..self.curves]
  let way = if input { way } else { backwards(way) }
  trim(way, room).unwrap_or(self.middle())
}

///|
/// The curve from its start to `t`.
fn up_to(c : @engine.Stroke, t : Double) -> @engine.Stroke {
  let mix = (a : (Double, Double), b : (Double, Double)) => {
    (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
  }
  let p = (c.x0, c.y0)
  let q = mix(p, (c.x1, c.y1))
  let m = mix((c.x1, c.y1), (c.x2, c.y2))
  let r = mix(q, m)
  arc(p, q, r, mix(r, mix(m, mix((c.x2, c.y2), (c.x3, c.y3)))))
}

///|
/// Takes the end off `route` for an arrow head and gives the head. On a route too short for it only the
/// head is left, from its start.
fn cut_head(route : Array[@engine.Stroke]) -> @engine.Stroke? {
  guard route.get(0) is Some(first) && route.last() is Some(last) else {
    return None
  }
  let (x, y) = trim(route, Head).unwrap_or((first.x0, first.y0))
  Some(
    @engine.Stroke::line(
      x,
      y,
      last.x3,
      last.y3,
      width=Head,
      color=@nb.Color::transparent(),
    ).tapered(0),
  )
}

///|
/// The way of `c` as a line of its own.
fn inked(
  c : @engine.Stroke,
  width : Double,
  color : @nb.Color,
) -> @engine.Stroke {
  let { x0, y0, x1, y1, x2, y2, x3, y3, .. } = c
  @engine.Stroke::curve(x0, y0, x1, y1, x2, y2, x3, y3, width~, color~)
}

///|
/// The strokes that draw it, from the rim of one port to that of the other. `plain` is the way alone,
/// for an edge too small to show more.
fn Route::draw(
  self : Route,
  e : Edge,
  color : @nb.Color,
  plain~ : Bool,
) -> Array[@engine.Stroke] {
  let paint = (c : @engine.Stroke) => inked(c, c.width, color)
  if plain {
    return [..self.curves.map(paint)]
  }
  let out = []
  let mut way = [..self.curves]
  let heads = []
  for pointed in [e.arrows != NoArrow, e.arrows == AtBoth] {
    trim(way, PortDot * 0.5) |> ignore
    if pointed && cut_head(way) is Some(h) {
      heads.push(h)
    }
    way = backwards(way)
  }
  if e.dashed {
    way = @engine.dash_route(way, 6, 5)
  }
  for c in way {
    out.push(paint(c).dashed(c.dash, c.gap, phase=c.phase))
  }
  for c in heads {
    out.push(paint(c).tapered(c.end_width))
  }
  out
}

///|
/// How far a point is from what a graph at `scale` draws of the edge.
fn Route::shown_distance(
  self : Route,
  e : Edge,
  x : Double,
  y : Double,
  scale : Double,
) -> Double {
  if e.color is Some(Custom(c)) && c.a() == 0 {
    return double_max
  }
  self
  .draw(e, @nb.Color::transparent(), plain=scale < Detail)
  .fold(init=double_max, (best, c) => best.min(c.distance(x, y, scale~)))
}
