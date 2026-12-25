///|
test "exact integer parsing keeps every digit and refuses overflow" {
  assert_eq(parse_int64_exact("9007199254740993"), Some(9007199254740993L))
  assert_eq(
    parse_int64_exact("9223372036854775807"),
    Some(9223372036854775807L),
  )
  assert_eq(
    parse_int64_exact("-9223372036854775808"),
    Some(-9223372036854775807L - 1L),
  )
  assert_eq(parse_int64_exact("9223372036854775808"), None)
  assert_eq(parse_int64_exact("-9223372036854775809"), None)
  assert_eq(parse_int64_exact("  -42 "), Some(-42L))
  assert_eq(parse_int64_exact(""), None)
  assert_eq(parse_int64_exact("12a"), None)
  assert_eq(parse_int64_exact("1.0"), None)
  assert_eq(
    parse_uint64_exact("18446744073709551615"),
    Some(18446744073709551615UL),
  )
  assert_eq(parse_uint64_exact("18446744073709551616"), None)
  assert_eq(parse_uint64_exact("-1"), None)
  assert_eq(parse_uint64_exact("+7"), Some(7UL))
}

///|
test "exact integer stepping saturates in constant time and scrub scales" {
  assert_eq(int64_stepped(9007199254740993L, 1L, 1L), 9007199254740994L)
  assert_eq(int64_stepped(0L, 9223372036854775807L, 1L), 9223372036854775807L)
  assert_eq(
    int64_stepped(9223372036854775807L, -9223372036854775807L - 1L, 1L),
    -1L,
  )
  assert_eq(
    int64_stepped(9223372036854775807L, -9223372036854775807L - 1L, 2L),
    -9223372036854775807L - 1L,
  )
  assert_eq(int64_stepped(9223372036854775807L, 5L, 10L), 9223372036854775807L)
  assert_eq(
    int64_stepped(-9223372036854775807L - 1L, -5L, 10L),
    -9223372036854775807L - 1L,
  )
  assert_eq(int64_stepped(0L, 100L, 3L, min=-10L, max=20L), 20L)
  assert_eq(int64_stepped(5L, -100L, 3L, min=-10L, max=20L), -10L)
  assert_eq(
    uint64_stepped(18446744073709551615UL, 9223372036854775807L, 1UL),
    18446744073709551615UL,
  )
  assert_eq(uint64_stepped(0UL, -9223372036854775807L - 1L, 1UL), 0UL)
  assert_eq(scrub_steps(10.0, shift=false, alt=false), 5L)
  assert_eq(scrub_steps(10.0, shift=true, alt=false), 50L)
  assert_eq(scrub_steps(10.0, shift=false, alt=true), 0L)
  assert_eq(scrub_steps(100.0, shift=false, alt=true), 5L)
  assert_eq(scrub_steps(-10.0, shift=false, alt=false), -5L)
  assert_eq(scrub_steps(0.0 / 0.0, shift=false, alt=false), 0L)
}
