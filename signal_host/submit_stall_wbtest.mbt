///|
/// The stall `check_stall` raises captured as a value, `None` when it does
/// not fire. `MountFailed` cannot arise in these fixtures (the first step is
/// accepted), so the catch stays a catch-all.
fn stall_capture(mac : SignalHost) -> SignalRunError? {
  try mac.check_stall() catch {
    err => Some(err)
  } noraise {
    _ => None
  }
}

///|
/// Drives `count` consecutive `Retry` submits through the recording window
/// and checks the stall after each: the count the host reports and no stall
/// below 120. The frame is held in flight by the first `Retry`, so each step
/// resubmits it without new input.
fn stall_retry_rounds(
  mac : SignalHost,
  shaper : @engine.DeterministicMetricsShaper,
  count~ : Int32,
  base~ : Int32,
) -> Unit raise {
  for i in 0..<count {
    let report = mac.step_report(shaper)
    assert_eq(report.submitted, Some(Retry))
    assert_eq(report.code, 1)
    assert_eq(mac.unaccepted_submits(), base + i + 1)
    mac.check_stall()
  }
}

///|
/// The first accepted frame of the `list_host` fixture, with a repaint dirty
/// so the next step stages a fresh packet for the window to refuse.
fn stall_settled_host() -> (
  SignalHost,
  RecordingWindow,
  @runtime_abi.RuntimeHost,
  @engine.DeterministicMetricsShaper,
) raise {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step_report(shaper).submitted, Some(Accepted))
  assert_eq(mac.unaccepted_submits(), 0)
  assert_true(stall_capture(mac) is None)
  host.driver().scene().mark_dirty(@engine.dirty_paint)
  (mac, win, host, shaper)
}

///|
test "SignalHost stalls on the 120th consecutive Retry submit, not the 119th" {
  let (mac, win, _, shaper) = stall_settled_host()
  win.answer = Retry
  // Rounds 1..<120: every resubmit is counted and `check_stall` stays quiet.
  for round in 1..<120 {
    let report = mac.step_report(shaper)
    assert_eq(report.submitted, Some(Retry))
    assert_eq(report.code, 1)
    assert_eq(mac.unaccepted_submits(), round)
    assert_eq(win.submits, 1 + round)
    mac.check_stall()
  }
  let report = mac.step_report(shaper)
  assert_eq(report.submitted, Some(Retry))
  assert_eq(mac.unaccepted_submits(), 120)
  assert_eq(win.submits, 121)
  assert_true(stall_capture(mac) is Some(SubmitStalled(Retry, 120)))
  // Raising does not clear the count: the stall is still reported on demand.
  assert_eq(mac.unaccepted_submits(), 120)
  assert_true(stall_capture(mac) is Some(SubmitStalled(Retry, 120)))
}

///|
test "SignalHost clears the stall count on Accepted and stalls again at 120" {
  let (mac, win, host, shaper) = stall_settled_host()
  win.answer = Retry
  stall_retry_rounds(mac, shaper, count=119, base=0)
  win.answer = Accepted
  let accepted = mac.step_report(shaper)
  assert_eq(accepted.submitted, Some(Accepted))
  assert_eq(accepted.code, 0)
  assert_eq(mac.unaccepted_submits(), 0)
  assert_true(stall_capture(mac) is None)
  // A fresh refusal streak counts from zero, so the limit is a full 120 again.
  host.driver().scene().mark_dirty(@engine.dirty_paint)
  win.answer = Retry
  stall_retry_rounds(mac, shaper, count=119, base=0)
  let report = mac.step_report(shaper)
  assert_eq(report.submitted, Some(Retry))
  assert_eq(mac.unaccepted_submits(), 120)
  assert_true(stall_capture(mac) is Some(SubmitStalled(Retry, 120)))
}

///|
test "SignalHost does not count occluded rounds toward the stall" {
  let (mac, win, _, shaper) = stall_settled_host()
  win.answer = Retry
  stall_retry_rounds(mac, shaper, count=3, base=0)
  let submits = win.submits
  // Occluded, the held packet is not sent: more rounds than the limit pass
  // with the count frozen, so `check_stall` stays quiet throughout.
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  for _ in 0..<130 {
    let report = mac.step_report(shaper)
    assert_eq(report.submitted, None)
    assert_eq(mac.unaccepted_submits(), 3)
    assert_eq(win.submits, submits)
  }
  mac.check_stall()
  // Exposed again, the held packet resumes where the count left off.
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  let report = mac.step_report(shaper)
  assert_eq(report.submitted, Some(Retry))
  assert_eq(mac.unaccepted_submits(), 4)
  win.answer = Accepted
  assert_eq(mac.step_report(shaper).submitted, Some(Accepted))
  assert_eq(mac.unaccepted_submits(), 0)
}

///|
test "SignalHost counts every unaccepted submit result toward the stall" {
  let (mac, win, host, shaper) = stall_settled_host()
  let script : Array[@engine.SubmitResult] = [
    Retry,
    NeedFull,
    NeedReshape,
    NeedIconRefresh,
    UnsupportedFeature,
    Retry,
  ]
  let mut expected = 0
  for result in script {
    // Each result but `Retry` settles its frame, so dirty the paint to stage
    // the next packet; `submitted` proves the window really was asked.
    host.driver().scene().mark_dirty(@engine.dirty_paint)
    win.answer = result
    let report = mac.step_report(shaper)
    assert_eq(report.submitted, Some(result))
    expected += 1
    assert_eq(mac.unaccepted_submits(), expected)
    mac.check_stall()
  }
  host.driver().scene().mark_dirty(@engine.dirty_paint)
  win.answer = Accepted
  assert_eq(mac.step_report(shaper).submitted, Some(Accepted))
  assert_eq(mac.unaccepted_submits(), 0)
}

///|
test "SignalHost does not count steps that submit nothing" {
  let (mac, win, _, shaper) = stall_settled_host()
  assert_eq(mac.step_report(shaper).submitted, Some(Accepted))
  let submits = win.submits
  for _ in 0..<3 {
    let report = mac.step_report(shaper)
    assert_eq(report.submitted, None)
    assert_eq(report.code, -2)
    assert_eq(mac.unaccepted_submits(), 0)
    assert_eq(win.submits, submits)
  }
  assert_true(stall_capture(mac) is None)
}
