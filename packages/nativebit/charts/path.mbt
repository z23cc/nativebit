///|
/// Solve the tridiagonal system for the first Bézier controls of a natural spline.
fn controls(v : Array[Double]) -> Array[Double] {
  let n = v.length() - 1
  let d = Array::make(n, 0.0)
  let c = Array::make(n, 0.0)
  d[0] = 2
  c[0] = v[0] + 2 * v[1]
  for i in 1..<n {
    let last = i == n - 1
    let k = (if last { 2.0 } else { 1.0 }) / d[i - 1]
    d[i] = (if last { 7.0 } else { 4.0 }) - k
    c[i] = (if last { 8 * v[i] + v[i + 1] } else { 4 * v[i] + 2 * v[i + 1] }) -
      k * c[i - 1]
  }
  c[n - 1] = c[n - 1] / d[n - 1]
  for i = n - 2; i >= 0; i = i - 1 {
    c[i] = (c[i] - c[i + 1]) / d[i]
  }
  c
}

///|
fn trace_path(
  path : @vector.Path,
  pts : Array[@vector.Point],
  curve : Curve,
  back~ : Bool = false,
) -> Unit {
  let n = pts.length() - 1
  if n < 0 {
    return
  }
  if back {
    path.line_to(pts[0].x, pts[0].y)
  } else {
    path.move_to(pts[0].x, pts[0].y)
  }
  if curve is Natural && n >= 2 {
    let x = controls(pts.map(p => p.x))
    let y = controls(pts.map(p => p.y))
    for i in 0..<n {
      let p = pts[i + 1]
      let bx = if i + 1 == n { (p.x + x[i]) / 2 } else { 2 * p.x - x[i + 1] }
      let by = if i + 1 == n { (p.y + y[i]) / 2 } else { 2 * p.y - y[i + 1] }
      path.cubic_to(x[i], y[i], bx, by, p.x, p.y)
    }
  } else {
    for i in 1..<(n + 1) {
      let p = pts[i]
      if curve is Step {
        if back {
          path.line_to(pts[i - 1].x, p.y)
        } else {
          path.line_to(p.x, pts[i - 1].y)
        }
      }
      path.line_to(p.x, p.y)
    }
  }
}

///|
/// Keep endpoints and vertical extrema in source order in each device column.
fn envelope(pts : Array[@vector.Point], scale : Double) -> Array[@vector.Point] {
  let out = []
  let mut i = 0
  while i < pts.length() {
    let col = (pts[i].x * scale).floor()
    let mut j = i + 1
    let mut low = i
    let mut high = i
    while j < pts.length() && (pts[j].x * scale).floor() == col {
      if pts[j].y < pts[low].y {
        low = j
      }
      if pts[j].y > pts[high].y {
        high = j
      }
      j += 1
    }
    out.push(pts[i])
    for k in [low.min(high), low.max(high)] {
      if k > i && k < j - 1 {
        out.push(pts[k])
      }
    }
    if j > i + 1 {
      out.push(pts[j - 1])
    }
    i = j
  }
  out
}
