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
