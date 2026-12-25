///|
test "appear progress eases out and an appear scope remembers keys" {
  assert_eq(appear_progress(0, false), 0.0)
  assert_eq(appear_progress(600, false), 1.0)
  assert_eq(appear_progress(9999, false), 1.0)
  assert_eq(appear_progress(-5, false), 0.0)
  assert_eq(appear_progress(0, true), 1.0)
  assert_true(appear_progress(300, false) > 0.5)
  let scope = AppearScope::new()
  assert_eq(scope.played("visits"), false)
  scope.mark("visits")
  assert_eq(scope.played("visits"), true)
  let other = AppearScope::new()
  assert_eq(other.played("visits"), false)
}
