///|
fn check_mutations_blocked(
  group : @signal_desktop.SignalWindowGroup,
  target_id : UInt32,
  tag : String,
  results : Array[String],
) -> Unit {
  let m = group.manager()
  let open_err = catch_err(() => m.open(one_text) |> ignore)
  let turn_err = catch_err(() => group.turn(_ => ()))
  let closed = m.close(target_id)
  let quit = m.request_quit()
  let ok = open_err is Some(@signal_desktop.OutsideTurn) &&
    turn_err is Some(@signal_desktop.OutsideTurn) &&
    !closed &&
    !quit
  results.push("\{tag}:\{ok}")
}

///|
test "MW-3: reentrancy guards reject open, close, request_quit and nested turn inside all callbacks" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let results : Array[String] = []
  let group_ref : Ref[@signal_desktop.SignalWindowGroup?] = Ref(None)
  let w1_ref = Ref(0U)
  let after_step_checked = Ref(false)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
    on_app_menu=(_, _) => {
      check_mutations_blocked(
        group_ref.val.unwrap(),
        w1_ref.val,
        "on_app_menu",
        results,
      )
    },
  )
  group_ref.val = Some(group)

  // Nested turn inside turn is rejected with OutsideTurn.
  group.turn(m => {
    let nested = catch_err(() => group.turn(_ => ()))
    assert_true(nested is Some(@signal_desktop.OutsideTurn))
    w1_ref.val = m.open(
      one_text,
      on_close=() => {
        check_mutations_blocked(group, w1_ref.val, "on_close", results)
        true
      },
      on_menu_command=(_, _) => {
        check_mutations_blocked(group, w1_ref.val, "on_menu_command", results)
      },
      after_step=_ => {
        if !after_step_checked.val {
          after_step_checked.val = true
          check_mutations_blocked(group, w1_ref.val, "after_step", results)
        }
      },
      on_closing=() => {
        check_mutations_blocked(group, w1_ref.val, "on_closing", results)
      },
      on_close_done=() => {
        check_mutations_blocked(group, w1_ref.val, "on_close_done", results)
      },
    )
    // A second window stays alive while we test callbacks on window 1.
    m.open(one_text) |> ignore
  })

  // Also check after_step during step_all (outside open).
  after_step_checked.val = false
  group.step_all()
  assert_true(after_step_checked.val)

  // Trigger on_app_menu and on_menu_command.
  group.dispatch(
    batch([
      Command(MenuCommand(0U, 1UL, 1U)),
      Command(MenuCommand(w1_ref.val, 1UL, 2U)),
    ]),
    _ => (),
  )

  // Trigger on_close -> marks closing -> flush triggers on_closing and on_close_done.
  group.dispatch(
    batch([Events(w1_ref.val, [Signal(w1_ref.val, 0UL, CloseRequested)])]),
    _ => (),
  )
  group.flush()

  assert_eq(results, [
    "after_step:true", "after_step:true", "on_app_menu:true", "on_menu_command:true",
    "on_close:true", "on_closing:true", "on_close_done:true",
  ])
  // Window 2 was never closed by any forbidden call inside callbacks.
  assert_eq(group.ids(), [2U])
  group.finish()
}

///|
test "MW-5: dispatch acks each batch exactly once across queueing, callbacks and replay" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let acks : Array[UInt64] = []
  let cancelled : Array[UInt64] = []
  let menu_hits : Array[UInt32] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
    on_app_menu=(_, item) => menu_hits.push(item),
  )
  let refuse = Ref(true)
  group.turn(m => {
    m.open(one_text, on_close=() => !refuse.val) |> ignore
    m.open(one_text, on_close=() => true) |> ignore
  })

  // Hold window 1 in flight so quit stays pending across batches.
  let win1 = backend.window(1U).unwrap()
  win1.set_answer(Retry)
  group.dispatch(
    {
      items: [
        Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))]),
        Command(MenuCommand(0U, 1UL, 9U)),
      ],
      max_barrier_serial: 10UL,
    },
    s => acks.push(s),
  )
  group.step_all()

  // Batch 11 enters Pending(5) and queues a trailing menu command.
  group.dispatch(
    {
      items: [
        Command(AppQuitRequested(5UL)),
        Command(MenuCommand(0U, 2UL, 10U)),
      ],
      max_barrier_serial: 11UL,
    },
    s => acks.push(s),
  )
  // Batch 12 arrives while Pending(5); queued and still acked immediately.
  group.dispatch(
    { items: [Command(MenuCommand(0U, 3UL, 11U))], max_barrier_serial: 12UL, },
    s => acks.push(s),
  )
  assert_eq(acks, [10UL, 11UL, 12UL])
  assert_eq(menu_hits, [9U])

  // Resolving the quit as refused replays queued items without any extra ack.
  win1.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(cancelled, [5UL])
  assert_eq(menu_hits, [9U, 10U, 11U])
  assert_eq(acks, [10UL, 11UL, 12UL])
  group.finish()
}

///|
test "MW-5: drive end-to-end acknowledges every polled batch exactly once" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let batches : Array[@host.DispatchBatch] = [
    {
      items: [Events(2U, [Signal(2U, 0UL, ViewportChanged(320, 200, 1.0))])],
      max_barrier_serial: 101UL,
    },
    {
      items: [
        Command(AppQuitRequested(10UL)),
        Events(1U, [Signal(1U, 0UL, AppearanceChanged(true))]),
      ],
      max_barrier_serial: 102UL,
    },
    { items: [Command(AppQuitRequested(11UL))], max_barrier_serial: 103UL, },
    {
      items: [Events(2U, [Signal(2U, 0UL, CloseRequested)])],
      max_barrier_serial: 104UL,
    },
    {
      items: [Events(1U, [Signal(1U, 0UL, CloseRequested)])],
      max_barrier_serial: 105UL,
    },
  ]
  let cursor = Ref(0)
  let acks : Array[UInt64] = []
  let cancelled : Array[UInt64] = []
  let allow_w1 = Ref(false)
  let mut sig1 : @signal_host.SignalHost? = None
  @signal_desktop.drive(
    m => {
      let w1 = m.open(one_text, on_close=() => allow_w1.val)
      m.open(one_text, on_close=() => true) |> ignore
      sig1 = m.host(w1)
      // Hold window 2 in flight on its next submit (triggered by batch 101).
      backend.window(2U).unwrap().set_answer(Retry)
    },
    on_turn=_ => {
      // After batch 103, allow window 2's frame to accept so Pending(10) resolves and replays.
      if cursor.val == 3 {
        backend.window(2U).unwrap().set_answer(Accepted)
      }
      if cursor.val == 4 {
        allow_w1.val = true
      }
    },
    create=req => backend.create(req),
    poll=(_, _) => {
      let i = cursor.val
      cursor.val += 1
      if i < batches.length() {
        batches[i]
      } else {
        { items: [], max_barrier_serial: 0UL, }
      }
    },
    ack=s => acks.push(s),
    cancel_quit=t => cancelled.push(t),
  )
  assert_eq(acks, [101UL, 102UL, 103UL, 104UL, 105UL])
  // Token 11 was rejected as duplicate while 10 was pending; token 10 was then refused by window 1.
  assert_eq(cancelled, [11UL, 10UL])
  // The replayed AppearanceChanged reached window 1.
  assert_true(sig1.unwrap().host().driver().dark_appearance())
  // SignalHost never saw AppQuitRequested directly.
  assert_eq(sig1.unwrap().quit_token(), 0UL)
}

///|
test "MW-6: Pending(t) splits same-batch FIFO, freezes ready windows, retires hidden in-flight voter, and replays tail on refusal" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled : Array[UInt64] = []
  let acks : Array[UInt64] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
  )
  let mut sig_a : @signal_host.SignalHost? = None
  let mut sig_b : @signal_host.SignalHost? = None
  let mut buf_b : @signal.TextBuffer? = None
  let ask_log : Array[String] = []
  group.turn(m => {
    let a = m.open(one_text, on_close=() => {
      ask_log.push("A:refuse")
      false
    })
    let b = m.open(one_text, on_close=() => {
      let txt = buf_b.unwrap().text()
      ask_log.push("B:allow:\{txt}")
      true
    })
    sig_a = m.host(a)
    sig_b = m.host(b)
  })
  let sa = sig_a.unwrap()
  let sb = sig_b.unwrap()
  let da = sa.host().driver()
  let db = sb.host().driver()
  // Mount a focused text field in window B to observe B.Key in FIFO order.
  let b_text = @signal.TextBuffer::new(db.root_scope())
  buf_b = Some(b_text)
  let mut field_id : @engine.StableId? = None
  db.invoke_app(() => {
    let field = db
      .mount_text_field(db.root_scope(), db.root().unwrap(), 0x55UL, b_text)
      .unwrap()
    field_id = Some(field.id())
  })
  group.step_all()
  assert_true(db.focus_id(field_id.unwrap()))
  group.step_all()
  assert_true(sb.quit_ready())

  // Put window A into Retry so A is unready while B is ready.
  let win_a = backend.window(1U).unwrap()
  let win_b = backend.window(2U).unwrap()
  win_a.set_answer(Retry)
  group.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(400, 300, 1.0))])]),
    _ => (),
  )
  group.step_all()
  assert_true(da.phase() is InFlight)
  assert_false(sa.quit_ready())

  // Same batch: pre-quit B.Appearance -> Quit(7) -> B.Key('k') -> B.Close -> A.Occluded.
  let b_session = db.ime_session()
  group.dispatch(
    {
      items: [
        Events(2U, [Signal(2U, 0UL, AppearanceChanged(true))]),
        Command(AppQuitRequested(7UL)),
        Events(2U, [
          Key(2U, 0UL, 0U, 0U, Down, false, false, b_session, 1UL, "k", [
            InsertText(-1, 0, "k"),
          ]),
        ]),
        Events(2U, [Signal(2U, 0UL, CloseRequested)]),
        Events(1U, [Signal(1U, 0UL, WindowOccluded)]),
      ],
      max_barrier_serial: 42UL,
    },
    s => acks.push(s),
  )
  // Pre-quit item applied immediately; post-quit items queued; batch acked once.
  assert_eq(acks, [42UL])
  assert_true(db.dark_appearance())
  assert_eq(group.quit_state(), Pending(7UL))
  assert_eq(b_text.text(), "")
  assert_eq(group.ids(), [1U, 2U])
  assert_false(da.is_occluded())
  assert_eq(sa.quit_token(), 0UL)
  assert_eq(sb.quit_token(), 0UL)

  // Monotonic readiness: ready window B is frozen even if dirty; unready window A steps.
  db.scene().mark_dirty(@engine.dirty_paint)
  let a_submits_before = win_a.submits()
  let b_submits_before = win_b.submits()
  group.step_all()
  assert_eq(win_b.submits(), b_submits_before)
  assert_true(win_a.submits() > a_submits_before)
  assert_true(sb.quit_ready())

  // advance() sees A.Occluded at the tail of the group queue -> retires A's in-flight frame,
  // runs two-phase vote (A refuses, B still asked), cancels token 7, replays [B.Key, B.Close, A.Occluded].
  group.advance()
  assert_eq(cancelled, [7UL])
  assert_eq(group.quit_state(), Idle)
  // Vote asked A then B (B saw empty text before B.Key replayed), then replayed B.Key -> B.Close
  // asked B again (now seeing "k"!).
  assert_eq(ask_log, ["A:refuse", "B:allow:", "B:allow:k"])
  assert_eq(b_text.text(), "k")
  assert_eq(group.ids(), [1U])
  assert_true(da.is_occluded())
  assert_true(da.phase() is Idle)
  group.finish()
}

///|
test "MW-6: two-phase voting prepares every voter before asking any, never short-circuits, and asks no unguarded window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled : Array[UInt64] = []
  let confirmed : Array[UInt64] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
    confirm_quit=t => confirmed.push(t),
  )
  let actions1 : Array[String] = []
  let actions2 : Array[String] = []
  let ask_order : Array[String] = []
  let allow1 = Ref(false)
  let mut sig1 : @signal_host.SignalHost? = None
  let mut sig2 : @signal_host.SignalHost? = None
  group.turn(m => {
    let w1 = m.open(() => probe_host(actions=actions1), on_close=() => {
      // Two-phase guarantee: window 2's prepare_decision already ran before window 1's ask_close.
      ask_order.push("1:a1=\{actions1.length()}:a2=\{actions2.length()}")
      allow1.val
    })
    // Window 2 has no on_close: it is never asked, but the quit would close it, so its frame
    // in flight lands first.
    m.open(one_text) |> ignore
    let w3 = m.open(() => probe_host(actions=actions2), on_close=() => {
      ask_order.push("3:a1=\{actions1.length()}:a2=\{actions2.length()}")
      true
    })
    sig1 = m.host(w1)
    sig2 = m.host(w3)
  })
  let pk1 = publish_ax_and_pack(sig1.unwrap(), 0x20UL)
  let pk3 = publish_ax_and_pack(sig2.unwrap(), 0x20UL)

  // Put unguarded window 2 into Retry: the vote waits for it.
  let win2 = backend.window(2U).unwrap()
  win2.set_answer(Retry)
  group.dispatch(
    batch([Events(2U, [Signal(2U, 0UL, ViewportChanged(250, 150, 1.0))])]),
    _ => (),
  )
  group.step_all()
  assert_false(group.manager().host(2U).unwrap().quit_ready())

  // Queue AX actions on both guarded windows without stepping, then send Quit(5).
  // Both prepare_decision calls must run before either ask_close.
  group.dispatch(
    batch([
      AxAction(1U, Press(pk1), rev=0U),
      AxAction(3U, Press(pk3), rev=0U),
      Command(AppQuitRequested(5UL)),
    ]),
    _ => (),
  )
  assert_eq(ask_order, [])
  assert_eq(group.quit_state(), Pending(5UL))
  win2.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(ask_order, ["1:a1=1:a2=1", "3:a1=1:a2=1"])
  assert_eq(cancelled, [5UL])
  assert_eq(group.quit_state(), Idle)

  // Now allow both voters and send Quit(6): all allow -> Accepted(6) -> finish confirms 6.
  allow1.val = true
  ask_order.clear()
  group.dispatch(batch([Command(AppQuitRequested(6UL))]), _ => ())
  assert_eq(ask_order, ["1:a1=1:a2=1", "3:a1=1:a2=1"])
  assert_eq(group.quit_state(), Accepted(6UL))
  assert_eq(group.ids(), [])
  // Duplicate token while Accepted is cancelled immediately.
  group.dispatch(batch([Command(AppQuitRequested(7UL))]), _ => ())
  assert_eq(cancelled, [5UL, 7UL])
  group.finish()
  assert_eq(confirmed, [6UL])
}

///|
test "MW-6: duplicate, same-pending, zero and stale quit tokens follow atomic ownership" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled : Array[UInt64] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
  )
  group.turn(m => m.open(one_text, on_close=() => false) |> ignore)
  let win1 = backend.window(1U).unwrap()
  win1.set_answer(Retry)
  group.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))])]),
    _ => (),
  )
  group.step_all()

  // Token 0 is ignored; token 10 becomes pending; same token 10 is ignored; token 11 is cancelled.
  group.dispatch(
    batch([
      Command(AppQuitRequested(0UL)),
      Command(AppQuitRequested(10UL)),
      Command(AppQuitRequested(10UL)),
      Command(AppQuitRequested(11UL)),
    ]),
    _ => (),
  )
  assert_eq(group.quit_state(), Pending(10UL))
  assert_eq(cancelled, [11UL])

  // Resolve 10 as refused -> last_quit is 10; stale tokens <= 10 are immediately cancelled.
  win1.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(group.quit_state(), Idle)
  assert_eq(cancelled, [11UL, 10UL])

  group.dispatch(
    batch([Command(AppQuitRequested(10UL)), Command(AppQuitRequested(9UL))]),
    _ => (),
  )
  assert_eq(group.quit_state(), Idle)
  assert_eq(cancelled, [11UL, 10UL, 10UL, 9UL])
  group.finish()
}

///|
test "MW-6: closing the last voting window while Pending accepts and confirms the quit token" {
  // Case A: the sole window (which is guarded and unready) closes itself via manager.close.
  let backend_a = @signal_desktop.HeadlessWindows::new()
  let cancelled_a : Array[UInt64] = []
  let confirmed_a : Array[UInt64] = []
  let group_a = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_a.create(req),
    cancel_quit=t => cancelled_a.push(t),
    confirm_quit=t => confirmed_a.push(t),
  )
  group_a.turn(m => m.open(one_text, on_close=() => false) |> ignore)
  backend_a.window(1U).unwrap().set_answer(Retry)
  group_a.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(200, 200, 1.0))])]),
    _ => (),
  )
  group_a.step_all()
  group_a.dispatch(batch([Command(AppQuitRequested(20UL))]), _ => ())
  assert_eq(group_a.quit_state(), Pending(20UL))

  group_a.turn(m => assert_true(m.close(1U)))
  group_a.flush()
  assert_eq(group_a.quit_state(), Accepted(20UL))
  group_a.finish()
  assert_eq(confirmed_a, [20UL])
  assert_eq(cancelled_a, [])

  // Case B: an unguarded window remains when the last guarded window closes during Pending.
  let backend_b = @signal_desktop.HeadlessWindows::new()
  let cancelled_b : Array[UInt64] = []
  let confirmed_b : Array[UInt64] = []
  let group_b = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_b.create(req),
    cancel_quit=t => cancelled_b.push(t),
    confirm_quit=t => confirmed_b.push(t),
  )
  group_b.turn(m => {
    m.open(one_text) |> ignore
    m.open(one_text, on_close=() => false) |> ignore
  })
  backend_b.window(2U).unwrap().set_answer(Retry)
  group_b.dispatch(
    batch([Events(2U, [Signal(2U, 0UL, ViewportChanged(200, 200, 1.0))])]),
    _ => (),
  )
  group_b.step_all()
  group_b.dispatch(batch([Command(AppQuitRequested(21UL))]), _ => ())
  assert_eq(group_b.quit_state(), Pending(21UL))

  group_b.turn(m => assert_true(m.close(2U)))
  group_b.flush()
  group_b.advance()
  assert_eq(group_b.quit_state(), Accepted(21UL))
  assert_eq(group_b.ids(), [])
  group_b.finish()
  assert_eq(confirmed_b, [21UL])
  assert_eq(cancelled_b, [])
}

///|
test "MW-6: manager.request_quit closes without asking on_close in Idle and accepts Pending" {
  // Idle case: no confirm_quit or cancel_quit, on_close not invoked.
  let backend1 = @signal_desktop.HeadlessWindows::new()
  let cancels1 : Array[UInt64] = []
  let confirms1 : Array[UInt64] = []
  let asked1 = Ref(0)
  let group1 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend1.create(req),
    cancel_quit=t => cancels1.push(t),
    confirm_quit=t => confirms1.push(t),
  )
  group1.turn(m => {
    m.open(one_text, on_close=() => {
      asked1.val += 1
      false
    })
    |> ignore
    assert_eq(m.quit_state(), Idle)
    assert_true(m.request_quit())
  })
  assert_eq(asked1.val, 0)
  assert_eq(group1.ids(), [])
  assert_eq(group1.quit_state(), Idle)
  group1.finish()
  assert_eq(cancels1, [])
  assert_eq(confirms1, [])

  // Pending case: accepts the pending token without invoking on_close.
  let backend2 = @signal_desktop.HeadlessWindows::new()
  let cancels2 : Array[UInt64] = []
  let confirms2 : Array[UInt64] = []
  let asked2 = Ref(0)
  let group2 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend2.create(req),
    cancel_quit=t => cancels2.push(t),
    confirm_quit=t => confirms2.push(t),
  )
  group2.turn(m => {
    m.open(one_text, on_close=() => {
      asked2.val += 1
      false
    })
    |> ignore
  })
  backend2.window(1U).unwrap().set_answer(Retry)
  group2.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(240, 180, 1.0))])]),
    _ => (),
  )
  group2.step_all()
  group2.dispatch(batch([Command(AppQuitRequested(33UL))]), _ => ())
  assert_eq(group2.quit_state(), Pending(33UL))

  group2.turn(m => {
    assert_eq(m.quit_state(), Pending(33UL))
    assert_true(m.request_quit())
    assert_eq(m.quit_state(), Accepted(33UL))
  })
  assert_eq(asked2.val, 0)
  assert_eq(group2.ids(), [])
  group2.finish()
  assert_eq(cancels2, [])
  assert_eq(confirms2, [33UL])
}

///|
test "MW-6: error path while Pending cancels the token and teardown follows ack -> flush -> cancel/confirm" {
  // Error path: stall while Pending(30) cancels token 30 after ack and flush.
  let backend_err = @signal_desktop.HeadlessWindows::new()
  let order_err : Array[String] = []
  let poll_count = Ref(0)
  let err = catch_err(() => {
    @signal_desktop.drive(
      m => {
        m.open(one_text, on_close=() => true, on_close_done=() => {
          order_err.push("flush:done")
        })
        |> ignore
        backend_err.window(1U).unwrap().set_answer(Retry)
      },
      create=req => backend_err.create(req),
      poll=(_, _) => {
        poll_count.val += 1
        if poll_count.val == 1 {
          {
            items: [
              Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))]),
            ],
            max_barrier_serial: 1UL,
          }
        } else if poll_count.val == 2 {
          { items: [Command(AppQuitRequested(30UL))], max_barrier_serial: 2UL, }
        } else {
          { items: [], max_barrier_serial: 0UL, }
        }
      },
      ack=s => if s != 0UL { order_err.push("ack:\{s}") },
      cancel_quit=t => order_err.push("cancel:\{t}"),
      confirm_quit=t => order_err.push("confirm:\{t}"),
    )
  })
  assert_true(err is Some(@signal_host.SubmitStalled(Retry, 120)))
  assert_eq(order_err, ["ack:1", "ack:2", "flush:done", "cancel:30"])

  // Normal accepted quit path: ack -> flush -> confirm.
  let backend_ok = @signal_desktop.HeadlessWindows::new()
  let order_ok : Array[String] = []
  @signal_desktop.drive(
    m => {
      m.open(one_text, on_close=() => true, on_close_done=() => {
        order_ok.push("flush:done")
      })
      |> ignore
    },
    create=req => backend_ok.create(req),
    poll=(_, _) => {
      items: [Command(AppQuitRequested(40UL))],
      max_barrier_serial: 9UL,
    },
    ack=s => order_ok.push("ack:\{s}"),
    cancel_quit=t => order_ok.push("cancel:\{t}"),
    confirm_quit=t => order_ok.push("confirm:\{t}"),
  )
  assert_eq(order_ok, ["ack:9", "flush:done", "confirm:40"])
}
