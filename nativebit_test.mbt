///|
test "Color::rgba packs little-endian RGBA8 and clamps out-of-range channels" {
  let c = @nativebit.Color::rgba(24, 28, 40, 255)
  assert_eq(c.r(), 24)
  assert_eq(c.g(), 28)
  assert_eq(c.b(), 40)
  assert_eq(c.a(), 255)
  assert_eq(c.to_uint(), 0xFF281C18U)

  let clamped = @nativebit.Color::rgba(-10, 300, 128, 999)
  assert_eq(clamped, @nativebit.Color::rgba(0, 255, 128, 255))
  assert_eq(@nativebit.Color::transparent().to_uint(), 0U)
}

///|
test "Color::with_opacity scales straight alpha linearly without altering RGB" {
  let c = @nativebit.Color::rgba(200, 100, 50, 200)
  let half = c.with_opacity(0.5)
  assert_eq(half.r(), 200)
  assert_eq(half.g(), 100)
  assert_eq(half.b(), 50)
  assert_eq(half.a(), 100)

  assert_eq(c.with_opacity(0.0).a(), 0)
  assert_eq(c.with_opacity(2.0).a(), 200)
  assert_eq(c.with_opacity(-0.5).a(), 0)
}

///|
test "Rect::intersect returns Some on overlap and None on disjoint or empty rects" {
  let a = @nativebit.Rect::new(10.0, 20.0, 100.0, 80.0)
  let b = @nativebit.Rect::new(60.0, 50.0, 100.0, 80.0)
  assert_eq(a.intersect(b), Some(@nativebit.Rect::new(60.0, 50.0, 50.0, 50.0)))

  let disjoint = @nativebit.Rect::new(200.0, 200.0, 20.0, 20.0)
  assert_true(a.intersect(disjoint) is None)
  assert_true(a.intersect(@nativebit.Rect::zero()) is None)
  assert_true(@nativebit.Rect::new(0.0, 0.0, -5.0, 10.0).is_empty())
}

///|
test "Corners and Size constructors" {
  assert_eq(@nativebit.Size::zero(), @nativebit.Size::new(0.0, 0.0))
  let corners = @nativebit.Corners::all(12.0)
  debug_inspect(corners, content="{ tl: 12, tr: 12, br: 12, bl: 12 }")
}
