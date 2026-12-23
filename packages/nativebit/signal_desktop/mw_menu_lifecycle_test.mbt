///|
test "MenuCommand(0) routes to on_app_menu, else primary window, else dropped" {
  // Case 1: on_app_menu takes precedence over primary window's on_menu_command.
  let backend1 = @signal_desktop.HeadlessWindows::new()
  let app_menu_hits : Array[(UInt64, UInt32)] = []
  let primary_hits : Array[(UInt64, UInt32)] = []
  let group1 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend1.create(req),
    cancel_quit=_ => (),
    on_app_menu=(rev, item) => app_menu_hits.push((rev, item)),
  )
  group1.turn(m => {
    m.open(one_text, primary=true, on_menu_command=(rev, item) => {
      primary_hits.push((rev, item))
    })
    |> ignore
  })
  group1.dispatch(batch([Command(MenuCommand(0U, 5UL, 11U))]), _ => ())
  assert_eq(app_menu_hits, [(5UL, 11U)])
  assert_eq(primary_hits, [])
  group1.finish()

  // Case 2: without on_app_menu, MenuCommand(0) routes to the primary window.
  let backend2 = @signal_desktop.HeadlessWindows::new()
  let p_hits : Array[(UInt64, UInt32)] = []
  let other_hits : Array[(UInt64, UInt32)] = []
  let group2 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend2.create(req),
    cancel_quit=_ => (),
  )
  group2.turn(m => {
    m.open(one_text, primary=false, on_menu_command=(rev, item) => {
      other_hits.push((rev, item))
    })
    |> ignore
    m.open(one_text, primary=true, on_menu_command=(rev, item) => {
      p_hits.push((rev, item))
    })
    |> ignore
  })
  group2.dispatch(batch([Command(MenuCommand(0U, 9UL, 22U))]), _ => ())
  assert_eq(p_hits, [(9UL, 22U)])
  assert_eq(other_hits, [])
  // Targeted MenuCommand(1, ...) still goes to window 1.
  group2.dispatch(batch([Command(MenuCommand(1U, 10UL, 33U))]), _ => ())
  assert_eq(other_hits, [(10UL, 33U)])
  // Unknown window id is dropped.
  group2.dispatch(batch([Command(MenuCommand(99U, 11UL, 44U))]), _ => ())
  assert_eq(p_hits, [(9UL, 22U)])
  assert_eq(other_hits, [(10UL, 33U)])
  group2.finish()

  // Case 3: without on_app_menu and without a primary window, MenuCommand(0) is dropped.
  let backend3 = @signal_desktop.HeadlessWindows::new()
  let peer_hits : Array[(UInt64, UInt32)] = []
  let group3 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend3.create(req),
    cancel_quit=_ => (),
  )
  group3.turn(m => {
    m.open(one_text, primary=false, on_menu_command=(rev, item) => {
      peer_hits.push((rev, item))
    })
    |> ignore
  })
  group3.dispatch(batch([Command(MenuCommand(0U, 1UL, 2U))]), _ => ())
  assert_eq(peer_hits, [])
  group3.finish()
}

///|
test "MenuCommand holds behind an in-flight frame in FIFO order and sees prior input" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let actions : Array[String] = []
  let trace : Array[String] = []
  let mut sig1 : @signal_host.SignalHost? = None
  group.turn(m => {
    let w1 = m.open(() => probe_host(actions~), on_menu_command=(rev, item) => {
      let d = sig1.unwrap().host().driver()
      trace.push(
        "menu:\{rev}:\{item}:actions=\{actions.length()}:dark=\{d.dark_appearance()}",
      )
    })
    sig1 = m.host(w1)
  })
  let s1 = sig1.unwrap()
  let d1 = s1.host().driver()
  let pk1 = publish_ax_and_pack(s1, 0x20UL)
  let win1 = backend.window(1U).unwrap()

  // Put window 1 into Retry so its frame stays in flight.
  win1.set_answer(Retry)
  group.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(320, 240, 1.0))])]),
    _ => (),
  )
  group.step_all()
  assert_true(d1.phase() is InFlight)
  assert_false(s1.quit_ready())

  // Prior input (AxAction), then MenuCommand, then trailing input (AppearanceChanged).
  group.dispatch(
    batch([
      AxAction(1U, Press(pk1), rev=0U),
      Command(MenuCommand(1U, 7UL, 42U)),
      Events(1U, [Signal(1U, 0UL, AppearanceChanged(true))]),
    ]),
    _ => (),
  )
  group.advance()
  assert_eq(trace, [])
  assert_eq(actions, [])
  assert_false(d1.dark_appearance())

  // Once the frame is accepted, advance drains in FIFO: prior action runs before menu,
  // trailing AppearanceChanged runs after menu.
  win1.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(trace, ["menu:7:42:actions=1:dark=false"])
  assert_eq(actions, ["press"])
  assert_true(d1.dark_appearance())
  group.finish()
}

///|
test "MenuCommand held behind Retry unblocks on tail WindowOccluded, but not when followed by WindowExposed" {
  // Case A: tail WindowOccluded retires the in-flight frame so the menu runs without livelock.
  let backend_a = @signal_desktop.HeadlessWindows::new()
  let group_a = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_a.create(req),
    cancel_quit=_ => (),
  )
  let menu_a : Array[(UInt64, UInt32)] = []
  let mut sig_a : @signal_host.SignalHost? = None
  group_a.turn(m => {
    let w = m.open(one_text, on_menu_command=(r, i) => menu_a.push((r, i)))
    sig_a = m.host(w)
  })
  let d_a = sig_a.unwrap().host().driver()
  let win_a = backend_a.window(1U).unwrap()
  win_a.set_answer(Retry)
  group_a.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))])]),
    _ => (),
  )
  group_a.step_all()
  assert_true(d_a.phase() is InFlight)
  group_a.dispatch(
    batch([
      Command(MenuCommand(1U, 1UL, 10U)),
      Events(1U, [Signal(1U, 0UL, WindowOccluded)]),
    ]),
    _ => (),
  )
  group_a.advance()
  assert_eq(menu_a, [(1UL, 10U)])
  assert_true(d_a.is_occluded())
  assert_true(d_a.phase() is Idle)
  group_a.finish()

  // Case B: WindowOccluded followed by WindowExposed keeps the frame in flight until Accepted.
  let backend_b = @signal_desktop.HeadlessWindows::new()
  let group_b = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_b.create(req),
    cancel_quit=_ => (),
  )
  let menu_b : Array[(UInt64, UInt32)] = []
  let mut sig_b : @signal_host.SignalHost? = None
  group_b.turn(m => {
    let w = m.open(one_text, on_menu_command=(r, i) => menu_b.push((r, i)))
    sig_b = m.host(w)
  })
  let d_b = sig_b.unwrap().host().driver()
  let win_b = backend_b.window(1U).unwrap()
  win_b.set_answer(Retry)
  group_b.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))])]),
    _ => (),
  )
  group_b.step_all()
  assert_true(d_b.phase() is InFlight)
  group_b.dispatch(
    batch([
      Command(MenuCommand(1U, 2UL, 20U)),
      Events(1U, [
        Signal(1U, 0UL, WindowOccluded),
        Signal(1U, 0UL, WindowExposed),
      ]),
    ]),
    _ => (),
  )
  group_b.advance()
  assert_eq(menu_b, [])
  assert_true(d_b.phase() is InFlight)
  win_b.set_answer(Accepted)
  group_b.step_all()
  group_b.advance()
  assert_eq(menu_b, [(2UL, 20U)])
  assert_false(d_b.is_occluded())
  group_b.finish()
}

///|
test "MW-2: closing while Retry is in flight retires the frame, runs cleanups, releases shapes and destroys in order" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let closes = Ref(0)
  let mut sig1 : @signal_host.SignalHost? = None
  group.turn(m => {
    let w = m.open(
      () => probe_host(closes~),
      on_closing=() => backend.log().push("on_closing"),
      on_close_done=() => backend.log().push("on_close_done"),
    )
    sig1 = m.host(w)
  })
  let s1 = sig1.unwrap()
  let d1 = s1.host().driver()
  // Attach both scope cleanup and window-closing hook to verify teardown runs them behind Retry.
  let scope_cleaned = Ref(false)
  let driver_closing = Ref(false)
  d1
  .root()
  .unwrap()
  .scope()
  .on_cleanup(() => {
    scope_cleaned.val = true
    backend.log().push("scope_cleanup")
  })
  assert_true(
    d1.on_window_closing(d1.root_scope(), () => {
      driver_closing.val = true
      backend.log().push("driver_closing")
    }),
  )

  let win1 = backend.window(1U).unwrap()
  win1.set_answer(Retry)
  group.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(400, 300, 1.0))])]),
    _ => (),
  )
  group.step_all()
  assert_true(d1.phase() is InFlight)
  assert_true(d1.graph().is_write_gate_closed())

  group.turn(m => assert_true(m.close(1U)))
  group.flush()
  assert_true(scope_cleaned.val)
  assert_true(driver_closing.val)
  assert_eq(closes.val, 1)
  assert_true(s1.host().state() is Closed)
  assert_eq(d1.graph().deferred_cleanups(), 0)
  assert_false(d1.graph().is_write_gate_closed())
  assert_true(win1.destroyed())

  // Verify fixed order from on_closing through teardown to on_close_done.
  let log = backend.log()
  let idx_closing = log.search("on_closing").unwrap()
  let idx_driver_closing = log.search("driver_closing").unwrap()
  let idx_cleanup = log.search("scope_cleanup").unwrap()
  let idx_release = log.search("1:release").unwrap()
  let idx_destroy = log.search("1:destroy").unwrap()
  let idx_done = log.search("on_close_done").unwrap()
  assert_true(idx_closing < idx_driver_closing)
  assert_true(idx_driver_closing < idx_cleanup)
  assert_true(idx_cleanup < idx_release)
  assert_true(idx_release < idx_destroy)
  assert_true(idx_destroy < idx_done)
  group.finish()
}

///|
test "MW-4: close during dispatch only marks closing until outer flush" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let events : Array[String] = []
  group.turn(m => {
    m.open(one_text, on_closing=() => events.push("closing"), on_close_done=() => {
      events.push("done")
    })
    |> ignore
  })
  let win1 = backend.window(1U).unwrap()
  let submits_before = win1.submits()
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => ())
  // Marked closing immediately, frame demand cleared, but not yet torn down.
  assert_eq(group.ids(), [])
  assert_eq(group.live_count(), 0)
  assert_false(win1.frame_demand())
  assert_false(win1.destroyed())
  assert_eq(events, [])

  // step_all skips closing windows.
  group.step_all()
  assert_eq(win1.submits(), submits_before)
  assert_false(win1.destroyed())

  // flush outside dispatch tears the window down.
  group.flush()
  assert_true(win1.destroyed())
  assert_eq(events, ["closing", "done"])
  group.finish()
}

///|
test "MW-2/MW-4: AuxPanel cascades descending before owner, primary takes whole group, and UnknownOwner is rejected" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let create_calls = Ref(0)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      create_calls.val += 1
      backend.create(req)
    },
    cancel_quit=_ => (),
  )
  // UnknownOwner fails before create.
  let unknown_res = catch_err(() => {
    group.turn(m => m.open(one_text, role=AuxPanel(42U)) |> ignore)
  })
  assert_true(unknown_res is Some(@signal_desktop.UnknownOwner(42U)))
  assert_eq(create_calls.val, 0)

  let torn : Array[UInt32] = []
  let mut w1 = 0U
  let mut w2 = 0U
  let mut w3 = 0U
  let mut w4 = 0U
  group.turn(m => {
    w1 = m.open(one_text, role=Peer, on_close_done=() => torn.push(1U))
    w2 = m.open(one_text, role=AuxPanel(w1), on_close_done=() => torn.push(2U))
    w3 = m.open(one_text, role=AuxPanel(w2), on_close_done=() => torn.push(3U))
    w4 = m.open(one_text, role=Peer, on_close_done=() => torn.push(4U))
  })
  assert_eq(group.ids(), [w1, w2, w3, w4])

  // Closing w1 cascades to w2 and nested w3, leaving unrelated Peer w4 alive.
  group.turn(m => {
    assert_true(m.close(w1))
    // Opening a panel for an already-closing owner raises UnknownOwner.
    let closing_owner = catch_err(() => {
      m.open(one_text, role=AuxPanel(w1)) |> ignore
    })
    assert_true(closing_owner is Some(@signal_desktop.UnknownOwner(1U)))
  })
  assert_eq(group.ids(), [w4])
  group.flush()
  // Panels tear down in descending order before their owners.
  assert_eq(torn, [3U, 2U, 1U])
  assert_false(backend.window(w4).unwrap().destroyed())
  group.finish()
  assert_eq(torn, [3U, 2U, 1U, 4U])

  // Closing a primary window takes every other window (peers and panels) down with it.
  let backend2 = @signal_desktop.HeadlessWindows::new()
  let torn2 : Array[UInt32] = []
  let group2 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend2.create(req),
    cancel_quit=_ => (),
  )
  let mut p = 0U
  group2.turn(m => {
    p = m.open(one_text, primary=true, on_close_done=() => torn2.push(1U))
    let peer = m.open(one_text, role=Peer, on_close_done=() => torn2.push(2U))
    m.open(one_text, role=AuxPanel(peer), on_close_done=() => torn2.push(3U))
    |> ignore
  })
  group2.turn(m => assert_true(m.close(p)))
  assert_eq(group2.ids(), [])
  group2.flush()
  assert_eq(torn2, [3U, 2U, 1U])
  group2.finish()
}
