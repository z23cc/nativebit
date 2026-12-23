///|
test "full size rounded benchmark gradients match exact raster" {
  let a = Canvas::new(try! Bitmap::new(1600, 800))
  let b = Canvas::new(try! Bitmap::new(1600, 800))
  let p = Path::new()
  p.round_rect({ x: 0, y: 0, w: 1600, h: 800, }, 96, 96, 96, 96)
  let stops : Array[Stop] = [
    { offset: 0, color: @nb.Color::rgb(0, 80, 255), },
    { offset: 0.5, color: @nb.Color::rgb(255, 0, 0), },
    { offset: 1, color: @nb.Color::rgb(255, 255, 0), },
  ]
  let alpha : Array[Stop] = [
    { offset: 0, color: @nb.Color::rgba(0, 80, 255, 32), },
    { offset: 0.5, color: @nb.Color::rgba(255, 0, 0, 200), },
    { offset: 1, color: @nb.Color::rgba(255, 255, 0, 80), },
  ]
  for
    paint in [
      Paint::Linear(pt(0, 0), pt(800.0 * 3.0.sqrt(), 800), stops, Pad),
      Radial(pt(800, 400), 850, pt(520, 250), stops, Pad),
      Conic(pt(800, 400), 0.3, stops, Pad),
      Linear(pt(0, 0), pt(800.0 * 3.0.sqrt(), 800), alpha, Pad),
    ] {
    a.clear(color=@nb.Color::rgba(255, 180, 222, 235))
    b.clear(color=@nb.Color::rgba(255, 180, 222, 235))
    a.fill(p, paint)
    b.raster(b.flat(p), NonZero, shader(paint, b.state.matrix), None)
    let mut max_diff = 0
    for i, v in a.bitmap.bytes {
      max_diff = max_diff.max((v.to_int() - b.bitmap.bytes[i].to_int()).abs())
    }

    assert_true(max_diff <= 1)
  }
}
