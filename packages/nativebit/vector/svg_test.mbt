///|
fn svg_path(data : String) -> @vector.Bitmap raise {
  let doc = @vector.parse_svg(
    "<svg viewBox='0 0 16 16'><path d='\{data}'/></svg>",
  )
  let c = surface(16, 16)
  doc.render(c, { x: 0, y: 0, w: 16, h: 16, }, @nb.Color::rgb(0, 0, 0))
  c.bitmap
}

///|
fn same_path(compact : String, expanded : String) -> Unit raise {
  let actual = svg_path(compact)
  let expected = svg_path(expanded)
  assert_true(area(expected) > 0)
  for y in 0..<16 {
    for x in 0..<16 {
      assert_eq(
        alpha(actual, x, y),
        alpha(expected, x, y),
        msg="\{compact} at (\{x},\{y})",
      )
    }
  }
}

///|
test "SVG compact numbers, implicit line segments and relative closepath origin" {
  same_path(
    "M.5.5 6.5.5 6.5e0+6.5 5E-1,6.5z", "M0.5 0.5 L6.5 0.5 L6.5 6.5 L0.5 6.5 Z",
  )
  same_path("m1e+1 7-3-6-3+6z", "M10 7 L7 1 L4 7 Z")
  same_path("M1 1h3v3H1zm6 0h3v3H7z", "M1 1H4V4H1Z M7 1H10V4H7Z")
}

///|
test "SVG shorthand control points reflect only the matching curve type" {
  same_path("M1 6q3-6 6 0t6 0z", "M1 6 Q4 0 7 6 Q10 12 13 6 Z")
  same_path("M1 6c0-5 4-5 6 0s4 5 6 0z", "M1 6 C1 1 5 1 7 6 C9 11 11 11 13 6 Z")
  same_path(
    "M1 6Q3 0 5 6S8 8 10 6T14 3Z", "M1 6 Q3 0 5 6 C5 6 8 8 10 6 Q10 6 14 3 Z",
  )
}

///|
test "SVG consumes one character per arc flag before an unseparated coordinate" {
  for large in [0, 1] {
    for sweep in [0, 1] {
      let data = "M6 8A3 3 0 \{large}\{sweep}10 8Z"
      same_path(data, "M6,8 A3,3 0 \{large},\{sweep} 10,8 Z")
      let b = svg_path(data)
      let size = area(b)
      assert_true(
        if large == 1 {
          size > 24
        } else {
          size > 1 && size < 4
        },
        msg="\{data} area \{size}\n\{alpha_grid(b)}",
      )
      let occupied = if sweep == 1 { 7 } else { 8 }
      assert_true(alpha(b, 7, occupied) > 0)
      assert_eq(alpha(b, 7, 15 - occupied), 0)
    }
  }
  same_path("M10 8a3 3 0 01-4 0z", "M10 8 A3 3 0 0 1 6 8 Z")
}

///|
fn expect_invalid(source : String) -> Unit raise {
  try {
    ignore(@vector.parse_svg(source))
    fail("accepted malformed SVG \{source}")
  } catch {
    @vector.SvgError::Invalid(pos) =>
      assert_true(pos >= 0 && pos <= source.length())
    e => raise e
  }
}

///|
test "SVG rejects malformed documents and attributes" {
  for
    source in [
      "", "<g/>", "<svg><g></svg>", "<svg/> <svg/>", "<svg><g>", "<svg><!-- unterminated</svg>",
      "<svg width=1/>", "<svg width='1' width='2'/>", "<svg width='1'height='2'/>",
      "<svg>&missing;</svg>", "<svg>&#0;</svg>", "<svg a='&#xzz;'/>", "<svg/>text",
    ] {
    expect_invalid(source)
  }
}

///|
test "SVG draws path data and points up to the first mistake" {
  let good = "M2 2H10V9Z"
  for
    bad in [
      "2 3", "L1", "X1 2", "L1,,2", "L,3 4", "A3 4 0 21 4 5", "A3 4 0 0 -1 4 5",
      "L1e+ 2", "L. 1",
    ] {
    same_path(good + bad, good)
  }
  for data in ["L1 2", "M0", "M. 1", "M1,,2", "M,1 2"] {
    assert_eq(area(svg_path(data)), 0.0, msg=data)
  }
  let b = svg_feature("<polygon points='0 0 8 0 8 8 0 8 1'/>")
  assert_eq(area(b), 64.0)
}

///|
test "SVG ignores a transform it cannot read and hides what is scaled to nothing" {
  let b = svg_feature("<rect width='4' height='4' transform='matrix(1 2 3)'/>")
  assert_eq(area(b), 16.0)
  let b = svg_feature(
    "<g transform='scale(0)'><rect width='4' height='4'/></g>",
  )
  assert_eq(area(b), 0.0)
}

///|
fn expect_limit(source : String) -> Unit raise {
  try {
    ignore(@vector.parse_svg(source))
    fail("expected SVG resource limit")
  } catch {
    @vector.SvgError::Limit(pos, _) =>
      assert_true(pos >= 0 && pos < source.length())
    e => raise e
  }
}

///|
test "SVG bounds deep group nesting and recursive use expansion" {
  for depth in [32, 1024] {
    let s = StringBuilder()
    s.write_string("<svg viewBox='0 0 2 2'>")
    for _ in 0..<depth {
      s.write_string("<g>")
    }
    s.write_string("<rect width='2' height='2'/>")
    for _ in 0..<depth {
      s.write_string("</g>")
    }
    s.write_string("</svg>")
    if depth == 32 {
      let doc = @vector.parse_svg(s.to_string())
      let c = surface(2, 2)
      doc.render(c, { x: 0, y: 0, w: 2, h: 2, }, @nb.Color::rgb(0, 0, 0))
      assert_eq(area(c.bitmap), 4.0)
    } else {
      expect_limit(s.to_string())
    }
  }
}
