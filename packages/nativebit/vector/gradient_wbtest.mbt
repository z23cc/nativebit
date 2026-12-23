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

///|
test "CSS paints agree with BoxFill wire coordinates in an 80 by 40 box" {
  let stops : Array[Stop] = [
    { offset: 0, color: @nb.Color::rgb(255, 0, 0), },
    { offset: 1, color: @nb.Color::rgba(0, 0, 255, 128), },
  ]
  let gradients : Array[@nb.Gradient] = [
    Linear(217, stops),
    Radial(center_x=0.25, center_y=0.75, circle=false, stops),
    Radial(center_x=0.5, center_y=0.5, circle=true, stops),
    Conic(center_x=0.75, center_y=0.25, from=90, stops),
  ]
  for i, g in gradients {
    let sample = shader(
      Paint::gradient(g, { x: 7, y: 9, w: 80, h: 40, }),
      Affine::identity(),
    )
    for (x, y) in [(-35.5, -14.5), (-7.5, 9.5), (13.5, 15.5), (33.5, -7.5)] {
      // Same coefficients checked against encode_ext in engine/box_fill_test.
      let t = match i {
        0 => 0.5 - 0.0075141759 * x + 0.0099716482 * y
        1 => pt((x + 20) * 0.01178511, (y - 10) * 0.02357023).norm()
        2 => pt(x, y).norm() * 0.02236068
        _ => {
          let a = @math.atan2(x - 20, -y - 10) / (2 * Pi) - 0.25 + 1.0 / 32768.0
          a - a.floor()
        }
      }
      let p = sample(47 + x, 29 + y)
      let u = t.clamp(min=0, max=1)
      for
        (v, want) in [
          (p.r, 255.0 * (1 - u)),
          (p.g, 0.0),
          (p.b, 128.0 * u),
          (p.a, 255.0 - 127 * u),
        ] {
        assert_true(
          (v - want).abs() <= 2,
          msg="shape \{i} at \{x},\{y}: \{v} vs \{want}",
        )
      }
    }
  }
}
