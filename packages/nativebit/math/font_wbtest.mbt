///|
test "every symbol and letter the parser requests is in the font" {
  for _, pair in accents {
    assert_true(glyph_of(pair.0) is Some(_))
  }
  for _, face in faces {
    for cp, _ in symbols.1 {
      let code = greek_in_face(cp, face)
      assert_true(glyph_of(code) is Some(_), msg="symbol \{code}")
    }
    for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789" {
      if c >= 'a' && face is (Blackboard | Script) {
        continue
      }
      if c <= '9' &&
        (face is (Script | Fraktur) || (face is Blackboard && c != '1')) {
        continue
      }
      let code = in_face(c.to_int(), face)
      assert_true(glyph_of(code) is Some(_), msg="letter \{code}")
    }
  }
}

///|
test "each glyph record ends at the next offset and the last at the end of the pack" {
  let mut at = records
  for g in 0..<glyph_count {
    assert_eq(at, records + u24(offsets + g * 3))
    assert_true(metrics(g).outline > at)
    at = add_outline(@vector.Path::new(), g, 0, 0, 1)
  }
  assert_eq(at, pack.fold(init=0, (n, piece) => n + piece.length()))
}

///|
test "the glyphs filled at once never reach the points that a path flattens to" {
  // At 5 pixels to a point.
  let em = 75.0 * font_scale
  let mut most = 0
  for g in 0..<glyph_count {
    let path = @vector.Path::new()
    add_outline(path, g, 0, 0, em) |> ignore
    let points = path
      .flatten(0.15)
      .fold(init=0, (n, contour) => n + contour.points.length())
    most = most.max(points)
  }
  assert_true(most > 40 && most * PIECES < 65536, msg="\{most}")
}

///|
test "the radical and stretched braces stay filled where their pieces overlap" {
  for tex in ["\\sqrt{x}", "\\overbrace{abcdefgh}", "\\underbrace{abcdefgh}"] {
    let f = typeset(tex)
    let full = f.path(0, 0, 1)
    let parts = f.items.map(item => { ..f, items: [item], }.path(0, 0, 1))
    let mut seams = 0
    for i in 1..<parts.length() {
      let (a, b) = (parts[i - 1], parts[i])
      let (u, v) = (a.bounds(tolerance=0.001), b.bounds(tolerance=0.001))
      // Probe the intersection of the actual ink, not just the bounding boxes.
      let left = u.x.max(v.x)
      let top = u.y.max(v.y)
      let right = (u.x + u.w).min(v.x + v.w)
      let bottom = (u.y + u.h).min(v.y + v.h)
      for x = left + 0.002; x < right; x = x + 0.004 {
        for y = top + 0.002; y < bottom; y = y + 0.004 {
          if a.contains(x, y, NonZero, tolerance=0.001) &&
            b.contains(x, y, NonZero, tolerance=0.001) {
            assert_true(full.contains(x, y, NonZero, tolerance=0.001), msg=tex)
            seams += 1
          }
        }
      }
    }
    assert_true(seams > 0, msg=tex)
  }
}
