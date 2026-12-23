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
priv struct Sweep {
  rows : FixedArray[Array[Boundary]?]
}

///|
fn Sweep::new(c : Canvas) -> Sweep {
  for row in c.rows {
    if row is Some(r) {
      r.clear()
    }
  }
  { rows: c.rows, }
}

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
fn Sweep::add(
  s : Sweep,
  c : Canvas,
  points : Array[Point],
  from? : Point,
) -> Unit {
  guard points.last() is Some(last) else { return }
  let m = c.state.matrix
  let height = c.bitmap.height_px
  let mut p = m.map(from.unwrap_or(last))
  for v in points {
    let q = m.map(v)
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
      return
    }
    let slope = (b.x - a.x) / (b.y - a.y)
    let e : Boundary = { a, b, step, slope, x: 0, }
    for y in a.y.to_int().max(0)..<b.y.ceil().to_int().min(height) {
      match s.rows[y] {
        None => s.rows[y] = Some([e])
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
}

///|
fn Sweep::finish(s : Sweep, c : Canvas, rule : FillRule) -> Unit {
  let active : Array[Boundary] = []
  for index, entry in s.rows {
    guard entry is Some(edges) else { continue }
    if edges.is_empty() {
      continue
    }
    if edges.length() > SparseLimit {
      c.fold_row(index, rule)
      continue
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
        continue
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
        c.coverage.fill(0, start=index * stride, end=(index + 1) * stride)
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
          c.edge_part(
            index,
            e.a,
            e.slope,
            y,
            next,
            if was {
              -1.0
            } else {
              1.0
            },
          )
        }
      }
      y = next
    }
  }
}

///|
fn Canvas::fold_row(c : Canvas, index : Int32, rule : FillRule) -> Unit {
  if rule is NonZero {
    return
  }
  let base = index * (c.bitmap.width_px + 1)
  let mut sum = 0.0
  let mut prev = 0.0
  for x in c.lo[index]..<(c.hi[index] + 2).min(c.bitmap.width_px + 1) {
    sum += c.coverage[base + x]
    let t = sum.abs()
    let v = 1.0 - (t - 2.0 * (t / 2).floor() - 1).abs()
    c.coverage[base + x] = v - prev
    prev = v
  }
}
