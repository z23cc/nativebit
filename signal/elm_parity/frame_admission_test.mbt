///|
test "I1: hiding retires an in-flight Retry and lets queued Replace run without a packet" {
  let (replay, app) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let driver = app.host.driver()
  let deliveries = []
  app.work
  .bind_replace(driver.root_scope(), 5U, text => {
    let closed = driver.graph().is_write_gate_closed()
    let reloaded = driver.reload_text(app.buffer.unwrap(), text)
    deliveries.push((text, closed, reloaded))
  })
  .unwrap()
  |> ignore
  let script =
    #|frame 1 accepted
    #|frame 2 retry
    #|stream_replace 1 1 0 "R"
    #|frame 3 accepted
    #|stream_replace 5 1 0 "New"
    #|signal occluded
  assert_eq(@signal_replay.replay_script(replay, script), [
    Some(Accepted),
    Some(Retry),
    None,
  ])
  // Hiding retired the in-flight frame without a fake Accepted: the gate opened,
  // the queued Replace ran on the hidden step, and no packet was submitted.
  assert_false(driver.graph().is_write_gate_closed())
  assert_true(driver.staged_packet() is None)
  assert_eq(driver.accepted_frames(), 1)
  assert_eq(deliveries, [("New", false, true)])
  assert_eq(app.text(), "New")
  assert_false(driver.needs_frame())
  // Exposure stages a fresh frame carrying the replaced text.
  assert_eq(
    @signal_replay.replay_script(replay, "frame 4 accepted\nsignal exposed"),
    [Some(Accepted)],
  )
  assert_false(driver.graph().is_write_gate_closed())
  assert_eq(driver.accepted_frames(), 2)
  assert_eq(deliveries.length(), 1)
  assert_eq(app.text(), "New")
  assert_eq(@signal_replay.replay_script(replay, "frame 5 accepted"), [None])
  assert_eq(deliveries.length(), 1)
  assert_eq(app.text(), "New")
}

///|
fn check_halted_retry(events : String, submits~ : Bool) -> Unit raise {
  let script =
    #|frame 1 accepted
    #|frame 2 unsupported_feature
    #|stream_replace 1 1 0 "R"
    #|frame 3 retry
    $|\{events}
  let elm = Ok(
    @element.replay_script(
      make_p25_elm(),
      script,
      @engine.DeterministicMetricsShaper::new(),
      @element.RecordingHostOutbound::new(),
      @element.MemoryClipboard::new(),
      replace_mapper=(_, text) => Some(SetLabel(text)),
    ),
  ) catch {
    e => Err(e)
  }
  let (replay, _) = make_p25_signal(@engine.DeterministicMetricsShaper::new())
  let signal = Ok(@signal_replay.replay_script(replay, script)) catch {
    e => Err(e)
  }
  if submits {
    let expected : Array[@engine.SubmitResult?] = [
      Some(Accepted),
      Some(UnsupportedFeature),
      Some(Retry),
    ]
    assert_eq(elm, Ok(expected))
    assert_eq(signal, Ok(expected))
  } else {
    assert_true(elm is Err(UnconsumedSubmitSpec(2, Retry)))
    assert_true(signal is Err(UnconsumedSubmitSpec(2, Retry)))
  }
}

///|
test "I3: unobserved appearance leaves Retry unconsumed after a halt" {
  check_halted_retry("signal appearance 1", submits=false)
}

///|
test "I3: a key with no action leaves Retry unconsumed after a halt" {
  check_halted_retry("key down code=0", submits=false)
}

///|
test "I3: blur without a focused field leaves Retry unconsumed after a halt" {
  check_halted_retry("signal focus 0", submits=false)
}

///|
test "I3: exposure consumes Retry after a halt" {
  check_halted_retry("signal exposed", submits=true)
}

///|
test "I3: clicking into a field consumes Retry after a halt" {
  check_halted_retry(
    "ptr down x=10 y=10 seq=1\nptr up x=10 y=10 seq=1",
    submits=true,
  )
}
