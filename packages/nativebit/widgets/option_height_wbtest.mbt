///|
test "invalid option heights use the theme row" {
  for h in [0.0F, -1.0F, 0.0F / 0.0F, 1.0F / 0.0F] {
    assert_eq(option_height(Some(h), 32), 32)
  }
}
