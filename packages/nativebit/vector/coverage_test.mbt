///|
fn surface(w : Int32, h : Int32) -> @vector.Canvas {
  @vector.Canvas::new(try! @vector.Bitmap::new(w, h))
}

///|
fn white() -> @vector.Paint {
  Solid(@nb.Color::rgb(255, 255, 255))
}

///|
fn alpha(b : @vector.Bitmap, x : Int32, y : Int32) -> Int32 {
  b.bytes[y * b.stride + x * 4 + 3].to_int()
}

///|
fn area(b : @vector.Bitmap) -> Double {
  let mut sum = 0
  for y in 0..<b.height_px {
    for x in 0..<b.width_px {
      sum += alpha(b, x, y)
    }
  }
  sum.to_double() / 255.0
}

///|
fn near(actual : Double, expected : Double, tolerance : Double) -> Unit raise {
  assert_true(
    (actual - expected).abs() <= tolerance + 1.0e-10,
    msg="expected \{expected} ± \{tolerance}, got \{actual}",
  )
}

///|
fn alpha_grid(b : @vector.Bitmap) -> String {
  let s = StringBuilder()
  for y in 0..<b.height_px {
    if y > 0 {
      s.write_string("\n")
    }
    for x in 0..<b.width_px {
      s.write_string(
        match alpha(b, x, y) {
          0 => "."
          255 => "#"
          127 | 128 => "+"
          _ => "?"
        },
      )
    }
  }
  s.to_string()
}

///|
fn overlap(start : Double, length : Double, i : Int32) -> Double {
  let a = i.to_double()
  ((start + length).min(a + 1) - start.max(a)).max(0)
}

///|
test "fractional rectangles match pixel intersections and conserve area to 1/255" {
  let rects : Array[@vector.VectorRect] = [
    { x: 0.5, y: 1.5, w: 7, h: 5, },
    { x: 2.25, y: 1.75, w: 4.5, h: 3.5, },
    { x: 1.1, y: 0.3, w: 8.4, h: 6.2, },
    { x: 2.125, y: 3.625, w: 0.25, h: 0.25, },
    { x: 4.875, y: 0.125, w: 0.25, h: 7.5, },
  ]
  for r in rects {
    let c = surface(12, 9)
    let p = @vector.Path::new()
    p.rect(r)
    c.fill(p, white())
    for y in 0..<9 {
      for x in 0..<12 {
        let coverage = overlap(r.x, r.w, x) * overlap(r.y, r.h, y)
        let a = alpha(c.bitmap, x, y)
        near(a.to_double(), coverage * 255, 1)
        if coverage == 0 || coverage == 1 {
          assert_eq(a, (coverage * 255).to_int())
        }
      }
    }
    near(area(c.bitmap), r.w * r.h, 1.0 / 255)
  }
}

///|
test "adjacent triangles partition diagonal pixels and fill without seams" {
  let left = @vector.Path::new()
  let right = @vector.Path::new()
  let both = @vector.Path::new()
  for p in [left, both] {
    p.move_to(0, 0)
    p.line_to(4, 0)
    p.line_to(0, 4)
    p.close()
  }
  for p in [right, both] {
    p.move_to(0, 4)
    p.line_to(4, 0)
    p.line_to(4, 4)
    p.close()
  }
  let a = surface(4, 4)
  let b = surface(4, 4)
  a.fill(left, white())
  b.fill(right, white())
  inspect(alpha_grid(a.bitmap), content="###+\n##+.\n#+..\n+...")
  inspect(alpha_grid(b.bitmap), content="...+\n..+#\n.+##\n+###")
  for y in 0..<4 {
    for x in 0..<4 {
      near((alpha(a.bitmap, x, y) + alpha(b.bitmap, x, y)).to_double(), 255, 1)
    }
  }
  for rule in [@vector.FillRule::NonZero, EvenOdd] {
    let c = surface(4, 4)
    c.fill(both, white(), rule~)
    assert_eq(area(c.bitmap), 16.0)
  }
}

///|
test "winding and containment agree for nested contours of either orientation" {
  for reversed in [true, false] {
    let p = @vector.Path::new()
    p.rect({ x: 0, y: 0, w: 6, h: 5, })
    if reversed {
      p.move_to(1, 1)
      p.line_to(1, 4)
      p.line_to(5, 4)
      p.line_to(5, 1)
      p.close()
    } else {
      p.rect({ x: 1, y: 1, w: 4, h: 3, })
    }
    for rule in [@vector.FillRule::NonZero, EvenOdd] {
      let hole = reversed || rule is EvenOdd
      let c = surface(6, 5)
      c.fill(p, white(), rule~)
      assert_eq(p.contains(3, 2, rule), !hole)
      assert_true(p.contains(0.5, 2, rule))
      if hole {
        inspect(
          alpha_grid(c.bitmap),
          content="######\n#....#\n#....#\n#....#\n######",
        )
      } else {
        assert_eq(area(c.bitmap), 30.0)
      }
    }
  }
}

///|
test "coincident fractional contours preserve nonzero coverage and cancel by parity" {
  let p = @vector.Path::new()
  for _ in 0..<2 {
    p.rect({ x: 0.5, y: 0, w: 3, h: 2, })
  }
  let c = surface(4, 2)
  c.fill(p, white(), rule=EvenOdd)
  assert_eq(area(c.bitmap), 0.0)
  c.fill(p, white(), rule=NonZero)
  inspect(alpha_grid(c.bitmap), content="+##+\n+##+")
}

///|
test "seeded simple polygons have bounded premultiplied coverage and shoelace area" {
  let mut seed = 134
  for _ in 0..<128 {
    let p = @vector.Path::new()
    let mut twice = 0.0
    let mut prev : @vector.Point = { x: 0, y: 0, }
    let mut first = prev
    // One positive radius per ray, in angular order, prevents self intersections.
    for i in 0..<16 {
      seed = seed * 16807 % 65521
      let r = 1.0 + 14.0 * seed.to_double() / 65521
      let t = i.to_double() * 3.141592653589793 / 8
      let q : @vector.Point = {
        x: 16.0 + r * @math.cos(t),
        y: 16.0 + r * @math.sin(t),
      }
      if i == 0 {
        first = q
        p.move_to(q.x, q.y)
      } else {
        twice += prev.x * q.y - prev.y * q.x
        p.line_to(q.x, q.y)
      }
      prev = q
    }
    twice += prev.x * first.y - prev.y * first.x
    p.close()
    let c = surface(32, 32)
    c.fill(p, white())
    let mut boundary = 0
    for y in 0..<32 {
      for x in 0..<32 {
        let a = alpha(c.bitmap, x, y)
        let i = y * c.bitmap.stride + 4 * x
        for j in 0..<3 {
          assert_eq(c.bitmap.bytes[i + j].to_int(), a)
        }
        if a > 0 && a < 255 {
          boundary += 1
        }
      }
    }
    near(area(c.bitmap), twice.abs() / 2, (boundary + 1).to_double() / 255)
  }
}
