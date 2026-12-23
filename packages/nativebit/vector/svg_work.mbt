///|
priv struct Work {
  mut left : Int32
}

///|
fn Canvas::spend(c : Canvas, n : Int32) -> Bool {
  if c.work is Some(work) {
    if work.left < 0 {
      return false
    }
    work.left -= n
    return work.left >= 0
  }
  true
}

///|
fn Svg::bounds(
  svg : Svg,
  c : Canvas,
  n : Node,
  m : Affine,
  width : Double,
  limit : Double,
  geometry_only~ : Bool = false,
) -> VectorRect? {
  if !c.spend(32) {
    return None
  }
  let a = n.attrs
  let width = num(a, "stroke-width", fallback=width)
  let limit = num(a, "stroke-miterlimit", fallback=limit)
  let mut x = 1.0e10
  let mut y = 1.0e10
  let mut r = -1.0e10
  let mut b = -1.0e10
  let extend_box = fn(p : Point) {
    x = x.min(p.x)
    r = r.max(p.x)
    y = y.min(p.y)
    b = b.max(p.y)
  }
  if n.path is Some(p) {
    if !c.spend(p.commands.length() * 8) {
      return None
    }
    if geometry_only {
      return Some(p.transform(m).bounds())
    }
    for cmd in p.commands {
      match cmd {
        Move(a) | Line(a) => extend_box(m.map(a))
        Curve(a, b, d) => {
          extend_box(m.map(a))
          extend_box(m.map(b))
          extend_box(m.map(d))
        }
        Close => ()
      }
    }
    let pad = 1.0 + width * m.size() * limit.max(2) / 2
    x -= pad
    y -= pad
    r += pad
    b += pad
  } else if n.tag == "use" && svg.ids.get(href(a)) is Some(target) {
    return svg.bounds(
      c,
      target,
      m.multiply(instance_matrix(a, target)).multiply(target.matrix),
      width,
      limit,
      geometry_only~,
    )
  } else {
    for child in n.children {
      if child.tag == "defs" || child.tag == "symbol" {
        continue
      }
      let t = m.multiply(child.matrix)
      let t = if child.nested is Some(dst) {
        t.multiply(
          viewport(
            child.viewport,
            dst,
            attr(child.attrs, "preserveAspectRatio"),
          ),
        )
      } else {
        t
      }
      if svg.bounds(c, child, t, width, limit, geometry_only~) is Some(d) {
        extend_box(pt(d.x, d.y))
        extend_box(pt(d.x + d.w, d.y + d.h))
      }
    }
  }
  if r <= x || b <= y {
    None
  } else {
    Some({ x, y, w: r - x, h: b - y, })
  }
}

///|
fn instance_matrix(a : Map[String, String], target : Node) -> Affine {
  let t = Affine::translate(num(a, "x"), num(a, "y"))
  if target.tag == "symbol" && target.attrs.contains("viewBox") {
    let v = target.viewport
    let d : VectorRect = {
      x: 0,
      y: 0,
      w: num(a, "width", fallback=v.w),
      h: num(a, "height", fallback=v.h),
    }
    t.multiply(viewport(v, d, attr(target.attrs, "preserveAspectRatio")))
  } else {
    t
  }
}
