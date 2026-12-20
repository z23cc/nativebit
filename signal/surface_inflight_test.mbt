///|
test "poll_surfaces leaves a revision that moves while a frame is in flight for the next poll" {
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
  // A repaint goes in flight and the page answers Retry.
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_frame(d, 3_000UL, Retry) is Staged(_))
  assert_true(d.phase() is InFlight)
  // The surface moves while that frame is in flight: the poll sees nothing yet.
  assert_true(port.publish(sref))
  assert_false(ext.poll_surfaces(port))
  // The resend is accepted and settles the frame, which predates the new revision.
  let resend = ext_frame(d, 4_000UL, Accepted)
  if resend is HeldForRetry {
    d.on_submit_result_ext(Accepted)
  }
  assert_false(d.phase() is InFlight)
  // The first poll after it owes the repaint, which the next frame draws.
  assert_true(ext.poll_surfaces(port))
  assert_true(d.needs_frame())
  assert_true(ext_frame(d, 5_000UL, Accepted) is Staged(_))
  assert_false(ext.poll_surfaces(port))
}
