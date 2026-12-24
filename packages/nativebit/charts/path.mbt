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

///|
/// Bound recursion and scan cost by reducing at most 32 edges at a time.
/// Preserve reversals and every sample farther than a quarter pixel from its chord.
fn simplified(
  pts : Array[@vector.Point],
  scale : Double,
) -> Array[@vector.Point] {
  guard pts.length() > 4 else { return pts }
  let out = [pts[0]]
  let tol = 0.25 / scale.max(1)
  fn span(i : Int32, j : Int32) -> Unit {
    let a = pts[i]
    let b = pts[j]
    let dx = b.x - a.x
    let dy = b.y - a.y
    let length2 = dx * dx + dy * dy
    let mut best = tol * tol * length2
    let mut split = i
    for k in (i + 1)..<j {
      let p = pts[k]
      let cross = (p.x - a.x) * dy - (p.y - a.y) * dx
      let along = (p.x - a.x) * dx + (p.y - a.y) * dy
      // A closed ring has a zero-length chord. Always subdivide it.
      if length2 == 0 ||
        along < 0 ||
        along > length2 ||
        (p.y - pts[k - 1].y) * (pts[k + 1].y - p.y) < 0 ||
        (p.x - pts[k - 1].x) * (pts[k + 1].x - p.x) < 0 {
        split = k
        break
      }
      if cross * cross > best {
        best = cross * cross
        split = k
      }
    }
    if split == i {
      out.push(b)
    } else {
      span(i, split)
      span(split, j)
    }
  }
  let last = pts.length() - 1
  for i = 0; i < last; i = i + 32 {
    span(i, (i + 32).min(last))
  }
  out
}
