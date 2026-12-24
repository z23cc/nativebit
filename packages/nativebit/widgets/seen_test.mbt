///|
test "seen row for 250 ms" {
  let f = fx()
  let l = feed(f, f.scope.signal(20))
  f.frame()
  let read = f.driver.watch_visibility(
    l.row(2).unwrap(),
    threshold=0.6,
    dwell_ms=250,
  )
  let seen = () => read().1
  f.driver.set_frame_time(250UL)
  f.frame()
  assert_false(seen())
  l.scroll.set_offset(0, 4)
  f.frame()
  f.driver.set_frame_time(499UL)
  f.frame()
  assert_false(seen())
  f.driver.set_frame_time(500UL)
  f.frame()
  assert_true(seen())
}

///|
test "ancestor margin admits ten additional points" {
  let f = fx()
  let l = feed(f, f.scope.signal(20))
  f.frame()
  let row = l.row(2).unwrap()
  let read = f.driver.watch_visibility(row, ancestor=l.scroll.node, margin=10)
  let inside = f.driver.watch_visibility(
    row,
    ancestor=l.scroll.node,
    margin=-10,
  )
  let bad = f.driver.watch_visibility(row, ancestor=l.row(1).unwrap())
  f.frame()
  assert_eq(read(), (0.75F, true))
  assert_eq(inside(), (460.0F / 480 * 0.25F, true))
  assert_eq(bad(), (0.0F, false))
  l.scroll.set_offset(0, 600)
  f.frame()
  assert_eq(read(), (0.0F, false))
}

///|
test "the nearest dwell time wakes one idle frame and interrupted exposures start over" {
  let f = fx()
  let l = feed(f, f.scope.signal(20))
  f.frame()
  let d = f.driver
  let a = d.watch_visibility(l.row(0).unwrap(), threshold=0.9, dwell_ms=200)
  let b = d.watch_visibility(l.row(1).unwrap(), dwell_ms=350)
  let bad = d.watch_visibility(l.row(1).unwrap(), margin=0.0F / 0.0F)
  f.frame()
  assert_eq(d.work_wait_ms(0UL, -1), 200)
  assert_false(bad().1)
  d.set_frame_time(100UL)
  l.scroll.set_offset(0, 12)
  f.frame()
  assert_eq(d.work_wait_ms(100UL, -1), 250)
  d.set_frame_time(180UL)
  l.scroll.set_offset(0, 0)
  f.frame()
  d.set_frame_time(350UL)
  f.frame()
  assert_true(!a().1 && b().1)
  assert_eq(d.work_wait_ms(350UL, -1), 30)
  d.set_occluded(true)
  d.set_occluded(false)
  d.set_frame_time(1600UL)
  f.frame()
  assert_true(!a().1 && !b().1)
  d.set_frame_time(2000UL)
  f.frame()
  assert_true(a().1 && b().1)
  assert_eq(d.work_wait_ms(2000UL, -1), -1)
}
