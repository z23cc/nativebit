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
const SparseLimit = 128

///|
fn Boundary::deposit(e : Boundary, c : Canvas, y : Int32) -> Unit {
  c.edge_part(
    y,
    e.a,
    e.slope,
    e.a.y.max(y.to_double()),
    e.b.y.min(y.to_double() + 1),
    e.step.to_double(),
  )
}

///|
/// Add the edges to `points` from number `start` on, beginning at the last point or at `from`. A
/// canvas with a budget stops after a step of work. The answer is where to go on.
fn Canvas::add_edges(
  c : Canvas,
  points : Array[Point],
  from? : Point,
  start~ : Int32 = 0,
) -> Int32 {
  let count = points.length()
  guard start < count && points.last() is Some(last) else { return count }
  let m = c.state.matrix
  let height = c.bitmap.height_px
  c.ready()
  let rows = c.raster.rows
  let mut p = m.map(
    if start > 0 {
      points[start - 1]
    } else {
      from.unwrap_or(last)
    },
  )
  let stop = match c.work {
    Some(work) => work.left - StepUnits
    None => 0L
  }
  for i in start..<count {
    if c.work is Some(work) && work.left < stop {
      return i
    }
    let q = m.map(points[i])
    let (a, b, step) = if p.y < q.y { (p, q, 1) } else { (q, p, -1) }
    p = q
    if b.y - a.y <= 1.0e-12 {
      continue
    }
    if c.work is Some(_) &&
      !c.spend(
        16 +
        ((b.y - a.y).min(height.to_double()) * 4 +
        (b.x - a.x).abs().min(c.bitmap.width_px.to_double())).to_int(),
      ) {
      return count
    }
    let slope = (b.x - a.x) / (b.y - a.y)
    let e : Boundary = { a, b, step, slope, x: 0, }
    let top = a.y.to_int().max(0)
    let bottom = b.y.ceil().to_int().min(height)
    c.raster.touch(top, bottom)
    for y in top..<bottom {
      match rows[y] {
        None => rows[y] = Some([e])
        Some(row) =>
          if row.length() > SparseLimit {
            e.deposit(c, y)
          } else if row.length() < SparseLimit {
            row.push(e)
          } else {
            for old in row {
              old.deposit(c, y)
            }
            row.push(e)
            e.deposit(c, y)
          }
      }
    }
  }
  count
}

///|
/// Work out the coverage from row `top` on. A canvas with a budget stops after a step of work. The
/// answer is where to go on.
fn Canvas::finish_rows(
  c : Canvas,
  rule : FillRule,
  top : Int32,
  bottom : Int32,
) -> Int32 {
  let active : Array[Boundary] = []
  let stop = match c.work {
    Some(work) => work.left - StepUnits
    None => 0L
  }
  for index in top..<bottom {
    if c.work is Some(work) && work.left < stop {
      return index
    }
    if c.raster.rows[index] is Some(edges) && !edges.is_empty() {
      c.finish_row(rule, index, edges, active)
      edges.clear()
    }
  }
  bottom
}

///|
fn Canvas::finish_row(
  c : Canvas,
  rule : FillRule,
  index : Int32,
  edges : Array[Boundary],
  active : Array[Boundary],
) -> Unit {
  if edges.length() > SparseLimit {
    c.fold_row(index, rule)
    return
  }
  if edges.length() == 2 {
    let a = edges[0]
    let b = edges[1]
    let top = index.to_double()
    let bottom = top + 1
    if a.a.y <= top &&
      b.a.y <= top &&
      a.b.y >= bottom &&
      b.b.y >= bottom &&
      (a.at(top) - b.at(top)) * (a.at(bottom) - b.at(bottom)) >= 0 {
      a.deposit(c, index)
      b.deposit(c, index)
      return
    }
  }
  let mut y = index.to_double()
  let bottom = y + 1
  let mut events = 0
  while y < bottom {
    events += 1
    // Near-parallel edges can repeatedly round to the same crossing.
    // Reintegrate this entire row by area rather than leaving a partial result.
    if events > 8 * edges.length() + 4 {
      let stride = c.bitmap.width_px + 1
      c.raster.coverage.fill(0, start=index * stride, end=(index + 1) * stride)
      for e in edges {
        e.deposit(c, index)
      }
      c.fold_row(index, rule)
      break
    }
    let mut next = bottom
    active.clear()
    for e in edges {
      if e.a.y > y {
        next = next.min(e.a.y)
      } else if e.b.y > y {
        e.x = e.at(y)
        active.push(e)
        next = next.min(e.b.y)
      }
    }
    // Order just below the event before looking for the next crossing.
    for j in 1..<active.length() {
      let r = active[j]
      let key = r.x + r.slope * 1.0e-10
      let mut k = j
      while k > 0 {
        let l = active[k - 1]
        let t = l.x + l.slope * 1.0e-10
        if t < key || (t == key && l.slope <= r.slope) {
          break
        }
        active[k] = l
        k -= 1
      }
      if k != j {
        active[k] = r
      }
    }
    for j in 1..<active.length() {
      let l = active[j - 1]
      let r = active[j]
      if l.slope > r.slope {
        let cross = y + (r.x - l.x) / (l.slope - r.slope)
        if cross > y + 1.0e-10 {
          next = next.min(cross)
        }
      }
    }
    let mut w = 0
    for e in active {
      let was = inside(w, rule)
      w += e.step
      if was != inside(w, rule) {
        c.edge_part(index, e.a, e.slope, y, next, if was { -1.0 } else { 1.0 })
      }
    }
    y = next
  }
  ignore(c.spend(events * edges.length() * 2))
}

///|
fn Canvas::fold_row(c : Canvas, index : Int32, rule : FillRule) -> Unit {
  if rule is NonZero {
    return
  }
  let { lo, hi, coverage, .. } = c.raster
  let base = index * (c.bitmap.width_px + 1)
  let mut sum = 0.0
  let mut prev = 0.0
  for x in lo[index]..<(hi[index] + 2).min(c.bitmap.width_px + 1) {
    sum += coverage[base + x]
    let t = sum.abs()
    let v = 1.0 - (t - 2.0 * (t / 2).floor() - 1).abs()
    coverage[base + x] = v - prev
    prev = v
  }
}
