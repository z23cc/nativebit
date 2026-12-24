///|
fn Affine::map_box(m : Affine, r : VectorRect) -> VectorRect {
  let e = Extent::new()
  e.add(m, r)
  e.rect().unwrap_or({ x: 0, y: 0, w: 0, h: 0, })
}

///|
priv struct Extent {
  mut x : Double
  mut y : Double
  mut r : Double
  mut b : Double
  /// Something in it paints where only drawing it would tell.
  mut open : Bool
}

///|
fn Extent::new() -> Extent {
  { x: 1.0e10, y: 1.0e10, r: -1.0e10, b: -1.0e10, open: false, }
}

///|
fn Extent::add(
  e : Extent,
  m : Affine,
  r : VectorRect,
  pad~ : Double = 0,
) -> Unit {
  for
    p in [
      m.apply(r.x, r.y),
      m.apply(r.x + r.w, r.y),
      m.apply(r.x, r.y + r.h),
      m.apply(r.x + r.w, r.y + r.h),
    ] {
    e.x = e.x.min(p.x - pad)
    e.y = e.y.min(p.y - pad)
    e.r = e.r.max(p.x + pad)
    e.b = e.b.max(p.y + pad)
  }
}

///|
fn Extent::rect(e : Extent) -> VectorRect? {
  if e.r < e.x {
    None
  } else {
    Some({ x: e.x, y: e.y, w: e.r - e.x, h: e.b - e.y, })
  }
}

///|
/// The geometry of an element in its user space, without strokes, markers and effects.
fn SvgJob::object_box(j : SvgJob, n : Node) -> VectorRect? {
  let e = Extent::new()
  j.svg.measure(j.work, e, n, Affine::identity(), None, End)
  e.rect()
}

///|
/// The pixels that an element with matrix `v.matrix` can paint, or none for no pixel at all.
fn SvgJob::painted_box(j : SvgJob, n : Node, v : View) -> VectorRect? {
  let e = Extent::new()
  j.svg.measure(j.work, e, n, v.matrix, Some(v.style), v.chain)
  if e.open {
    return Some({ x: -1.0e8, y: -1.0e8, w: 2.0e8, h: 2.0e8, })
  }
  e.rect()
}

///|
/// Add what `n` covers to `e`: its geometry, or with a style everything it paints.
fn Svg::measure(
  svg : Svg,
  work : Work,
  e : Extent,
  n : Node,
  m : Affine,
  style : Style?,
  chain : Chain,
) -> Unit {
  if e.open || !work.spend(32) {
    return
  }
  let child = (k : Node, m : Affine, chain : Chain) => {
    if !k.shown {
      return
    }
    if style is Some(_) && k.effects && k.attrs.get("filter") is Some(_) {
      e.open = true
    }
    svg.measure(
      work,
      e,
      k,
      m.multiply(k.matrix),
      style.map(s => s.with_props(k.props)),
      chain,
    )
  }
  if n.path is Some(p) {
    let box = match n.bounds {
      Some(b) => b
      None => {
        ignore(work.spend(p.commands.length() * 32))
        let b = p.tight_bounds()
        n.bounds = Some(b)
        b
      }
    }
    let pad = match style {
      Some(s) => {
        if s.marker_start != "" || s.marker_mid != "" || s.marker_end != "" {
          e.open = true
        }
        if s.stroke is NoInk {
          1.0
        } else if n.attrs.contains("vector-effect") {
          e.open = true
          0.0
        } else {
          let join = if s.line.join is Miter { s.line.miter_limit } else { 1.0 }
          1.0 + s.line.width * m.size() * join.max(1.5) / 2
        }
      }
      None => 0.0
    }
    e.add(m, box, pad~)
    return
  }
  match n.tag {
    "image" =>
      if n.image_place() is Some((size, area, place)) {
        e.add(
          m,
          if attr(n.attrs, "preserveAspectRatio").contains("slice") {
            area
          } else {
            place.map_box(size)
          },
          pad=if style is Some(_) { 1 } else { 0 },
        )
      }
    "g" | "a" | "switch" | "symbol" =>
      for k in n.children {
        if k.tag != "symbol" {
          child(k, m, chain)
        }
      }
    "svg" => {
      let m = if physical_equal(n, svg.root) {
        m
      } else {
        guard placement(n, n, (None, None)) is Some((t, _)) else { return }
        m.multiply(t)
      }
      for k in n.children {
        if k.tag != "symbol" {
          child(k, m, chain)
        }
      }
    }
    "use" => {
      guard svg.target(n, chain) is Some(target) else { return }
      let chain = Link(target, chain)
      if target.tag == "symbol" {
        guard placement(target, n, (None, None)) is Some((t, _)) else { return }
        child(target, m.multiply(t), chain)
      } else {
        child(
          target,
          m.multiply(Affine::translate(n.num("x"), n.num("y"))),
          chain,
        )
      }
    }
    _ => ()
  }
}

///|
/// Bounds from the ends and the turning points of each curve.
fn Path::tight_bounds(p : Path) -> VectorRect {
  let mut x = 1.0e10
  let mut y = 1.0e10
  let mut r = -1.0e10
  let mut b = -1.0e10
  let add = fn(a : Point) {
    x = x.min(a.x)
    y = y.min(a.y)
    r = r.max(a.x)
    b = b.max(a.y)
  }
  let mut last = pt(0, 0)
  let mut start = last
  for cmd in p.commands {
    match cmd {
      Move(a) => {
        add(a)
        last = a
        start = a
      }
      Line(a) => {
        add(a)
        last = a
      }
      Curve(a, c, d) => {
        add(d)
        for axis in [(last.x, a.x, c.x, d.x), (last.y, a.y, c.y, d.y)] {
          let (p0, p1, p2, p3) = axis
          let lo = p0.min(p3)
          let hi = p0.max(p3)
          if p1 >= lo && p1 <= hi && p2 >= lo && p2 <= hi {
            continue
          }
          let u = -p0 + 3.0 * p1 - 3.0 * p2 + p3
          let v = 2.0 * (p0 - 2.0 * p1 + p2)
          let w = p1 - p0
          let q = v * v - 4.0 * u * w
          let roots = if u.abs() < 1.0e-12 {
            [-w / v]
          } else if q >= 0 {
            [(-v + q.sqrt()) / (2.0 * u), (-v - q.sqrt()) / (2.0 * u)]
          } else {
            []
          }
          for t in roots {
            if t > 0 && t < 1 {
              let k = 1.0 - t
              let at = (a0 : Double, a1 : Double, a2 : Double, a3 : Double) => {
                k * k * k * a0 +
                3.0 * k * k * t * a1 +
                3.0 * k * t * t * a2 +
                t * t * t * a3
              }
              add(pt(at(last.x, a.x, c.x, d.x), at(last.y, a.y, c.y, d.y)))
            }
          }
        }
        last = d
      }
      Close => last = start
    }
  }
  if x > r {
    { x: 0, y: 0, w: 0, h: 0, }
  } else {
    { x, y, w: r - x, h: b - y, }
  }
}
