///|
fn stroke_runs(p : Path, scale : Double) -> Array[Run] {
  let runs : Array[Run] = []
  let r = RunReader::new(p, scale)
  while !r.is_done() {
    if r.next() is Some(run) {
      runs.push(run)
    }
  }
  runs
}

///|
fn check_corners(
  run : Run,
  scale : Double,
  start : Point,
  first : Point,
  end : Point,
  last : Point,
) -> Unit raise {
  for cap in [Cap::Square, Butt] {
    let style = StrokeStyle::new(22, cap~)
    let extension = if cap is Square { 11.0 } else { 0.0 }
    for reverse in [false, true] {
      let out = []
      ignore(side(out, run, reverse, style, scale, 0, 1000000))
      let sign = if reverse { -11.0 } else { 11.0 }
      let a = start.sub(first.mul(extension)).add(first.left().mul(sign))
      let b = end.add(last.mul(extension)).add(last.left().mul(sign))
      let i = out.length() - 1
      let d0 = out[if reverse { i } else { 0 }].sub(a).norm() * scale
      let d1 = out[if reverse { 0 } else { i }].sub(b).norm() * scale
      assert_true(
        d0 < 0.05 && d1 < 0.05,
        msg="cap errors \{d0}, \{d1} at \{scale}x",
      )
    }
  }
}

///|
test "analytic cap corners for quadratic, cubic, arc and degenerate controls" {
  let q = Path::new()
  q.move_to(440, 260)
  q.quad_to(500, 260, 500, 310)
  q.quad_to(500, 360, 560, 360)
  let c = Path::new()
  c.move_to(10, 20)
  c.cubic_to(30, 20, 70, 90, 70, 100)
  let arc = Path::new()
  arc.arc(0, 0, 60, 0, Pi / 2)
  let deg = Path::new()
  deg.move_to(0, 0)
  deg.cubic_to(0, 0, 30, 0, 30, 40)
  deg.cubic_to(30, 80, 90, 80, 90, 80)
  for scale in [1.0, 2.0, 8.0] {
    let k = Affine::scale(scale, scale).size()
    check_corners(
      stroke_runs(q, k)[0],
      scale,
      pt(440, 260),
      pt(1, 0),
      pt(560, 360),
      pt(1, 0),
    )
    check_corners(
      stroke_runs(c, k)[0],
      scale,
      pt(10, 20),
      pt(1, 0),
      pt(70, 100),
      pt(0, 1),
    )
    check_corners(
      stroke_runs(arc, k)[0],
      scale,
      pt(60, 0),
      pt(0, 1),
      pt(0, 60),
      pt(-1, 0),
    )
    check_corners(
      stroke_runs(deg, k)[0],
      scale,
      pt(0, 0),
      pt(1, 0),
      pt(90, 80),
      pt(1, 0),
    )
  }
}

///|
test "dash cut in a quadratic uses the tangent at arc length" {
  let p = Path::new()
  p.move_to(0, 0)
  p.quad_to(50, 100, 100, 0)
  // Integral of sqrt(100^2 + (200 - 400t)^2) from 0 to 0.3.
  let style = StrokeStyle::new(22, dash=[51.982541201796536, 200])
  for scale in [1.0, 2.0, 8.0] {
    let run = stroke_runs(p, Affine::scale(scale, scale).size())[0]
    guard Dasher::new(run, style, scale) is Some(d) else {
      fail("the dash was refused")
    }
    guard d.next() is Some(runs) else { fail("the dash takes two steps") }
    let run = runs[0]
    check_corners(
      run,
      scale,
      pt(0, 0),
      pt(1, 2).mul(1.0 / 5.0.sqrt()),
      pt(30, 42),
      pt(5, 4).mul(1.0 / 41.0.sqrt()),
    )
  }
}

///|
test "curve join uses both analytic tangents at a sharp vertex" {
  let path = Path::new()
  path.move_to(0, 0)
  path.quad_to(10, 50, 50, 50)
  path.cubic_to(50, 80, 70, 90, 100, 90)
  for scale in [1.0, 2.0, 8.0] {
    let run = stroke_runs(path, Affine::scale(scale, scale).size())[0]
    let out = []
    ignore(side(out, run, true, StrokeStyle::new(22), scale, 0, 1000000))
    assert_true(out.any(p => p.sub(pt(61, 39)).norm() * scale < 0.05))
  }
}

///|
test "oppositely directed crossing strokes keep the crossing filled" {
  let p = Path::new()
  p.move_to(1, 1)
  p.line_to(19, 19)
  p.line_to(19, 1)
  p.line_to(1, 19)
  let b = try! Bitmap::new(20, 20)
  Canvas::new(b).stroke(p, Solid(@nb.Color::rgb(0, 0, 0)), StrokeStyle::new(4))
  for y in 9..<11 {
    for x in 9..<11 {
      assert_eq(b.bytes[y * b.stride + x * 4 + 3].to_int(), 255)
    }
  }
}

///|
test "angled opaque gradient spans agree with per pixel shading in either direction" {
  let p = Path::new()
  p.rect({ x: 2, y: 1, w: 32, h: 14, })
  let stops : Array[Stop] = [
    { offset: 0.1, color: @nb.Color::rgb(16, 88, 254), },
    { offset: 0.5, color: @nb.Color::rgb(234, 6, 32), },
    { offset: 0.9, color: @nb.Color::rgb(180, 94, 2), },
  ]
  for x in [4.0, 30.0] {
    let paint = Paint::Linear(pt(x, 3), pt(34 - x, 12), stops, Pad)
    let b = try! Bitmap::new(36, 16)
    Canvas::new(b).fill(p, paint)
    let sample = shader(paint, Affine::identity())
    for y in 1..<15 {
      for i in 2..<34 {
        let p = sample(i.to_double() + 0.5, y.to_double() + 0.5)
        let k = y * b.stride + i * 4
        for j, v in [p.b, p.g, p.r, p.a] {
          assert_true(
            (b.bytes[k + j].to_int().to_double() - v).abs() < 0.500001,
          )
        }
      }
    }
  }
}
