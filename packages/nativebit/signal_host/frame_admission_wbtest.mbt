///|
fn check_hidden_packet(retry~ : Bool) -> Unit raise {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let driver = host.driver()
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(mac.needs_frame())
  if retry {
    win.answer = Retry
    assert_eq(mac.step(shaper), 1)
    win.answer = Accepted
  }
  let submits = win.submits
  let accepted_before = driver.accepted_frames()
  let staged_before = driver.staged_frames()
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  // Hiding retires any in-flight frame without a fake Accepted.
  assert_false(driver.graph().is_write_gate_closed())
  assert_eq(driver.accepted_frames(), accepted_before)
  if retry {
    assert_true(driver.staged_packet() is None)
  }
  let needed = mac.needs_frame()
  let code = mac.step(shaper)
  assert_eq((needed, code, win.submits), (false, -2, submits))
  assert_false(driver.graph().is_write_gate_closed())
  assert_true(!mac.needs_frame())
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.submits, submits + 1)
  assert_eq(driver.staged_frames(), staged_before + 1)
  assert_eq(driver.accepted_frames(), accepted_before + 1)
  assert_true(!driver.graph().is_write_gate_closed())
}

///|
test "I2: hidden dirty scene waits for exposure without waking the host" {
  check_hidden_packet(retry=false)
}

///|
test "I2: hidden Retry retires in flight and restages on exposure without waking while hidden" {
  check_hidden_packet(retry=true)
}

///|
fn check_paused_work(occluded~ : Bool) -> Unit raise {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  if occluded {
    assert_eq(mac.step(shaper), 0)
    mac.handle_events([Signal(1U, win.now, WindowOccluded)])
  } else {
    win.answer = UnsupportedFeature
    assert_eq(mac.step(shaper), 2)
    win.answer = Accepted
  }
  let driver = host.driver()
  assert_true(!driver.graph().is_write_gate_closed())
  let scope = driver.root_scope()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let mut ticks = 0
  assert_true(work.on_frame(scope, () => ticks == 0, () => ticks += 1))
  assert_true(!mac.needs_frame())
  let replies = []
  let texts = []
  let stream = work
    .bind_append(scope, 1U, batch => {
      texts.push(batch.text)
      if occluded {
        driver.scene().mark_dirty(@engine.dirty_paint)
      }
    })
    .unwrap()
  assert_true(
    work.append(scope, Some(stream), 1UL, 1UL, "A", result => {
      replies.push(result)
    }),
  )
  assert_true(mac.needs_frame())
  let submits = win.submits
  assert_eq(mac.step(shaper), -2)
  assert_eq(replies, [Done])
  assert_eq(texts, ["A"])
  assert_eq(ticks, 0)
  assert_eq(win.submits, submits)
  assert_true(!mac.needs_frame())
  if occluded {
    mac.handle_events([Signal(1U, win.now, WindowExposed)])
  } else {
    mac.handle_events([Signal(1U, win.now, AppearanceChanged(true))])
  }
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), if occluded { 0 } else { -2 })
  assert_eq(ticks, 1)
  assert_eq(texts, ["A"])
}

///|
test "I2: hidden window runs commands and streams but defers frame tasks" {
  check_paused_work(occluded=true)
}

///|
test "I2: halted window runs commands and streams but defers frame tasks" {
  check_paused_work(occluded=false)
}

///|
test "I2: a while_hidden frame task runs in a hidden window without a packet" {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  mac.handle_events([Signal(1U, win.now, WindowOccluded)])
  let driver = host.driver()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let scope = driver.root_scope()
  let mut hidden_ticks = 0
  let mut visible_ticks = 0
  assert_true(
    work.on_frame(
      scope,
      () => hidden_ticks < 2,
      () => {
        hidden_ticks += 1
        driver.scene().mark_dirty(@engine.dirty_paint)
      },
      while_hidden=true,
    ),
  )
  assert_true(
    work.on_frame(scope, () => visible_ticks == 0, () => visible_ticks += 1),
  )
  let submits = win.submits
  for expected in [1, 2] {
    assert_true(mac.needs_frame())
    assert_eq(mac.step(shaper), -2)
    assert_eq(hidden_ticks, expected)
  }
  assert_eq(visible_ticks, 0)
  assert_eq(win.submits, submits)
  assert_false(mac.needs_frame())
  mac.handle_events([Signal(1U, win.now, WindowExposed)])
  assert_eq(mac.step(shaper), 0)
  assert_eq((hidden_ticks, visible_ticks), (2, 1))
  assert_eq(win.submits, submits + 1)
  assert_eq(mac.shutdown(), 0)
}

///|
test "on_frame polls once per active step and otherwise leaves the host idle" {
  let (desktop, _, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let d = host.driver()
  let work = @signal_work.FrameWork::install(d).unwrap()
  assert_false(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 250)
  let owner = d.root_scope().child()
  let mut active = true
  let mut polls = 0
  assert_true(work.on_frame(owner, () => active, () => polls += 1))
  for expected in [1, 2] {
    assert_true(desktop.needs_frame())
    assert_eq(desktop.wait_ms(), 8)
    desktop.step(shaper) |> ignore
    assert_eq(polls, expected)
  }
  active = false
  assert_false(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 250)
  desktop.step(shaper) |> ignore
  assert_eq(polls, 2)
  active = true
  assert_true(desktop.needs_frame())
  owner.dispose()
  assert_false(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 250)
  desktop.step(shaper) |> ignore
  assert_eq(polls, 2)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "on_frame skips every Retry resend until the gate reopens" {
  let (desktop, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let d = host.driver()
  let work = @signal_work.FrameWork::install(d).unwrap()
  let mut polls = 0
  assert_true(work.on_frame(d.root_scope(), () => true, () => polls += 1))
  d.scene().mark_dirty(@engine.dirty_paint)
  win.answer = Retry
  assert_eq(desktop.step(shaper), 1)
  assert_eq(polls, 1)
  assert_true(d.graph().is_write_gate_closed())
  assert_eq(desktop.step(shaper), 1)
  assert_eq(polls, 1)
  win.answer = Accepted
  assert_eq(desktop.step(shaper), 0)
  assert_false(d.graph().is_write_gate_closed())
  assert_eq(polls, 1)
  desktop.step(shaper) |> ignore
  assert_eq(polls, 2)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "CloseRequested ends frame demand with an active poller" {
  let (desktop, _, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let d = host.driver()
  let work = @signal_work.FrameWork::install(d).unwrap()
  let mut polls = 0
  assert_true(work.on_frame(d.root_scope(), () => true, () => polls += 1))
  desktop.step(shaper) |> ignore
  assert_eq(polls, 1)
  assert_true(desktop.needs_frame())
  desktop.process(ax_batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]))
  |> ignore
  assert_true(desktop.exit_requested())
  assert_false(desktop.needs_frame())
  assert_eq(desktop.wait_ms(), 250)
  // Both desktop loops break before the next step and shut down immediately.
  assert_eq(desktop.shutdown(), 0)
  assert_eq(polls, 1)
}
