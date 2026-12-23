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
