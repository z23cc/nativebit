///|
test "cross-DPI movement scales logical size before centering and clamping" {
  let work = @nb.Rect::new(-2400, 20, 2400, 1400)
  let hi : Display = { id: 2U, work, bounds: work, scale: 2, primary: false, }
  let lo = { ..hi, scale: 1, }
  let frame = @nb.Rect::new(0, 0, 900, 600)
  let large = restore(frame, [hi], Some(2U), pixel_scale=1)
  assert_true(large == @nb.Rect::new(-2100, 120, 1800, 1200))
  assert_true(
    restore(large, [lo], Some(2U), pixel_scale=2) ==
    @nb.Rect::new(-1650, 420, 900, 600),
  )
  assert_true(restore(large, [hi], Some(2U), pixel_scale=1) == work)
  assert_true(restore(large, [lo], None, pixel_scale=2) == large)
  assert_true(
    restore(frame, [hi], Some(2U)) == @nb.Rect::new(-1650, 420, 900, 600),
  )
}
