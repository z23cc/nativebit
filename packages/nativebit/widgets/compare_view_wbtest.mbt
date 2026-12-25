///|
test "compare helpers clamp, mirror and step" {
  assert_eq(compare_clamp(0.25), 0.25)
  assert_eq(compare_clamp(-1.0), 0.0)
  assert_eq(compare_clamp(2.0), 1.0)
  assert_eq(compare_clamp(0.0 / 0.0), 0.5)
  assert_eq(compare_divider_x(0.25, 200.0, rtl=false), 50.0)
  assert_eq(compare_divider_x(0.25, 200.0, rtl=true), 150.0)
  assert_eq(compare_position_at(50.0, 200.0, rtl=false), 0.25)
  assert_eq(compare_position_at(50.0, 200.0, rtl=true), 0.75)
  assert_eq(compare_position_at(50.0, 0.0, rtl=false), 0.5)
  assert_eq(compare_step(0.5, 1), 0.51)
  assert_eq(compare_step(0.5, -1, page=true), 0.4)
  assert_eq(compare_step(0.99, 5), 1.0)
}
