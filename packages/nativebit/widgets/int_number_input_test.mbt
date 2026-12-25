///|
test "exact integer parsing keeps every digit and refuses overflow" {
  assert_eq(
    @widgets.parse_int64_exact("9007199254740993"),
    Some(9007199254740993L),
  )
  assert_eq(
    @widgets.parse_int64_exact("9223372036854775807"),
    Some(9223372036854775807L),
  )
  assert_eq(
    @widgets.parse_int64_exact("-9223372036854775808"),
    Some(-9223372036854775807L - 1L),
  )
  assert_eq(@widgets.parse_int64_exact("9223372036854775808"), None)
  assert_eq(@widgets.parse_int64_exact("-9223372036854775809"), None)
  assert_eq(@widgets.parse_int64_exact("  -42 "), Some(-42L))
  assert_eq(@widgets.parse_int64_exact(""), None)
  assert_eq(@widgets.parse_int64_exact("12a"), None)
  assert_eq(@widgets.parse_int64_exact("1.0"), None)
  assert_eq(
    @widgets.parse_uint64_exact("18446744073709551615"),
    Some(18446744073709551615UL),
  )
  assert_eq(@widgets.parse_uint64_exact("18446744073709551616"), None)
  assert_eq(@widgets.parse_uint64_exact("-1"), None)
  assert_eq(@widgets.parse_uint64_exact("+7"), Some(7UL))
}

///|
test "exact integer stepping saturates and scrub scales with modifiers" {
  assert_eq(
    @widgets.int64_stepped(9007199254740993L, 1L, 1L),
    9007199254740994L,
  )
  assert_eq(
    @widgets.int64_stepped(9223372036854775807L, 5L, 10L),
    9223372036854775807L,
  )
  assert_eq(
    @widgets.int64_stepped(-9223372036854775807L - 1L, -5L, 10L),
    -9223372036854775807L - 1L,
  )
  assert_eq(@widgets.int64_stepped(0L, 100L, 3L, min=-10L, max=20L), 20L)
  assert_eq(
    @widgets.uint64_stepped(18446744073709551615UL, 1L, 1UL),
    18446744073709551615UL,
  )
  assert_eq(@widgets.uint64_stepped(0UL, -1L, 1UL), 0UL)
  assert_eq(@widgets.scrub_steps(10.0, shift=false, alt=false), 5L)
  assert_eq(@widgets.scrub_steps(10.0, shift=true, alt=false), 50L)
  assert_eq(@widgets.scrub_steps(10.0, shift=false, alt=true), 0L)
  assert_eq(@widgets.scrub_steps(100.0, shift=false, alt=true), 5L)
  assert_eq(@widgets.scrub_steps(-10.0, shift=false, alt=false), -5L)
  assert_eq(@widgets.scrub_steps(0.0 / 0.0, shift=false, alt=false), 0L)
}

///|
test "int64 field commits the exact typed value" {
  let f = fx()
  let v = f.scope.signal(9007199254740993L)
  let field = f.ui.int64_input(
    f.scope,
    f.root,
    79001UL,
    "Count",
    () => v.get(),
    x => v.set(x),
    scrub=true,
  )
  f.frame()
  assert_eq(f.ax_by_key(79001UL).value, "9007199254740993")
  ignore(field)
  let ax = f.ax_by_key(79001UL)
  assert_true(ax.value == "9007199254740993")
}
