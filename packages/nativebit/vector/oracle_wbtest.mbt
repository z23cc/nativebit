///|
/// Independent crossing oracle at 16×16 sample centers per pixel.
fn sample_grid(
  pts : Array[Point],
  rule : FillRule,
  size : Int32,
) -> FixedArray[Int32] {
  let grid = FixedArray::make(size * size, 0)
  let changes = FixedArray::make(size * 16 + 1, 0)
  for sy in 0..<(size * 16) {
    let y = (sy.to_double() + 0.5) / 16
    let mut a = pts[pts.length() - 1]
    for b in pts {
      if (a.y > y) != (b.y > y) {
        let x = a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y)
        let k = (x * 16 - 0.5).ceil().to_int().clamp(min=0, max=size * 16)
        changes[k] += if b.y > a.y { 1 } else { -1 }
      }
      a = b
    }
    let mut w = 0
    for i in 0..<(size * 16) {
      w += changes[i]
      changes[i] = 0
      if (if rule is EvenOdd { w % 2 != 0 } else { w != 0 }) {
        grid[sy / 16 * size + i / 16] += 1
      }
    }
  }
  grid
}

///|
fn check_polygon(
  pts : Array[Point],
  rule : FillRule,
  size : Int32,
) -> Unit raise {
  let p = Path::new()
  p.move_to(pts[0].x, pts[0].y)
  for i in 1..<pts.length() {
    p.line_to(pts[i].x, pts[i].y)
  }
  p.close()
  let b = try! Bitmap::new(size, size)
  Canvas::new(b).fill(p, Solid(@nb.Color::rgb(0, 0, 0)), rule~)
  for i, n in sample_grid(pts, rule, size) {
    let d = (b.bytes[i * 4 + 3].to_int().to_double() / 255 - n.to_double() / 256).abs()
    if d > 0.15 {
      fail("coverage error \{d} at pixel \{i}")
    }
  }
}

///|
test "600 crossing polygons match 16x16 coverage" {
  let mut seed = 12345
  let rnd = fn() -> Double {
    seed = seed * 1103515245 + 12345
    ((seed >> 8) & 0xffff).to_double() / 65536
  }
  let size = 48
  let total = 600
  for t in 0..<total {
    let n = 5 + (rnd() * 8).to_int()
    let pts : Array[Point] = []
    for _ in 0..<n {
      pts.push({ x: rnd() * 48, y: rnd() * 48, })
    }
    let rule : FillRule = if t % 2 == 0 { NonZero } else { EvenOdd }
    check_polygon(pts, rule, size)
  }
}

///|
test "stars under both winding rules match 16x16 coverage" {
  for n in [5, 7, 9, 11, 13] {
    let pts : Array[Point] = []
    for i in 0..<n {
      let a = 0.1 +
        2.0 * Pi * i.to_double() * ((n - 1) / 2).to_double() / n.to_double()
      pts.push(pt(100 + 90 * @math.cos(a), 100 + 90 * @math.sin(a)))
    }
    for rule in [FillRule::NonZero, EvenOdd] {
      check_polygon(pts, rule, 200)
    }
  }
}

///|
/// With round caps and joins a stroke is every point within half its width of the line, whatever
/// the line does. `line` is the path in short straight steps, sampled 4×4 per pixel.
fn check_stroke(
  p : Path,
  line : Array[Point],
  width : Double,
  size : Int32,
) -> Unit raise {
  let b = try! Bitmap::new(size, size)
  Canvas::new(b).stroke(
    p,
    Solid(@nb.Color::rgb(0, 0, 0)),
    StrokeStyle::new(width, cap=Round, join=Round),
  )
  let distance = (q : Point, j : Int32) => {
    let a = line[j - 1]
    let d = line[j].sub(a)
    let len = d.dot(d)
    let t = if len == 0.0 {
      0.0
    } else {
      (q.sub(a).dot(d) / len).clamp(min=0, max=1)
    }
    q.sub(a.add(d.mul(t))).norm()
  }
  for i in 0..<(size * size) {
    let x = (i % size).to_double()
    let y = (i / size).to_double()
    // No sample is farther than this from the middle, so one distance settles all but the rim.
    let reach = 0.54
    let near = []
    let mut hit = 0
    for j in 1..<line.length() {
      let far = distance(pt(x + 0.5, y + 0.5), j) - width / 2
      if far <= -reach {
        hit = 16
        break
      }
      if far <= reach {
        near.push(j)
      }
    }
    if hit == 0 && !near.is_empty() {
      for s in 0..<16 {
        let q = pt(
          x + ((s % 4).to_double() + 0.5) / 4,
          y + ((s / 4).to_double() + 0.5) / 4,
        )
        if near.iter().any(j => distance(q, j) <= width / 2) {
          hit += 1
        }
      }
    }
    let d = b.bytes[i * 4 + 3].to_int().to_double() / 255 - hit.to_double() / 16
    if d.abs() > 0.35 {
      fail("coverage error \{d} at pixel \{i}, width \{width}")
    }
  }
}

///|
test "strokes of crossing lines and tight curves cover all within half their width" {
  let mut seed = 777
  let rnd = fn() -> Double {
    seed = seed * 1103515245 + 12345
    ((seed >> 8) & 0xffff).to_double() / 65536
  }
  for t in 0..<360 {
    let span = [4.0, 10.0, 30.0][t % 3]
    let width = [1.5, 4.0, 9.0][t / 3 % 3]
    let closed = t / 9 % 2 == 0
    let curved = t / 18 % 2 == 0
    let next = () => {
      pt(24.0 + (rnd() - 0.5) * span, 24.0 + (rnd() - 0.5) * span)
    }
    let start = next()
    let p = Path::new()
    p.move_to(start.x, start.y)
    let line = [start]
    // Few enough curves for every pixel row to stay under `SparseLimit` edges.
    let steps = if curved { 3.0 } else { 6.0 }
    for _ in 0..<(1 + (rnd() * steps).to_int()) {
      let a = line[line.length() - 1]
      let d = next()
      if curved {
        let b = next()
        let c = next()
        p.cubic_to(b.x, b.y, c.x, c.y, d.x, d.y)
        for i in 1..<41 {
          let u = i.to_double() / 40
          let v = 1.0 - u
          line.push(
            a
            .mul(v * v * v)
            .add(b.mul(v * v * u * 3))
            .add(c.mul(v * u * u * 3))
            .add(d.mul(u * u * u)),
          )
        }
      } else {
        p.line_to(d.x, d.y)
        line.push(d)
      }
    }
    if closed {
      p.close()
      line.push(start)
    }
    check_stroke(p, line, width, 48)
  }
}
