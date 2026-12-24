///|
/// Draw the markers of a path at its vertices.
fn SvgJob::markers(
  j : SvgJob,
  n : Node,
  p : Path,
  v : View,
) -> Unit raise SvgError {
  let s = v.style
  let last = p.commands.length() - 1
  if last < 1 {
    return
  }
  let context : Context = {
    fill: s.fill,
    stroke: s.stroke,
    color: s.color,
    bounds: j.object_box(n),
    matrix: v.matrix_in_picture(),
    outer: v.context,
  }
  let steps : Array[Step] = []
  let add = (id : String, i : Int32, start : Bool) => {
    guard id != "" &&
      j.svg.ids.get(id) is Some({ tag: "marker", .. } as m) &&
      !v.chain.has(m) &&
      p.vertex(i) is Some(at) else {
      return
    }
    let v = { ..v, chain: Link(m, v.chain), context: Some(context), }
    steps.push(j => j.marker(m, v, at, () => p.angle(i), start))
  }
  add(s.marker_start, 0, true)
  if s.marker_mid != "" {
    j.spend(16 * last)
    for i in 1..<last {
      if !(p.commands[i] is Close) {
        add(s.marker_mid, i, false)
      }
    }
  }
  if !(p.commands[last] is Move(_)) {
    add(s.marker_end, last, false)
  }
  j.run(steps)
}

///|
fn SvgJob::marker(
  j : SvgJob,
  m : Node,
  v : View,
  at : Point,
  angle : () -> Double,
  start : Bool,
) -> Unit raise SvgError {
  let a = m.attrs
  let k = if attr(a, "markerUnits") == "userSpaceOnUse" {
    1.0
  } else {
    v.style.line.width
  }
  let w = m.num("markerWidth", fallback=3)
  let h = m.num("markerHeight", fallback=3)
  if w <= 0 || h <= 0 || k <= 0 {
    return
  }
  let turn = match attr(a, "orient") {
    "auto" => angle()
    "auto-start-reverse" => angle() + (if start { Pi } else { 0 })
    s => {
      let r = parse_matrix("rotate(\{s})") catch { _ => Affine::identity() }
      @math.atan2(r.b, r.a)
    }
  }
  let area : VectorRect = { x: 0, y: 0, w: w * k, h: h * k, }
  let inside = match box_of(a) {
    Some(vb) => viewport(vb, area, attr(a, "preserveAspectRatio"))
    None => Affine::scale(k, k)
  }
  let anchor = inside.apply(m.num("refX"), m.num("refY"))
  let matrix = v.matrix
    .multiply(Affine::translate(at.x, at.y))
    .multiply(Affine::rotate(turn))
    .multiply(Affine::translate(-anchor.x, -anchor.y))
  let clip = if attr(a, "overflow") is ("visible" | "auto") {
    None
  } else {
    Some(area)
  }
  let style = Style::new(v.style.color).with_props(m.outer)
  j.clipped({ ..v, matrix, style, }, clip, (j, v) => {
    j.each(m.children, 0, { ..v, matrix: v.matrix.multiply(inside), })
  })
}

///|
/// The point where command `i` ends.
fn Path::vertex(p : Path, i : Int32) -> Point? {
  if i < 0 {
    return None
  }
  match p.commands[i] {
    Move(a) | Line(a) | Curve(_, _, a) => Some(a)
    Close => {
      let mut k = i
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
/// The direction of a marker at the end of command `i`: halfway between the way in and out. The
/// start and the end of a closed subpath are one corner.
fn Path::angle(p : Path, i : Int32) -> Double {
  let list = p.commands
  let mut from = i
  while from > 0 && !(list[from] is Move(_)) {
    from -= 1
  }
  let mut end = from + 1
  while end < list.length() && !(list[end] is (Move(_) | Close)) {
    end += 1
  }
  let closed = end < list.length() && list[end] is Close
  let last = if closed { end } else { end - 1 }
  let corner = closed && (i == from || i == end)
  // The first direction there is among segments from `k` on: one without a length has none.
  let way = (k : Int32, step : Int32) => {
    let mut k = k
    let mut found : Point? = None
    while k > from && k <= last && found is None {
      found = p.tangent(k, step < 0)
      k += step
    }
    found
  }
  let way_in = way(if corner { end } else { i }, -1)
  let way_out = way(if corner { from + 1 } else { i + 1 }, 1)
  let angle = (d : Point) => @math.atan2(d.y, d.x)
  match (way_in, way_out) {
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
/// The direction at one end of segment `k`, if it has any length.
fn Path::tangent(p : Path, k : Int32, last : Bool) -> Point? {
  let a = p.vertex(k - 1).unwrap_or(pt(0, 0))
  let d = p.vertex(k).unwrap_or(a)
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
