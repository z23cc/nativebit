///|
test "a surface revision polled during submit still owes exactly one repaint" {
  let port = @engine.MockSurfacePort::new()
  let sref = port.create(100, 60)
  let (d, _, card) = ext_fixture()
  let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
  ext.bind_surface(card, () => {
    Some({ surface: sref, fit: TopLeft1to1, straight_alpha: false, })
  })
  assert_true(ext.install())
  assert_true(ext_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_true(ext.poll_surfaces(port))
  assert_true(ext_frame(d, 2_000UL, Accepted) is Staged(_))
  assert_false(ext.poll_surfaces(port))
  for answer in [@engine.SubmitResult::Retry, Accepted] {
    d.scene().mark_dirty(@engine.dirty_paint)
    let result = d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
      try! assert_true(d.is_in_frame())
      try! assert_true(port.publish(sref))
      try! assert_true(ext.poll_surfaces(port))
      answer
    })
    assert_eq(result, Staged(answer))
    assert_false(d.is_in_frame())
    assert_false(ext.poll_surfaces(port))
    assert_true(d.needs_frame())
    assert_true(ext_frame(d, 5_000UL, Accepted) is Staged(Accepted))
    assert_false(ext.poll_surfaces(port))
    assert_false(d.needs_frame())
  }
}
