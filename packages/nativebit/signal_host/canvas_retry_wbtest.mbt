///|
test "a canvas loop does not spin the run loop while its frame waits to be sent again" {
  let (mac, win, host) = ext_list_host()
  let driver = host.driver()
  let port = @engine.MockPixelPort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  assert_true(mac.enable_extended_packets())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let step = () => {
    mac.step_paced(shaper, generation=win.gen, frame_ns=16_666_667UL)
  }
  step() |> ignore
  let root = driver.root().unwrap()
  driver.bind_canvas(root, size => size.buffer(), loop_ms=1000UL)
  win.base.now = 1_032_000_000UL
  win.base.answer = Retry
  assert_true(step() is Some({ submitted: Some(Retry), .. }))
  let uploads = port.upload_count()
  let sends = win.ext_submits.length()
  // The time a loop would be due, and 10 ms after it.
  win.base.now = 1_070_000_000UL
  for _ in 0..<1000 {
    // Soon, but not at once and not after the idle wait.
    assert_true(mac.wait_ms() is (1..<=16))
    win.base.now += 10_000UL
  }
  assert_eq((port.upload_count(), win.ext_submits.length()), (uploads, sends))
  win.base.answer = Accepted
  win.base.now += 20_000_000UL
  step() |> ignore
  step() |> ignore
  assert_true(port.upload_count() > uploads)
  assert_true(mac.wait_ms() is (0..<=34))
  assert_eq(mac.shutdown(), 0)
}
