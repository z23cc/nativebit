///|
test "stroke caps add zero, two squares or two semicircles" {
  let p = @vector.Path::new()
  p.move_to(12, 12)
  p.line_to(44, 12)
  let strip = 32.0 * 16
  let disk = 3.141592653589793 * 8 * 8
  for cap in [@vector.Cap::Butt, Square, Round] {
    let c = surface(56, 24)
    c.stroke(p, white(), @vector.StrokeStyle::new(16, cap~))
    let extra = area(c.bitmap) - strip
    match cap {
      Butt => assert_eq(extra, 0.0)
      Square => assert_eq(extra, 256.0)
      // Allow 1% of the curved part for flattening arcs to chords.
      Round => near(extra, disk, disk * 0.01)
    }
  }
}

///|
test "right angle joins add a square, triangle or quarter disk on either side" {
  let sector = 3.141592653589793 * 8 * 8 / 4
  for y in [4.0, 68.0] {
    let p = @vector.Path::new()
    p.move_to(12, 36)
    p.line_to(44, 36)
    p.line_to(44, y)
    for join in [@vector.Join::Miter, Bevel, Round] {
      let c = surface(56, 72)
      c.stroke(p, white(), @vector.StrokeStyle::new(16, cap=Butt, join~))
      // The two strips share an 8 by 8 square on the inside.
      let extra = area(c.bitmap) - (2 * 32 * 16 - 8 * 8)
      match join {
        Miter => assert_eq(extra, 64.0)
        Bevel => near(extra, 32, 1.0 / 255)
        Round => near(extra, sector, sector * 0.01)
      }
    }
    let c = surface(56, 72)
    c.stroke(
      p,
      white(),
      @vector.StrokeStyle::new(16, cap=Butt, join=Miter, miter_limit=1),
    )
    near(area(c.bitmap), 992, 1.0 / 255)
  }
}

///|
test "dash phase wraps in either direction and continues over vertices" {
  let p = @vector.Path::new()
  p.move_to(0, 0.5)
  p.line_to(6, 0.5)
  p.line_to(15, 0.5)
  for phase in [0.0, 1.0, -1.0, 6.0, -6.0] {
    let c = surface(15, 1)
    c.stroke(
      p,
      white(),
      @vector.StrokeStyle::new(1, cap=Butt, dash=[3, 2], dash_offset=phase),
    )
    let expected = if phase == 0 {
      "###..###..###.."
    } else if phase > 0 {
      "##..###..###..#"
    } else {
      ".###..###..###."
    }
    assert_eq(alpha_grid(c.bitmap), expected)
  }
}

///|
fn check_color(
  b : @vector.Bitmap,
  x : Int32,
  y : Int32,
  color : @nb.Color,
) -> Unit raise {
  let i = y * b.stride + 4 * x
  assert_eq(b.bytes[i].to_int(), color.b())
  assert_eq(b.bytes[i + 1].to_int(), color.g())
  assert_eq(b.bytes[i + 2].to_int(), color.r())
  assert_eq(b.bytes[i + 3].to_int(), color.a())
}

///|
test "linear, radial and conic gradients sample their exact end stops" {
  let a = @nb.Color::rgb(230, 34, 6)
  let b = @nb.Color::rgb(10, 96, 248)
  let stops : Array[@vector.Stop] = [
    { offset: 0, color: a, },
    { offset: 1, color: b, },
  ]
  let p = @vector.Path::new()
  p.rect({ x: 0, y: 0, w: 7, h: 3, })
  let origin : @vector.Point = { x: 1.5, y: 1.5, }
  let linear = @vector.Paint::Linear(origin, { x: 5.5, y: 1.5, }, stops, Pad)
  let radial = @vector.Paint::Radial(origin, 4, origin, stops, Pad)
  for paint in [linear, radial] {
    let c = surface(7, 3)
    c.fill(p, paint)
    check_color(c.bitmap, 1, 1, a)
    check_color(c.bitmap, 3, 1, @nb.Color::rgb(120, 65, 127))
    check_color(c.bitmap, 5, 1, b)
    check_color(c.bitmap, 6, 1, b)
  }
  let c = surface(7, 3)
  c.fill(p, Conic(origin, 0, [stops[0], { offset: 0.75, color: b, }], Pad))
  check_color(c.bitmap, 2, 1, a)
  check_color(c.bitmap, 1, 0, b)
}

///|
test "overlapping nonzero contours keep coverage in range before opacity" {
  let p = @vector.Path::new()
  for i in 0..<5 {
    p.rect({ x: i.to_double(), y: 0, w: 6, h: 2, })
  }
  let c = surface(11, 2)
  c.set_opacity(0.4)
  c.fill(p, white())
  for x in 0..<10 {
    assert_eq(alpha(c.bitmap, x, 0), 102)
  }
  assert_eq(alpha(c.bitmap, 10, 0), 0)
}

///|
test "affine composition and inverse round trip points and a closed curve" {
  let a = @vector.Affine::translate(-10.5, 8).multiply(
    @vector.Affine::rotate(0.9),
  )
  let b = @vector.Affine::skew(0.2, -0.3).multiply(
    @vector.Affine::scale(-3, 0.75),
  )
  let m = a.multiply(b)
  let inv = m.invert().unwrap()
  assert_true(@vector.Affine::scale(0, 2).invert() is None)
  for (x, y) in [(0.0, 0.0), (-10.0, 4.0), (13.5, -7.75)] {
    let t = b.apply(x, y)
    let expected = a.apply(t.x, t.y)
    let q = m.apply(x, y)
    near(q.x, expected.x, 1.0e-10)
    near(q.y, expected.y, 1.0e-10)
    let r = inv.apply(q.x, q.y)
    near(r.x, x, 1.0e-10)
    near(r.y, y, 1.0e-10)
  }
  let p = @vector.Path::new()
  p.move_to(1, 2)
  p.cubic_to(2, 6, 8, 9, 10, 3)
  p.line_to(7, 1)
  p.close()
  let before = p.flatten(0.05)[0]
  let after = p.transform(m).transform(inv).flatten(0.05)[0]
  assert_true(after.closed)
  assert_eq(before.points.length(), after.points.length())
  for i, q in before.points {
    near(after.points[i].x, q.x, 1.0e-10)
    near(after.points[i].y, q.y, 1.0e-10)
  }
}
