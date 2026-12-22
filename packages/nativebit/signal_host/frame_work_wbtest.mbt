///|
impl SignalWindowPort for RecordingWindow with fn request_copy(self, text, done) {
  self.clipboard = text
  done(Done)
}

///|
test "desktop input boundary acknowledges copy pairs before rendering" {
  let (desktop, window, _, _, host) = ax_form_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let driver = host.driver()
  let scope = driver.root().unwrap().scope()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let verdicts = []
  for text in ["first", "second"] {
    assert_true(
      work.copy(scope, text, result => verdicts.push((window.clipboard, result))),
    )
  }
  let count = window.submits
  assert_eq(desktop.process(ax_batch([])), 41UL)
  assert_eq(window.submits, count)
  assert_eq(verdicts, [("first", Done), ("second", Done)])
  desktop.step(shaper) |> ignore
  assert_eq(verdicts.length(), 2)
  assert_eq(host.close(), 0)
}

///|
test "desktop stream input wakes the host and task deadlines cap its wait" {
  let (desktop, window, _, _, host) = ax_form_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let driver = host.driver()
  let scope = driver.root().unwrap().scope()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let events : Array[String] = []
  let tasks : @signal_work.ScopedTasks[Unit, String] = work
    .tasks(scope, 1, _ => (), (_, update) => {
      if update is Complete(msg) {
        events.push(msg)
      }
    })
    .unwrap()
  let streams : @signal_work.ScopedStreams[Unit, String, Unit, Unit] = work
    .streams(scope, 1, _ => (), (_, update) => {
      if update is Data(_, text) {
        events.push(text)
      }
    })
    .unwrap()
  assert_true(tasks.start(1, () => (), timeout=(1030UL, "expired")))
  assert_true(streams.start(1, () => ()))
  desktop.step(shaper) |> ignore
  assert_false(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 30)
  assert_eq(streams.post(1, Data(1UL, "host input")), Accepted)
  assert_true(desktop.needs_frame())
  desktop.step(shaper) |> ignore
  assert_eq(events, ["host input"])
  assert_eq(desktop.wait_ms(), 30)
  window.now += 30_000_000UL
  assert_true(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 0)
  desktop.step(shaper) |> ignore
  assert_eq(events, ["host input", "expired"])
  assert_eq(host.close(), 0)
  assert_eq(streams.post(1, Data(2UL, "late")), Dropped)
}
