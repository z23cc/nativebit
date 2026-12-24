///|
test "measure shapes once per font and epoch, anchors on the baseline in visual order" {
  let queries = []
  let mut epoch = 0U
  let cache = @vector.TextCache::new(
    glyphs=q => {
      queries.push(q)
      squares(q)
    },
    epoch=() => epoch,
  )
  let b = @vector.Bitmap::new(80, 50)
  let c = @vector.Canvas::new(b)
  let ink : @vector.Paint = Solid(black)
  let on = (x, y) => b.bytes[4 * (80 * y + x) + 3] != b'\x00'
  let label = cache.measure("a ", size=10)
  assert_eq((label.width, label.ascent, label.descent), (20.0, 8.0, 2.0))
  assert_true(c.dirty_rect() is None)
  c.text(label, 30, 10, ink)
  c.text(cache.measure("a ", size=10), 30, 20, ink, anchor=Middle)
  c.text(label, 30, 30, ink, anchor=End)
  assert_eq(queries.length(), 1)
  for i in 0..<3 {
    let x = 30 - 10 * i
    let y = 10 + 10 * i
    assert_true(on(x, y - 5) && on(x + 4, y - 1))
    assert_false(on(x - 1, y - 1) || on(x, y) || on(x + 5, y - 1))
  }
  let rtl = cache.measure(
    "a ",
    size=10,
    family="Test",
    weight=700,
    italic=true,
    rtl=true,
  )
  let span = queries[1].spans[0]
  assert_eq((span.family, span.weight, span.italic), ("Test", 700, true))
  c.text(rtl, 30, 40, ink)
  c.text(rtl, 30, 40, ink, anchor=End)
  assert_true(on(20, 39) && on(40, 39) && !on(30, 39))
  c.text(label, 60, 20, ink, stroke=@vector.StrokeStyle::new(2))
  assert_true(on(59, 17) && !on(62, 17))
  c.text(label, 0.0 / 0.0, 50, ink)
  assert_false(on(0, 49))
  epoch += 1U
  cache.measure("a ", size=10) |> ignore
  assert_eq(queries.length(), 3)
}

///|
test "labels distinguish empty text, missing or truncated outlines, color and invalid requests" {
  let bare = @vector.TextCache::new()
  assert_eq(bare.measure("", size=12).width, 0.0)
  assert_true(
    (Ok(bare.measure("a", size=12)) catch { e => Err(e) })
    is Err(@vector.NoOutlines),
  )
  for size in [-1.0, 0.0, 0.0 / 0.0, 1.0 / 0.0] {
    assert_true(
      (Ok(bare.measure("a", size~)) catch { e => Err(e) })
      is Err(@vector.InvalidText),
    )
  }
  assert_true(
    (Ok(bare.measure("a\nb", size=12)) catch { e => Err(e) })
    is Err(@vector.InvalidText),
  )
  assert_true(
    (Ok(bare.measure("a", size=12, weight=1001)) catch { e => Err(e) })
    is Err(@vector.InvalidText),
  )
  let bad = @vector.TextCache::new(glyphs=_ => [10, 8, 2, 0, 0, 0, 0, 0, 0, 1])
  assert_true(
    (Ok(bad.measure("a", size=12)) catch { e => Err(e) })
    is Err(@vector.NoOutlines),
  )
  let color = @vector.TextCache::new(glyphs=q => {
    let data = squares(q)
    data[13] = 1
    data
  })
  assert_true(
    (Ok(color.measure("ab", size=10)) catch { e => Err(e) })
    is Err(@vector.ColorGlyph),
  )
}

///|
test "PNG stores unpremultiplied RGBA and leaves the source untouched" {
  let b = @vector.Bitmap::from_bytes(2, 1, [32, 64, 128, 128, 1, 2, 3, 0])
  let bytes = b.png()
  let row = @compress.Zlib
    .decompress(bytes[41:bytes.length() - 16], max_output=9)
    .unwrap()
  assert_eq(row, b"\x00\xff\x80\x40\x80\x00\x00\x00\x00")
  assert_eq(b.bytes[2], b'\x80')
  assert_eq(@vector.Bitmap::new(0, 4).png(), b"")
}

///|
test "random stroked paths agree with the rasterizer away from antialiased edges" {
  let mut seed = 997U
  let coord = () => {
    seed = seed * 1664525U + 1013904223U
    (seed >> 8).to_double() / 524288.0
  }
  let b = @vector.Bitmap::new(32, 32)
  let c = @vector.Canvas::new(b)
  let mut inside = 0
  let mut outside = 0
  for cap in ([Butt, Square, Round] : Array[@vector.Cap]) {
    for join in ([Miter, Bevel, Round] : Array[@vector.Join]) {
      for k in 0..<4 {
        let p = @vector.Path::new()
        p.move_to(coord(), coord())
        p.line_to(coord(), coord())
        p.quad_to(coord(), coord(), coord(), coord())
        p.line_to(coord(), coord())
        if k % 2 == 1 {
          p.close()
        }
        let style = @vector.StrokeStyle::new(
          4,
          cap~,
          join~,
          dash=if k < 2 { [] } else { [7, 4, 2] },
          dash_offset=-2,
        )
        c.clear()
        c.stroke(p, Solid(black), style)
        for _ in 0..<32 {
          let x = coord().to_int()
          let y = coord().to_int()
          let alpha = b.bytes[(y * 32 + x) * 4 + 3].to_int()
          if alpha != 0 && alpha != 255 {
            continue
          }
          let hit = p.contains_stroke(
            x.to_double() + 0.5,
            y.to_double() + 0.5,
            style,
          )
          assert_eq(hit, alpha == 255)
          if hit {
            inside += 1
          } else {
            outside += 1
          }
        }
      }
    }
  }
  assert_true(inside > 80 && outside > 500)
}

///|
test "stroke hits follow caps, dash gaps and reject non-finite points" {
  let p = @vector.Path::new()
  p.move_to(0, 0)
  p.line_to(20, 0)
  let style = @vector.StrokeStyle::new(2, dash=[5, 5])
  assert_false(p.contains_stroke(-0.5, 0, style))
  assert_true(
    p.contains_stroke(-0.5, 0, @vector.StrokeStyle::new(2, cap=Round)),
  )
  assert_false(p.contains_stroke(7, 0, style))
  assert_false(p.contains_stroke(0.0 / 0.0, 0, style))
  assert_false(p.contains_stroke(1, 1.0 / 0.0, style))
  assert_false(p.contains_stroke(2, 0, @vector.StrokeStyle::new(0)))
}
