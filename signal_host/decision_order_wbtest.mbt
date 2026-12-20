///|
/// Each decision must see just the input before it, without an intervening step.
fn edit_decision_batch(session : UInt32) -> @host.DispatchBatch {
  ax_batch([
    Events(1U, [
      typed(session, 1UL, "a"),
      Signal(1U, 0UL, CloseRequested),
      typed(session, 2UL, "b"),
    ]),
    Command(ToolbarAction(1U, 7U)),
    Events(1U, [typed(session, 3UL, "c")]),
    Command(AppQuitRequested(42UL)),
  ])
}

///|
test "close, toolbar and quit see preceding FormPort edits in the same batch" {
  let closes = []
  let presses = []
  let (desktop, win, _, forms, _) = ax_form_host(
    on_close=form => {
      closes.push(form.title)
      closes.length() == 2
    },
    on_toolbar_action=(form, i) => presses.push((i, form.title)),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(desktop.step(shaper), 0)
  let packet = last_ax(win)
  let title = packet.nodes[ax_node_by(packet, n => n.inline_value == "Fix login")]
  desktop.process(ax_batch([AxAction(1U, Focus(title.packed_id))])) |> ignore
  assert_eq(desktop.step(shaper), 0)
  assert_true(win.session != 0U)
  desktop.handle_events([mac_key(win.session, "a", mods=@engine.mod_meta)])
  assert_eq(forms.title, "Fix login")
  desktop.process(edit_decision_batch(win.session)) |> ignore
  assert_eq(closes, ["a", "abc"])
  assert_eq(presses, [(7U, "ab")])
  assert_eq(desktop.quit_token(), 42UL)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "close, toolbar and quit see preceding TextBuffer edits in the same batch" {
  let closes = []
  let presses = []
  let (desktop, win, _, first, _) = mac_two_fields(
    on_close=field => {
      closes.push(field.text())
      closes.length() == 2
    },
    on_toolbar_action=(field, i) => presses.push((i, field.text())),
  )
  let session = focus_first(desktop, win, first)
  desktop.process(edit_decision_batch(session)) |> ignore
  assert_eq(closes, ["a", "abc"])
  assert_eq(presses, [(7U, "ab")])
  assert_eq(desktop.quit_token(), 42UL)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "Retry defers close and preserves the rest of its Events only on refusal" {
  for allow in [true, false] {
    let seen = []
    let (desktop, win, field, first, _) = mac_two_fields(on_close=buf => {
      seen.push(buf.text())
      allow
    })
    let session = focus_first(desktop, win, first)
    let shaper = @engine.DeterministicMetricsShaper::new()
    win.answer = Retry
    desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
    assert_eq(desktop.step(shaper), 1)
    desktop.process(
      ax_batch([
        Events(1U, [
          typed(session, 1UL, "a"),
          Signal(1U, 0UL, CloseRequested),
          typed(session, 2UL, "b"),
        ]),
      ]),
    )
    |> ignore
    assert_eq(seen, [])
    assert_false(desktop.exit_requested())
    assert_true(desktop.needs_frame())
    assert_eq(desktop.step(shaper), 1)
    assert_eq(seen, [])
    assert_eq(field.text(), "")
    win.answer = Accepted
    assert_eq(desktop.step(shaper), 0)
    assert_eq(seen, ["a"])
    assert_eq(desktop.exit_requested(), allow)
    assert_eq(field.text(), if allow { "a" } else { "ab" })
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "Retry keeps toolbar actions in order between earlier and later input batches" {
  let seen = []
  let (desktop, win, field, first, _) = mac_two_fields(on_toolbar_action=(
    buf,
    i,
  ) => seen.push((i, buf.text())))
  let session = focus_first(desktop, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(desktop.step(shaper), 1)
  desktop.process(
    ax_batch([
      Events(1U, [typed(session, 1UL, "a")]),
      Command(ToolbarAction(1U, 2U)),
    ]),
  )
  |> ignore
  desktop.process(
    ax_batch([
      Events(1U, [typed(session, 2UL, "b")]),
      Command(ToolbarAction(1U, 3U)),
    ]),
  )
  |> ignore
  assert_eq(seen, [])
  assert_eq(field.text(), "")
  win.answer = Accepted
  assert_eq(desktop.step(shaper), 0)
  assert_eq(seen, [(2U, "a"), (3U, "ab")])
  assert_eq(desktop.shutdown(), 0)
}

///|
test "a refused quit behind Retry is cancelled only after acceptance" {
  let cancelled = []
  let mut asks = 0
  let (desktop, win, _) = list_host(
    on_close=() => {
      asks += 1
      false
    },
    cancel_quit=token => cancelled.push(token),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  assert_eq(desktop.step(shaper), 1)
  desktop.process(ax_batch([Command(AppQuitRequested(61UL))])) |> ignore
  assert_eq(asks, 0)
  assert_eq(cancelled, [])
  assert_true(desktop.needs_frame())
  win.answer = Accepted
  assert_eq(desktop.step(shaper), 0)
  assert_eq(asks, 1)
  assert_eq(cancelled, [61UL])
  assert_false(desktop.exit_requested())
  assert_eq(desktop.quit_token(), 0UL)
  assert_eq(desktop.shutdown(), 0)
  assert_eq(cancelled, [61UL])
}

///|
test "shutdown cancels a queued quit or retains its token without a cancel callback" {
  for can_cancel in [true, false] {
    let cancelled = []
    let cancel : ((UInt64) -> Unit)? = if can_cancel {
      Some(token => cancelled.push(token))
    } else {
      None
    }
    let (desktop, win, _) = list_host(on_close=() => true, cancel_quit?=cancel)
    win.answer = Retry
    assert_eq(desktop.step(@engine.DeterministicMetricsShaper::new()), 1)
    desktop.process(ax_batch([Command(AppQuitRequested(71UL))])) |> ignore
    assert_eq(cancelled, [])
    assert_eq(desktop.quit_token(), 0UL)
    assert_false(desktop.exit_requested())
    assert_eq(desktop.shutdown(), 0)
    assert_eq(cancelled, if can_cancel { [71UL] } else { [] })
    assert_eq(desktop.quit_token(), if can_cancel { 0UL } else { 71UL })
  }
}

///|
/// How a hide, a decision and a show reach the host after a `Retry`.
priv enum HiddenDecision {
  /// Hide, close and show, each in its own event batch.
  CloseApart
  /// Hide, close and show in one event batch.
  CloseTogether
  /// Hide, a quit request and show in one dispatch batch.
  QuitTogether
}

///|
fn check_hidden_decision(order : HiddenDecision) -> Unit raise {
  let seen = []
  let (desktop, win, _, first, _) = mac_two_fields(on_close=buf => {
    seen.push(buf.text())
    true
  })
  focus_first(desktop, win, first) |> ignore
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = desktop.host.driver()
  win.answer = Retry
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(desktop.step(shaper), 1)
  let accepted_before = driver.accepted_frames()
  win.answer = Accepted
  let submits = win.submits
  let hide : @engine.HostEvent = Signal(1U, 0UL, WindowOccluded)
  let show : @engine.HostEvent = Signal(1U, 0UL, WindowExposed)
  match order {
    CloseApart => {
      desktop.handle_events([hide])
      // Hiding immediately retired the in-flight Retry without faking Accepted.
      assert_false(driver.graph().is_write_gate_closed())
      assert_true(driver.staged_packet() is None)
      assert_eq(driver.accepted_frames(), accepted_before)
      assert_true(driver.is_occluded())
      desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
      // Gate is already open, so close settles immediately while still hidden.
      assert_eq(seen, [""])
      assert_true(desktop.exit_requested())
      assert_eq(win.submits, submits)
      assert_false(desktop.needs_frame())
      desktop.step(shaper) |> ignore
      assert_eq(win.submits, submits)
    }
    CloseTogether =>
      desktop.handle_events([hide, Signal(1U, 0UL, CloseRequested), show])
    QuitTogether =>
      desktop.process(
        ax_batch([
          Events(1U, [hide]),
          Command(AppQuitRequested(42UL)),
          Events(1U, [show]),
        ]),
      )
      |> ignore
  }
  // In every order, hiding retired the in-flight frame so the decision settled
  // at once without waiting for exposure or sending a hidden packet.
  assert_false(driver.graph().is_write_gate_closed())
  assert_true(driver.staged_packet() is None)
  assert_eq(driver.accepted_frames(), accepted_before)
  assert_eq(seen, [""])
  assert_true(desktop.exit_requested())
  assert_true(driver.is_occluded())
  assert_eq(win.submits, submits)
  if order is QuitTogether {
    assert_eq(desktop.quit_token(), 42UL)
  }
  assert_eq(desktop.shutdown(), 0)
}

///|
test "a close behind Retry in a hidden window settles once hide retires the frame" {
  check_hidden_decision(CloseApart)
}

///|
test "a hide, close and show in one batch behind Retry settle the close" {
  check_hidden_decision(CloseTogether)
}

///|
test "a hide, quit and show in one dispatch behind Retry settle the quit" {
  check_hidden_decision(QuitTogether)
}

///|
test "a close decided at once sees the window as it was, not a later hide" {
  let hidden_at_close = []
  let occluded : Ref[() -> Bool] = Ref(() => false)
  let (desktop, win, _, first, _) = mac_two_fields(on_close=_ => {
    hidden_at_close.push((occluded.val)())
    false
  })
  occluded.val = () => desktop.host.driver().is_occluded()
  focus_first(desktop, win, first) |> ignore
  desktop.handle_events([
    Signal(1U, 0UL, CloseRequested),
    Signal(1U, 0UL, WindowOccluded),
  ])
  assert_eq(hidden_at_close, [false])
  assert_true(desktop.host.driver().is_occluded())
  assert_false(desktop.exit_requested())
  assert_eq(desktop.shutdown(), 0)
}
