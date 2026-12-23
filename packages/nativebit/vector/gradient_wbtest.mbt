///|
fn compare_gradient(paint : Paint, clip : Bool, scale : Double) -> Unit raise {
  let a = Canvas::new(try! Bitmap::new(256, 128), scale~)
  let b = Canvas::new(try! Bitmap::new(256, 128), scale~)
  let p = Path::new()
  p.round_rect({ x: 0, y: 0, w: 256 / scale, h: 128 / scale, }, 12, 16, 10, 24)
  let circle = Path::new()
  circle.circle(120 / scale, 64 / scale, 62 / scale)
  for c in [a, b] {
    c.clear(color=@nb.Color::rgba(211, 4, 147, 197))
    if clip {
      c.clip_path(circle)
      c.set_opacity(0.77)
    }
  }
  a.fill(p, paint)
  let exact = shader(paint, b.state.matrix)
  b.raster(b.flat(p), NonZero, exact, None)
  for i, v in a.bitmap.bytes {
    let diff = v.to_int() - b.bitmap.bytes[i].to_int()
    if diff > 1 || diff < -1 {
      fail("byte \{i} differs by \{diff}")
    }
  }
}

///|
test "premultiplied gradient spans match exact evaluation within one channel unit" {
  let a = Stop::{ offset: 0, color: @nb.Color::rgb(255, 0, 0), }
  let b = Stop::{ offset: 0.5, color: @nb.Color::rgb(0, 255, 0), }
  let d = Stop::{ offset: 1, color: @nb.Color::rgb(0, 0, 255), }
  let transparent = Stop::{
    offset: 0.125,
    color: @nb.Color::rgba(50, 66, 255, 0),
  }
  let hard = Stop::{ offset: 0.5, color: @nb.Color::rgba(255, 0, 255, 134), }
  for
    stops in [
      [a, b, d],
      [a, transparent, b, d],
      [a, b, hard, { ..a, offset: 0.504, }, d],
    ] {
    for spread in [Spread::Pad, Repeat, Reflect] {
      let center = pt(64.25, 32.5)
      for
        paint in [
          Paint::Linear(pt(46, 21), pt(81, 41), stops, spread),
          Radial(center, 47, pt(33, 12), stops, spread),
          Conic(center, 0.35, stops, spread),
        ] {
        compare_gradient(paint, false, 2)
        compare_gradient(Transformed(paint, Affine::rotate(-0.13)), true, 1)
      }
    }
  }
}

///|
test "cache snapshots mutable stops and preserves the exact edge at a duplicate offset" {
  let s : Array[Stop] = [
    { offset: 0.5, color: @nb.Color::rgb(255, 0, 0), },
    { offset: 0.5, color: @nb.Color::rgb(0, 255, 0), },
  ]
  let c = Canvas::new(try! Bitmap::new(9, 9))
  let p = Path::new()
  p.circle(4.5, 4.5, 4)
  let paint = Paint::Linear(pt(0, 0), pt(9, 0), s, Pad)
  for i in 0..<3 {
    c.fill(p, paint)
    let k = 4 * c.bitmap.stride + 16
    assert_eq(c.bitmap.bytes[k - 2].to_int(), 255)
    assert_eq(c.bitmap.bytes[k + 1].to_int(), if i < 2 { 255 } else { 0 })
    if i == 1 {
      s[1] = { offset: 0.5, color: @nb.Color::rgb(0, 0, 255), }
    }
  }
  assert_eq(c.ramps.length(), 2)
}
