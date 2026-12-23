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
  desktop.process(
    ax_batch([AxAction(1U, Focus(title.packed_id), rev=packet.rev)]),
  )
  |> ignore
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

///|
test "Retry + CloseRequested then WindowOccluded settles close with preceding input and no stall" {
  for allow in [false, true] {
    for same_batch in [false, true] {
      let seen : Array[(String, Bool)] = []
      let occluded : Ref[() -> Bool] = Ref(() => false)
      let (desktop, win, field, first, _) = mac_two_fields(on_close=buf => {
        seen.push((buf.text(), (occluded.val)()))
        allow
      })
      let driver = desktop.host.driver()
      occluded.val = () => driver.is_occluded()
      let session = focus_first(desktop, win, first)
      let shaper = @engine.DeterministicMetricsShaper::new()
      win.answer = Retry
      desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
      assert_eq(desktop.step(shaper), 1)
      assert_true(driver.phase() is InFlight)

      desktop.handle_events([typed(session, 1UL, "a")])
      assert_eq(field.text(), "")
      if same_batch {
        desktop.handle_events([
          Signal(1U, 0UL, CloseRequested),
          Signal(1U, 0UL, WindowOccluded),
        ])
      } else {
        desktop.handle_events([Signal(1U, 0UL, CloseRequested)])
        assert_eq(seen, [])
        assert_true(driver.phase() is InFlight)
        desktop.handle_events([Signal(1U, 0UL, WindowOccluded)])
      }

      // Decision settled immediately, saw input 'a' landed and window still visible (not occluded yet).
      assert_eq(seen, [("a", false)])
      assert_eq(field.text(), "a")
      assert_true(driver.phase() is Idle)
      assert_false(driver.graph().is_write_gate_closed())
      assert_eq(desktop.exit_requested(), allow)
      // When close was refused, the trailing WindowOccluded applied normally afterwards,
      // and subsequent steps while hidden never stall with SubmitStalled.
      // When close was accepted, exit_requested ends the run (needs_frame is false).
      assert_false(desktop.needs_frame())
      if !allow {
        assert_true(driver.is_occluded())
        let submits_after = win.submits
        for _ in 0..<125 {
          desktop.step(shaper) |> ignore
          desktop.check_stall()
        }
        assert_eq(win.submits, submits_after)
      } else {
        desktop.check_stall()
      }
      assert_eq(desktop.shutdown(), 0)
    }
  }
}

///|
test "Retry + AppQuitRequested then WindowOccluded settles quit with preceding input and no stall" {
  for allow in [false, true] {
    let seen : Array[(String, Bool)] = []
    let occluded : Ref[() -> Bool] = Ref(() => false)
    let (desktop, win, field, first, _) = mac_two_fields(on_close=buf => {
      seen.push((buf.text(), (occluded.val)()))
      allow
    })
    let driver = desktop.host.driver()
    occluded.val = () => driver.is_occluded()
    let session = focus_first(desktop, win, first)
    let shaper = @engine.DeterministicMetricsShaper::new()
    win.answer = Retry
    desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
    assert_eq(desktop.step(shaper), 1)
    assert_true(driver.phase() is InFlight)

    desktop.handle_events([typed(session, 1UL, "q")])
    desktop.process(ax_batch([Command(AppQuitRequested(77UL))])) |> ignore
    assert_eq(seen, [])
    assert_true(driver.phase() is InFlight)

    desktop.handle_events([Signal(1U, 0UL, WindowOccluded)])
    assert_eq(seen, [("q", false)])
    assert_eq(field.text(), "q")
    assert_true(driver.phase() is Idle)
    assert_eq(desktop.exit_requested(), allow)
    assert_eq(desktop.quit_token(), if allow { 77UL } else { 0UL })
    assert_false(desktop.needs_frame())
    if !allow {
      assert_true(driver.is_occluded())
      let submits_after = win.submits
      for _ in 0..<125 {
        desktop.step(shaper) |> ignore
        desktop.check_stall()
      }
      assert_eq(win.submits, submits_after)
    } else {
      desktop.check_stall()
    }
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "Retry + ToolbarAction then WindowOccluded settles toolbar with preceding input and applies hide" {
  let seen : Array[(UInt32, String, Bool)] = []
  let occluded : Ref[() -> Bool] = Ref(() => false)
  let (desktop, win, field, first, _) = mac_two_fields(on_toolbar_action=(
    buf,
    i,
  ) => seen.push((i, buf.text(), (occluded.val)())))
  let driver = desktop.host.driver()
  occluded.val = () => driver.is_occluded()
  let session = focus_first(desktop, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(desktop.step(shaper), 1)
  assert_true(driver.phase() is InFlight)

  desktop.handle_events([typed(session, 1UL, "t")])
  desktop.process(ax_batch([Command(ToolbarAction(1U, 9U))])) |> ignore
  assert_eq(seen, [])
  assert_true(driver.phase() is InFlight)

  desktop.handle_events([Signal(1U, 0UL, WindowOccluded)])
  assert_eq(seen, [(9U, "t", false)])
  assert_eq(field.text(), "t")
  assert_true(driver.phase() is Idle)
  assert_true(driver.is_occluded())
  let submits_after = win.submits
  for _ in 0..<125 {
    desktop.step(shaper) |> ignore
    desktop.check_stall()
  }
  assert_eq(win.submits, submits_after)
  assert_eq(desktop.shutdown(), 0)
}

///|
test "Retry + waiting decision followed by WindowOccluded then WindowExposed does not retire" {
  for kind in [0, 1, 2] {
    let closes : Array[(String, Bool)] = []
    let toolbars : Array[(UInt32, String, Bool)] = []
    let occluded : Ref[() -> Bool] = Ref(() => false)
    let (desktop, win, field, first, _) = mac_two_fields(
      on_close=buf => {
        closes.push((buf.text(), (occluded.val)()))
        false
      },
      on_toolbar_action=(buf, i) => {
        toolbars.push((i, buf.text(), (occluded.val)()))
      },
    )
    let driver = desktop.host.driver()
    occluded.val = () => driver.is_occluded()
    let session = focus_first(desktop, win, first)
    let shaper = @engine.DeterministicMetricsShaper::new()
    win.answer = Retry
    desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
    assert_eq(desktop.step(shaper), 1)
    assert_true(driver.phase() is InFlight)

    // Queue preceding input, the waiting decision, then Occluded followed by Exposed.
    let items : Array[@host.DispatchItem] = [
      Events(1U, [typed(session, 1UL, "x")]),
    ]
    if kind == 0 {
      items.push(Events(1U, [Signal(1U, 0UL, CloseRequested)]))
    } else if kind == 1 {
      items.push(Command(AppQuitRequested(88UL)))
    } else {
      items.push(Command(ToolbarAction(1U, 5U)))
    }
    items.push(
      Events(1U, [
        Signal(1U, 0UL, WindowOccluded),
        Signal(1U, 0UL, WindowExposed),
      ]),
    )
    desktop.process(ax_batch(items)) |> ignore

    // Last visibility signal is WindowExposed: must NOT retire in-flight frame.
    assert_true(driver.phase() is InFlight)
    assert_false(driver.is_occluded())
    assert_eq(field.text(), "")
    assert_eq(closes, [])
    assert_eq(toolbars, [])

    // Once the frame is accepted, the decision settles normally with input landed.
    win.answer = Accepted
    assert_eq(desktop.step(shaper), 0)
    assert_true(driver.phase() is Idle)
    assert_false(driver.is_occluded())
    assert_eq(field.text(), "x")
    if kind == 2 {
      assert_eq(toolbars, [(5U, "x", false)])
    } else {
      assert_eq(closes, [("x", false)])
    }
    assert_eq(desktop.shutdown(), 0)
  }
}
