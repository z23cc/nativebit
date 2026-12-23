///|
test "the spring's sine and cosine match the library over every phase a spring reaches" {
  let mut worst = 0.0
  fn check(u : Double) {
    let (s, c) = sin_cos(u)
    worst = worst.max((s - @math.sin(u)).abs()).max((c - @math.cos(u)).abs())
  }

  for i in -4000..<=4000 {
    check(i.to_double() * 0.001)
    check(i.to_double() * 0.7853981633974483)
    check(i.to_double() * 97.31)
  }
  assert_true(worst < 1.0e-11)
  assert_eq(sin_cos(0.0), (0.0, 1.0))
  for u in [1.0e9, -1.0e12, 1.0e18, 1.7e308] {
    let (s, c) = sin_cos(u)
    assert_true(s.abs() <= 1.001 && c.abs() <= 1.001)
  }
}

///|
test "every 8-bit color survives linear light and matches the power curve" {
  for i in 0..<=255 {
    let u = i.to_double() / 255.0
    let linear = srgb_unit_to_linear(u)
    if u > 0.04045 {
      let power = @math.pow((u + 0.055) / 1.055, 2.4)
      assert_true((linear - power).abs() < 1.0e-14)
    }
    assert_eq(double_unit_to_u8(linear_unit_to_srgb(linear)), i)
  }
  assert_eq(srgb_unit_to_linear(1.0), 1.0)
  assert_true((linear_unit_to_srgb(1.0) - 1.0).abs() < 1.0e-15)
}
