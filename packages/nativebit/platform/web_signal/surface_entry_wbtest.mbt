///|
test "a moving canvas keeps the page asking only where no timer can wake it" {
  for loop_ms in [1000UL, 0UL] {
    let (d, card, _) = ext_session(@engine.host_cap_all)
    d.set_surface_host(
      Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
    )
    d.bind_canvas(card, size => size.buffer(), loop_ms~)
    ext_step_frame(d, 1_000_000_000UL, Accepted) |> ignore
    assert_true(d.scene().node_surface(card.id()) is Some(_))
    assert_eq(polls_pictures(d, None), loop_ms > 0UL)
    assert_false(polls_pictures(d, Some(@engine.MockImagePort::new())))
  }
}

///|
test "a plain entry borrows no surfaces and owes no picture frames" {
  let entry = mounted_entry()
  let web = entry.web.unwrap()
  (entry.on_session)(web)
  assert_true(web.loan is None)
  assert_true(web.driver().surface_host() is None)
  assert_true(
    web.host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(_, Some(Accepted)),
  )
  assert_eq(entry.needs_frame(), 0)
  // SignalWebDriver.dispose links host.release_shape, absent in moonrun.
  assert_eq(web.host.close(), 0)
}
