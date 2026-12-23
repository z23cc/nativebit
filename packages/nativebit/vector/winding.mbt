///|
priv struct Boundary {
  a : Point
  b : Point
  slope : Double
  step : Int32
  mut x : Double
}

///|
fn Boundary::at(e : Boundary, y : Double) -> Double {
  e.a.x + (y - e.a.y) * e.slope
}

///|
fn inside(w : Int32, rule : FillRule) -> Bool {
  match rule {
    NonZero => w != 0
    EvenOdd => w % 2 != 0
  }
}

///|
fn Canvas::boundaries(
  c : Canvas,
  paths : Array[Contour],
  rule : FillRule,
) -> Unit {
  // Integrating winding first would turn two identical half-pixels into one
  // solid pixel. Split at vertices and crossings, then integrate transitions.
  let edges : Array[Boundary] = []
  let m = c.state.matrix
  let height = c.bitmap.height_px.to_double()
  for path in paths {
    guard path.points.last() is Some(last) else { continue }
    let mut p = m.map(last)
    for v in path.points {
      let q = m.map(v)
      let (a, b, step) = if p.y < q.y { (p, q, 1) } else { (q, p, -1) }
      if b.y - a.y > 1.0e-12 && b.y > 0 && a.y < height {
        edges.push({ a, b, step, slope: (b.x - a.x) / (b.y - a.y), x: 0, })
      }
      p = q
    }
  }
  edges.sort_by((l, r) => l.a.y.compare(r.a.y))
  let active : Array[Boundary] = []
  let mut i = 0
  let mut y = 0.0
  let mut work = 0
  while y < height {
    active.retain(e => e.b.y > y)
    if active.is_empty() {
      if i == edges.length() {
        break
      }
      y = y.max(edges[i].a.y)
    }
    while i < edges.length() && edges[i].a.y <= y {
      active.push(edges[i])
      i += 1
    }
    let mut next = if i < edges.length() { edges[i].a.y } else { height }
    work += active.length()
    if work > 4000000 {
      break
    }
    for e in active {
      next = next.min(e.b.y)
      e.x = e.at(y)
    }
    active.sort_by((l, r) => {
      let d = l.x.compare(r.x)
      if d == 0 {
        l.slope.compare(r.slope)
      } else {
        d
      }
    })
    let mut reorder = false
    for j in 1..<active.length() {
      let l = active[j - 1]
      let r = active[j]
      if l.slope > r.slope {
        let cross = y + (r.x - l.x) / (l.slope - r.slope)
        if cross > y + 1.0e-10 {
          next = next.min(cross)
        } else {
          reorder = true
        }
      }
    }
    let mid = (y + next) / 2
    if reorder {
      active.sort_by((l, r) => l.at(mid).compare(r.at(mid)))
    }
    let mut w = 0
    for e in active {
      let was = inside(w, rule)
      w += e.step
      if was != inside(w, rule) {
        let a = pt(e.x, y)
        let b = pt(e.at(next), next)
        if was {
          c.edge(b, a)
        } else {
          c.edge(a, b)
        }
      }
    }
    y = next
  }
}
