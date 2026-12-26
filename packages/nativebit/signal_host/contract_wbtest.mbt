///|
test "a window that changes size inside submit is drawn again at the new size" {
  let (mac, win, host) = list_host()
  let sh = @engine.DeterministicMetricsShaper::new()
  win.during.val = () => {
    win.during.val = () => ()
    mac.handle_events([Signal(1U, 0UL, ViewportChanged(800, 600, 1.0))])
  }
  assert_eq(mac.step(sh), 0)
  assert_eq(host.driver().viewport(), (300.0F, 500.0F))
  assert_true(mac.needs_frame())
  assert_eq(mac.step(sh), 0)
  assert_eq(host.driver().viewport(), (800.0F, 600.0F))
  assert_false(mac.needs_frame())
  assert_eq(mac.shutdown(), 0)
}

///|
test "a shutdown from inside submit ends the run, and the one after the step does the work" {
  let (mac, win, host) = list_host()
  let sh = @engine.DeterministicMetricsShaper::new()
  let mut inside = 0
  win.during.val = () => inside = mac.shutdown()
  assert_eq(mac.step(sh), 0)
  win.during.val = () => ()
  assert_eq(inside, @runtime_abi.ERR_REENTRANCY)
  assert_true(mac.exit_requested())
  assert_true(host.live_handles() > 0)
  assert_eq(mac.shutdown(), 0)
  assert_eq(host.live_handles(), 0)
  assert_true(host.state() is Closed)
  assert_eq(mac.shutdown(), 0)
}

///|
test "a picture that plays waits for the paced submit after a refusal" {
  let (mac, win, host) = ext_list_host()
  let d = host.driver()
  d.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
  )
  assert_true(mac.enable_extended_packets())
  let sh = @engine.DeterministicMetricsShaper::new()
  let step = () => mac.step_paced(sh, generation=1U, frame_ns=16_000_000UL)
  assert_true(step() is Some(_))
  d.bind_canvas(d.root().unwrap(), size => size.buffer(), loop_ms=1000UL)
  win.base.now = 2_000_000_000UL
  assert_true(step() is Some({ submitted: Some(Accepted), .. }))
  // Refused right before the picture is due again.
  d.scene().mark_dirty(@engine.dirty_paint)
  win.base.answer = Retry
  win.base.now = 2_032_000_000UL
  assert_true(step() is Some({ submitted: Some(Retry), .. }))
  for i in 0UL..<16 {
    win.base.now = 2_032_000_000UL + i * 1_000_000UL
    assert_true(mac.wait_ms() >= 16 - i.to_int())
    assert_true(step() is None)
  }
  win.base.answer = Accepted
  win.base.now = 2_048_000_000UL
  assert_true(step() is Some({ submitted: Some(Accepted), .. }))
  assert_eq(mac.shutdown(), 0)
}
