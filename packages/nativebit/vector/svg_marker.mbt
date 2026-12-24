///|
/// A place for a marker, with the ways into it and out of it as far as there are any.
priv struct Corner {
  at : Point
  way_in : Point?
  way_out : Point?
}

///|
/// Goes along the vertices of a path and works out the ways only once.
priv struct Corners {
  path : Path
  /// Commands that end where the author has no vertex.
  inner : Array[Int32]
  mut skip : Int32
  mut at : Int32
  /// The subpath: its first command, its last segment, and the ways at its ends.
  mut from : Int32
  mut last : Int32
  mut closed : Bool
  mut first_out : Point?
  mut last_in : Point?
  /// The way into the current vertex, and the next segment with a way out.
  mut way_in : Point?
  mut ahead : Int32
  mut way_out : Point?
}

///|
fn Corners::new(path : Path, inner : Array[Int32]) -> Corners {
  {
    path,
    inner,
    skip: 0,
    at: -1,
    from: 0,
    last: 0,
    closed: false,
    first_out: None,
    last_in: None,
    way_in: None,
    ahead: 0,
    way_out: None,
  }
}

///|
/// The first segment from number `k` on with a way, up to the end of the subpath.
fn Corners::look_ahead(w : Corners, k : Int32) -> Unit {
  let mut k = k
  w.way_out = None
  while k <= w.last && w.way_out is None {
    w.way_out = w.path.tangent(k, false)
    k += 1
  }
  w.ahead = k - 1
}

///|
/// The end of the next command, and whether a marker may stand there.
fn Corners::next(w : Corners) -> (Int32, Corner, Bool)? {
  let list = w.path.commands
  w.at += 1
  let i = w.at
  if i >= list.length() {
    return None
  }
  if list[i] is Move(_) {
    let mut end = i + 1
    while end < list.length() && !(list[end] is (Move(_) | Close)) {
      end += 1
    }
    w.from = i
    w.closed = end < list.length() && list[end] is Close
    w.last = if w.closed { end } else { end - 1 }
    w.look_ahead(i + 1)
    w.first_out = w.way_out
    w.last_in = None
    let mut k = if w.closed { end } else { i }
    while k > i && w.last_in is None {
      w.last_in = w.path.tangent(k, true)
      k -= 1
    }
    w.way_in = None
  } else {
    if w.path.tangent(i, true) is Some(way) {
      w.way_in = Some(way)
    }
    if w.ahead <= i {
      w.look_ahead(i + 1)
    }
  }
  let inner = w.skip < w.inner.length() && w.inner[w.skip] == i
  if inner {
    w.skip += 1
  }
  // The start and the end of a closed subpath are one corner.
  let (way_in, way_out) = if w.closed && (i == w.from || i == w.last) {
    (w.last_in, w.first_out)
  } else {
    (w.way_in, w.way_out)
  }
  guard w.path.vertex(i, w.from) is Some(at) else { return None }
  Some((i, { at, way_in, way_out, }, !inner))
}

///|
/// Halfway between the way in and out.
fn Corner::angle(c : Corner) -> Double {
  let angle = (d : Point) => @math.atan2(d.y, d.x)
  match (c.way_in, c.way_out) {
    (Some(a), Some(b)) => {
      let turn = angle(b) - angle(a)
      let half = turn / 2
      angle(a) + (if half.abs() > Pi / 2 { half - Pi } else { half })
    }
    (Some(a), None) | (None, Some(a)) => angle(a)
    _ => 0
  }
}

///|
/// Draw the markers of a path at its vertices.
fn SvgJob::markers(
  j : SvgJob,
  n : Node,
  p : Path,
  v : View,
) -> Unit raise SvgError {
  ignore(n.lay_out(v.at.space))
  let s = v.style
  if p.commands.length() < 2 {
    return
  }
  let find = (id : String) => {
    match j.svg.ids.get(id) {
      Some({ tag: "marker", .. } as m) if id != "" && !v.at.chain.has(m) =>
        Some(m)
      _ => None
    }
  }
  let ends = (find(s.marker_start), find(s.marker_mid), find(s.marker_end))
  if ends is (None, None, None) {
    return
  }
  let context : Context = {
    fill: s.fill,
    stroke: s.stroke,
    color: s.color,
    bounds: j.object_box(n, v.at),
    matrix: v.matrix_in_picture(),
    space: v.at.space,
    outer: v.context,
  }
  j.along(Corners::new(p, n.inner), ends, { ..v, context: Some(context), })
}

///|
/// Draw the markers from the next vertex of `w` on.
fn SvgJob::along(
  j : SvgJob,
  w : Corners,
  markers : (Node?, Node?, Node?),
  v : View,
) -> Unit raise SvgError {
  let last = w.path.commands.length() - 1
  let steps : Array[Step] = []
  for _ in 0..<Piece {
    j.spend(16)
    guard w.next() is Some((i, corner, vertex)) else { return }
    let add = (m : Node?, start : Bool) => {
      if m is Some(m) {
        steps.push(j => j.marker(m, v, corner, start))
      }
    }
    let kind = w.path.commands[i]
    if i == 0 {
      add(markers.0, true)
    } else if i < last && vertex && !(kind is Close) {
      add(markers.1, false)
    }
    if i == last && !(kind is Move(_)) {
      add(markers.2, false)
    }
    if !steps.is_empty() {
      break
    }
  }
  steps.push(j => j.along(w, markers, v))
  j.run(steps)
}

///|
fn SvgJob::marker(
  j : SvgJob,
  m : Node,
  v : View,
  corner : Corner,
  start : Bool,
) -> Unit raise SvgError {
  let a = m.attrs
  let k = if attr(a, "markerUnits") == "userSpaceOnUse" {
    1.0
  } else {
    v.style.line.width
  }
  j.spend(m.cost)
  let around = v.at.space.view
  let w = m.length("markerWidth", view=around).unwrap_or(3)
  let h = m.length("markerHeight", view=around).unwrap_or(3)
  if w <= 0 || h <= 0 || k <= 0 {
    return
  }
  let turn = match attr(a, "orient") {
    "auto" => corner.angle()
    "auto-start-reverse" => corner.angle() + (if start { Pi } else { 0 })
    s => {
      let r = parse_matrix("rotate(\{s})") catch { _ => Affine::identity() }
      @math.atan2(r.b, r.a)
    }
  }
  let area : VectorRect = { x: 0, y: 0, w: w * k, h: h * k, }
  let frame = box_of(a)
  if frame is Some(b) && (b.w <= 0 || b.h <= 0) {
    return
  }
  let view = frame.unwrap_or(around)
  let inside = match frame {
    Some(vb) => viewport(vb, area, attr(a, "preserveAspectRatio"))
    None => Affine::scale(k, k)
  }
  let anchor = inside.apply(
    m.length("refX", view~).unwrap_or(0),
    m.length("refY", view~).unwrap_or(0),
  )
  let matrix = v.matrix
    .multiply(Affine::translate(corner.at.x, corner.at.y))
    .multiply(Affine::rotate(turn))
    .multiply(Affine::translate(-anchor.x, -anchor.y))
  let clip = if attr(a, "overflow") is ("visible" | "auto") {
    None
  } else {
    Some(area)
  }
  // Only the context paint comes from the path.
  let style = Style::new(j.color).with_props(m.outer)
  let at = v.at.within(m, view~)
  j.clipped({ ..v, matrix, style, at, }, clip, true, (j, v) => {
    j.each(m.children, 0, { ..v, matrix: v.matrix.multiply(inside), })
  })
}

///|
/// The point where command `i` ends. Its subpath begins with command `from`, if that is known.
fn Path::vertex(p : Path, i : Int32, from : Int32) -> Point? {
  if i < 0 {
    return None
  }
  match p.commands[i] {
    Move(a) | Line(a) | Curve(_, _, a) => Some(a)
    Close => {
      let mut k = if from >= 0 { from } else { i }
      while k > 0 && !(p.commands[k] is Move(_)) {
        k -= 1
      }
      if p.commands[k] is Move(a) {
        Some(a)
      } else {
        None
      }
    }
  }
}

///|
/// The direction at one end of segment `k`, if it has any length.
fn Path::tangent(p : Path, k : Int32, last : Bool) -> Point? {
  let a = p.vertex(k - 1, -1).unwrap_or(pt(0, 0))
  let d = p.vertex(k, -1).unwrap_or(a)
  let ways = match p.commands[k] {
    Curve(b, c, _) =>
      if last {
        [d.sub(c), d.sub(b), d.sub(a)]
      } else {
        [b.sub(a), c.sub(a), d.sub(a)]
      }
    _ => [d.sub(a)]
  }
  ways.iter().find_first(w => w.dot(w) > 1.0e-20)
}
