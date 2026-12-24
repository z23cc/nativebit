///|
test "panel fit protects fixed sizes and minima and distributes spare space" {
  let fixed = Panel::new(size=110, fixed=true)
  let share = Panel::new(min=10)
  assert_eq(fit_panels([], 200), [])
  assert_eq(fit_panels([share], 200), [200])
  assert_eq(fit_panels([fixed, fixed], 50), [110, 110])
  assert_eq(fit_panels([fixed, Panel::new(size=100, min=20), share], 150), [
    110, 30, 10,
  ])
  assert_eq(fit_panels([Panel::new(max=20), share], 120), [20, 100])
  let nan = (0 : Float) / 0
  assert_eq(
    fit_panels(
      [Panel::new(size=nan, min=-5, max=nan), Panel::new(size=-2)],
      nan,
    ),
    [0, 0],
  )
}

///|
test "transfer borrows across a fixed neighbor in either direction" {
  let p = [
    Panel::new(size=80),
    Panel::new(size=60, min=50),
    Panel::new(size=50, fixed=true),
    Panel::new(),
  ]
  let v = fit_panels(p, 300)
  let shifted = panel_shift(p, v, 0, 40).1
  assert_eq(fit_panels(shifted, 300), [120, 50, 50, 80])
  assert_eq(fit_panels(panel_shift(p, v, 2, -30).1, 300), [60, 50, 50, 140])
}
