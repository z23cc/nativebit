///|
test "noisy 5000 point area reaches bottom" {
  let p = Path::new()
  p.move_to(0, 780)
  let mut seed = 777
  for i in 0..<5000 {
    seed = seed * 1103515245 + 12345
    let r = ((seed >> 8) & 0xffff).to_double() / 65536
    p.line_to(i.to_double() * 0.32, 800.0 * (0.15 + 0.7 * r))
  }
  p.line_to(1600, 780)
  p.close()
  let b = try! Bitmap::new(1600, 800)
  Canvas::new(b).fill(p, Solid(@nb.Color::rgb(0, 0, 0)))
  assert_eq(b.read(800, 779, false).a, 255.0)
}

///|
test "dotted grid finishes all subpaths" {
  let p = Path::new()
  for i in 0..<20 {
    let y = 10.0 + i.to_double() * 18
    p.move_to(0, y)
    p.line_to(1600, y)
  }
  let b = try! Bitmap::new(3200, 720)
  Canvas::new(b, scale=2).stroke(
    p,
    Solid(@nb.Color::rgb(0, 0, 0)),
    StrokeStyle::new(2, cap=Round, dash=[0, 4]),
  )
  assert_true(b.read(800, 704, false).a > 0)
}

///|
test "bare move has no cap but zero line and close do" {
  for cap in [Cap::Round, Square] {
    let p = Path::new()
    p.move_to(12, 12)
    p.move_to(3, 12)
    p.arc_to(9, 9, 0, true, false, 21, 12)
    p.arc_to(9, 9, 0, true, false, 3, 12)
    p.move_to(26, 12)
    p.line_to(26, 12)
    p.move_to(30, 12)
    p.close()
    let b = try! Bitmap::new(32, 24)
    Canvas::new(b).stroke(
      p,
      Solid(@nb.Color::rgb(0, 0, 0)),
      StrokeStyle::new(2, cap~),
    )
    assert_eq(b.read(11, 11, false).a, 0.0)
    for x in [26, 30] {
      assert_true(b.read(x, 12, false).a > 0)
    }
  }
}

///|
test "inner joins never open a hole in a thick stroke" {
  for circle in [false, true] {
    let p = Path::new()
    if circle {
      p.circle(6, 6, 2)
    } else {
      p.rect({ x: 5, y: 5, w: 2, h: 2, })
    }
    let b = try! Bitmap::new(12, 12)
    Canvas::new(b).stroke(
      p,
      Solid(@nb.Color::rgb(0, 0, 0)),
      StrokeStyle::new(6),
    )
    assert_eq(b.read(6, 6, false).a, 255.0)
  }
}

///|
test "subpixel dash expansion stays bounded" {
  let p = Path::new()
  p.move_to(0, 0)
  p.line_to(9, 0)
  let runs = dashed(stroke_runs(p, 2)[0], StrokeStyle::new(1, dash=[0, 0.0001]))
  assert_true(runs.length() <= 1)
}

///|
test "short inner join keeps the butt end" {
  let p = Path::new()
  p.move_to(3, 4)
  p.line_to(5.1, 4)
  p.line_to(5.1, 14)
  let b = try! Bitmap::new(16, 16)
  Canvas::new(b).stroke(p, Solid(@nb.Color::rgb(0, 0, 0)), StrokeStyle::new(10))
  for y in 4..<9 {
    assert_eq(b.read(1, y, false).a, 255.0)
  }
}

///|
test "one path X keeps both lower wedges empty" {
  let p = Path::new()
  p.move_to(6, 6)
  p.line_to(18, 18)
  p.move_to(18, 6)
  p.line_to(6, 18)
  let b = try! Bitmap::new(48, 48)
  Canvas::new(b, scale=2).stroke(
    p,
    Solid(@nb.Color::rgb(0, 0, 0)),
    StrokeStyle::new(2, cap=Round),
  )
  for y in [16, 32] {
    assert_eq(b.read(24, y, false).a, 0.0)
  }
}

///|
test "long round and miter joins never close a partial outline" {
  for join in [Join::Miter, Round] {
    let p = Path::new()
    let n = if join is Round { 50000 } else { 80000 }
    for i in 0..<n {
      let x = i.to_double() * 1600 / n.to_double()
      let y = 400.0 +
        300 * @math.sin(x * 0.02) +
        (if i % 2 == 0 { 2.0 } else { -2.0 })
      if i == 0 {
        p.move_to(x, y)
      } else {
        p.line_to(x, y)
      }
    }
    let b = try! Bitmap::new(1600, 800)
    Canvas::new(b).stroke(
      p,
      Solid(@nb.Color::rgb(0, 0, 0)),
      StrokeStyle::new(2, join~),
    )
    let mut count = 0
    for i in 0..<1280000 {
      if b.bytes[i * 4 + 3] > 0 {
        count += 1
      }
    }
    assert_true(count > 24000 && count < 30000)
  }
}

///|
test "render work is shared across references and reset for the next draw" {
  let doc = parse_svg(
    "<svg viewBox='0 0 256 256'><defs><rect id='r' width='256' height='256'/></defs>" +
    "<use href='#r'/>".repeat(500) +
    "</svg>",
  )
  let c = Canvas::new(try! Bitmap::new(256, 256))
  let d : VectorRect = { x: 0, y: 0, w: 256, h: 256, }
  let color = @nb.Color::rgb(0, 0, 0)
  assert_false(doc.render(c, d, color))
  let small = parse_svg(
    "<svg viewBox='0 0 24 24'>" +
    "<g opacity='.9'>".repeat(12) +
    "<path d='M3 3h18v18z'/>" +
    "</g>".repeat(12) +
    "</svg>",
  )
  assert_true(small.render(c, { x: 5, y: 5, w: 16, h: 16, }, color))
  assert_eq(c.stack.length(), 0)
}

///|
test "atlas sampling clamps adjacent texels and rejects nonfinite source extent" {
  let src = try! Bitmap::new(3, 1)
  src.bytes[5] = 255
  src.bytes[7] = 255
  let b = try! Bitmap::new(8, 8)
  let c = Canvas::new(b)
  let dst : VectorRect = { x: 0, y: 0, w: 8, h: 8, }
  c.draw_bitmap(src, { x: 1, y: 0, w: 1, h: 1, }, dst, Linear)
  c.draw_bitmap(src, { x: 1, y: 0, w: 0.0 / 0.0, h: 1, }, dst, Linear)
  for i in 0..<64 {
    assert_eq(b.bytes[i * 4 + 1].to_int(), 255)
  }
}

///|
test "SVG stroke cache preserves clip, transform and paint on reuse" {
  let doc = parse_svg(
    "<svg viewBox='0 0 16 16'><clipPath id='a'><rect width='8' height='16'/></clipPath><path d='M0 8H16' clip-path='url(#a)' stroke='currentColor' stroke-width='4'/></svg>",
  )
  let c = Canvas::new(try! Bitmap::new(24, 16))
  for i in 0..<30 {
    c.clear()
    let offset = i % 2 * 8
    assert_true(
      doc.render(
        c,
        { x: offset.to_double(), y: 0, w: 16, h: 16, },
        @nb.Color::rgb(i, 0, 0),
      ),
    )
    assert_eq(c.bitmap.read(offset + 3, 8, false).r, i.to_double())
    assert_eq(c.bitmap.read(offset + 10, 8, false).a, 0.0)
  }
  assert_eq(c.masks.length(), 1)
  assert_eq(c.outlines.length(), 2)
}

///|
test "validation follows nested clip and gradient references" {
  let k = 6
  // clip subtree has 2^12 leaves via a doubling chain; the drawn tree has 2^k.
  let b = StringBuilder()
  b.write_string(
    "<svg viewBox='0 0 24 24'><defs><path id='c0' d='M0 0H9V9L3 4H1V7Z'/>",
  )
  for i in 1..<=12 {
    b.write_string(
      "<g id='c\{i}'><use href='#c\{i - 1}'/><use href='#c\{i - 1}'/></g>",
    )
  }
  b.write_string(
    "<clipPath id='k'><use href='#c12'/></clipPath><rect id='d0' width='9' height='9' clip-path='url(#k)'/>",
  )
  for i in 1..<=k {
    b.write_string(
      "<g id='d\{i}'><use href='#d\{i - 1}'/><use href='#d\{i - 1}'/></g>",
    )
  }
  b.write_string("</defs><use href='#d\{k}'/></svg>")

  assert_true(
    try {
      ignore(parse_svg(b.to_string()))
      false
    } catch {
      Limit(_) => true
      _ => false
    },
  )
  assert_true(
    try {
      ignore(parse_svg("<svg><linearGradient id='g' href='#g'/></svg>"))
      false
    } catch {
      Limit(_) => true
      _ => false
    },
  )
}

///|
test "tiny repeated dashed SVGs finish without empty run expansion" {
  let c = Canvas::new(try! Bitmap::new(48, 48))
  for
    body in [
      "<circle id='a' cx='12' cy='12' r='9' fill='none' stroke='red' stroke-dasharray='.001'/>" +
      "<use href='#a'/>".repeat(40),
      "<path d='" +
      "M0 0H9".repeat(400) +
      "' stroke='red' stroke-dasharray='0 .0001'/>",
    ] {
    let doc = parse_svg("<svg viewBox='0 0 24 24'>" + body + "</svg>")
    assert_true(
      doc.render(c, { x: 0, y: 0, w: 48, h: 48, }, @nb.Color::rgb(0, 0, 0)),
    )
  }
}
