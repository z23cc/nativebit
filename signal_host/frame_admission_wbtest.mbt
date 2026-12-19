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
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  let needed = mac.needs_frame()
  let code = mac.step(shaper)
  assert_eq((needed, code, win.submits), (false, -2, submits))
  assert_eq(driver.graph().is_write_gate_closed(), retry)
  assert_true(!mac.needs_frame())
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.submits, submits + 1)
  assert_true(!driver.graph().is_write_gate_closed())
}

///|
test "I2: hidden dirty scene waits for exposure without waking the host" {
  check_hidden_packet(retry=false)
}

///|
test "I2: hidden Retry waits for exposure without waking the host" {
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
