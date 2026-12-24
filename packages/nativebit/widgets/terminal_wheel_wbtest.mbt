///|
test "precise wheel at 16 pt, reversals" {
  let rest = Ref(0.0F)
  for dy in [2.0F, -2.0F] {
    let mut count = 0
    for _ in 0..<20 {
      count += wheel_rows(rest, dy, 16)
    }
    assert_eq(count, 2)
  }
  assert_eq(wheel_rows(rest, 16, 16), 1)
}
