///|
test "UTF-16 String::length invariant holds across all MoonBit targets" {
  assert_eq("abc".length(), 3)
  assert_eq("你好".length(), 2)
  assert_eq("🚀".length(), 2)
  assert_eq("👨‍👩‍👧‍👦".length(), 11)
}

///|
test "sanitize_float filters NaN and infinities to zero" {
  let nan = Float::from_double(0.0 / 0.0)
  let inf = Float::from_double(1.0 / 0.0)
  let neg_inf = Float::from_double(-1.0 / 0.0)
  assert_eq(sanitize_float(nan), (0.0 : Float))
  assert_eq(sanitize_float(inf), (0.0 : Float))
  assert_eq(sanitize_float(neg_inf), (0.0 : Float))
  assert_eq(sanitize_float((42.5 : Float)), (42.5 : Float))
}

///|
test "Color::with_opacity treats NaN opacity as zero" {
  let nan = Float::from_double(0.0 / 0.0)
  let c = Color::rgb(10, 20, 30)
  assert_eq(c.with_opacity(nan).a(), 0)
  let dirty = Rect::new(nan, Float::from_double(1.0 / 0.0), 10.0, 20.0)
  assert_eq(dirty.sanitize(), Rect::new(0.0, 0.0, 10.0, 20.0))
}
