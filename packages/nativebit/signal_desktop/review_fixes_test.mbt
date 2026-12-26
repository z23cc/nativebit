///|
fn headless_group(
  backend : @signal_desktop.HeadlessWindows,
  cancelled? : Array[UInt64],
  confirmed? : Array[UInt64],
  on_app_menu? : (UInt64, UInt32) -> Unit,
) -> @signal_desktop.SignalWindowGroup {
  let cancelled = cancelled.unwrap_or([])
  let confirmed = confirmed.unwrap_or([])
  @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
    confirm_quit=t => confirmed.push(t),
    on_app_menu?,
  )
}

///|
/// Dispatch while the window is submitting. The group can finish a pending
/// vote or menu on the next advance, even when the window answered Retry.
fn during_submit(
  group : @signal_desktop.SignalWindowGroup,
  wid : UInt32,
  dispatch : () -> Unit raise,
) -> Unit raise {
  let sig = group.manager().host(wid).unwrap()
  let d = sig.host().driver()
  d.scene().mark_dirty(@engine.dirty_paint)
  let mut failure = None
  let result = d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    dispatch() catch {
      e => failure = Some(e)
    }
    Retry
  })
  if failure is Some(e) {
    raise e
  }
  assert_true(result is Staged(Retry))
  assert_false(d.is_in_frame())
}

///|
test "P1-1: closing the primary window asks every guarded window it takes" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let asked = []
  let peer_allows = Ref(false)
  group.turn(m => {
    m.open(one_text, primary=true, on_close=() => {
      asked.push("main")
      true
    })
    |> ignore
    m.open(one_text, on_close=() => {
      asked.push("peer")
      peer_allows.val
    })
    |> ignore
  })
  group.dispatch(
    batch([
      Events(1U, [
        Signal(1U, 0UL, CloseRequested),
        Signal(1U, 0UL, ViewportChanged(640, 480, 1.0)),
      ]),
    ]),
    _ => (),
  )
  // The peer's unsaved work keeps both open; the events after the close replay.
  assert_eq(asked, ["main", "peer"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), [1U, 2U])
  assert_true(group.manager().host(1U).unwrap().needs_frame())
  peer_allows.val = true
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => ())
  assert_eq(asked, ["main", "peer", "main", "peer"])
  assert_eq(group.ids(), [])
  group.flush()
  assert_true(backend.window(1U).unwrap().destroyed())
  assert_true(backend.window(2U).unwrap().destroyed())
}

///|
test "P1-1: closing an owner asks its guarded panels, not unrelated windows" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let asked = []
  let panel_allows = Ref(false)
  group.turn(m => {
    let owner = m.open(one_text)
    m.open(one_text, role=AuxPanel(owner), on_close=() => {
      asked.push("panel")
      panel_allows.val
    })
    |> ignore
    m.open(one_text, on_close=() => {
      asked.push("other")
      true
    })
    |> ignore
  })
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => ())
  assert_eq(asked, ["panel"])
  assert_eq(group.ids(), [1U, 2U, 3U])
  panel_allows.val = true
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => ())
  assert_eq(asked, ["panel", "panel"])
  assert_eq(group.ids(), [3U])
  group.finish()
}

///|
test "P1-1: a window close with nothing guarded to take stays the window's own decision" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let asked = []
  group.turn(m => {
    m.open(one_text, primary=true, on_close=() => {
      asked.push("main")
      false
    })
    |> ignore
    m.open(one_text) |> ignore
  })
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => ())
  assert_eq(asked, ["main"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), [1U, 2U])
  group.finish()
}

///|
test "P1-1: a quit arriving during a window-close vote waits behind earlier input, then decides" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = headless_group(backend, cancelled~, confirmed~)
  let actions3 : Array[String] = []
  let seen3 : Array[Array[String]] = []
  let sig3 : Ref[@signal_host.SignalHost?] = Ref(None)
  group.turn(m => {
    let owner = m.open(one_text)
    m.open(one_text, role=AuxPanel(owner), on_close=() => true) |> ignore
    let w3 = m.open(() => probe_host(actions=actions3), on_close=() => {
      seen3.push(actions3.copy())
      true
    })
    sig3.val = m.host(w3)
  })
  let pk3 = publish_ax_and_pack(sig3.val.unwrap(), 0x20UL)
  during_submit(group, 2U, () => {
    group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => {
      ()
    })
    assert_eq(group.quit_state(), Pending(0UL))
    group.dispatch(
      batch([AxAction(3U, Press(pk3), rev=0U), Command(AppQuitRequested(9UL))]),
      _ => (),
    )
    // The close vote keeps going; the quit waits in line behind window 3's input.
    assert_eq(group.quit_state(), Pending(0UL))
    assert_eq(actions3, [])
  })
  group.step_all()
  group.advance()
  // The close went through, window 3's input landed, and only then was it asked to quit.
  assert_eq(seen3, [["press"]])
  assert_eq(group.quit_state(), Accepted(9UL))
  group.finish()
  assert_eq(confirmed, [9UL])
  assert_eq(cancelled, [])
}

///|
test "P1-1: a refused window-close vote hands no token to the platform" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = headless_group(backend, cancelled~, confirmed~)
  group.turn(m => {
    m.open(one_text, primary=true, on_close=() => true) |> ignore
    m.open(one_text, on_close=() => false) |> ignore
  })
  during_submit(group, 2U, () => {
    group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => {
      ()
    })
    assert_eq(group.quit_state(), Pending(0UL))
  })
  group.step_all()
  group.advance()
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), [1U, 2U])
  group.finish()
  assert_eq(cancelled, [])
  assert_eq(confirmed, [])
}

///|
test "P1-2: a queued menu command does not run after its window closes" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let menus = []
  group.turn(m => {
    m.open(one_text, on_close=() => true, on_menu_command=(rev, item) => {
      menus.push((rev, item))
    })
    |> ignore
  })
  during_submit(group, 1U, () => {
    group.dispatch(
      batch([
        Events(1U, [Signal(1U, 0UL, CloseRequested)]),
        Command(MenuCommand(1U, 5UL, 7U)),
        Events(1U, [Signal(1U, 0UL, WindowOccluded)]),
      ]),
      _ => (),
    )
    assert_eq(group.ids(), [1U])
  })
  group.step_all()
  group.advance()
  assert_eq(menus, [])
  assert_eq(group.ids(), [])
  group.flush()
  assert_true(backend.window(1U).unwrap().destroyed())
}

///|
test "P1-3: a host another window drives is refused before any native window or cleanup" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let creates = Ref(0)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      creates.val += 1
      backend.create(req)
    },
    cancel_quit=_ => (),
  )
  let closes = Ref(0)
  let live = probe_host(closes~)
  group.turn(m => m.open(() => live) |> ignore)
  assert_eq(creates.val, 1)
  // A failing create must not get the chance to close the live window's host.
  backend.fail_next_create()
  let err = catch_err(() => group.turn(m => m.open(() => live) |> ignore))
  assert_true(err is Some(@signal_host.DriverInUse))
  assert_eq(creates.val, 1)
  assert_eq(closes.val, 0)
  assert_true(live.state() is Mounted)
  assert_eq(group.ids(), [1U])
  group.finish()
  assert_eq(closes.val, 1)
}

///|
test "P1-4: a live-resize error hands back the quit token of the batch it abandoned" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let acks : Array[UInt64] = []
  let polls = Ref(0)
  let err = catch_err(() => {
    @signal_desktop.drive(
      m => {
        m.open(one_text) |> ignore
        backend.window(1U).unwrap().set_answer(Retry)
      },
      create=req => backend.create(req),
      poll=(_, on_live_resize) => {
        polls.val += 1
        if polls.val == 1 {
          {
            items: [
              Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))]),
            ],
            max_barrier_serial: 0UL,
          }
        } else if polls.val <= 119 {
          { items: [], max_barrier_serial: 0UL, }
        } else {
          on_live_resize.unwrap()()
          { items: [Command(AppQuitRequested(55UL))], max_barrier_serial: 9UL, }
        }
      },
      tracking_poll=() => { items: [], max_barrier_serial: 0UL, },
      ack=s => if s != 0UL { acks.push(s) },
      cancel_quit=t => backend.log().push("cancel:\{t}"),
      confirm_quit=t => backend.log().push("confirm:\{t}"),
    )
  })
  assert_true(err is Some(@signal_host.SubmitStalled(Retry, 120)))
  assert_eq(acks, [9UL])
  let log = backend.log()
  assert_eq(log.filter(e => e.has_prefix("cancel:")), ["cancel:55"])
  assert_eq(log.filter(e => e.has_prefix("confirm:")), [])
  // ack, then teardown, then the token.
  assert_eq(log[log.length() - 2], "1:destroy")
  assert_eq(log[log.length() - 1], "cancel:55")
  assert_false(backend.window(1U).unwrap().frame_demand())
}

///|
test "P1-5: a voter whose run another decision ended is not asked" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let confirmed = []
  let group = headless_group(backend, confirmed~)
  let asked = []
  let host_b : Ref[@signal_host.SignalHost?] = Ref(None)
  group.turn(m => {
    m.open(one_text, on_close=() => {
      asked.push("A")
      host_b.val.unwrap().request_exit()
      true
    })
    |> ignore
    let b = m.open(one_text, on_close=() => {
      asked.push("B")
      true
    })
    host_b.val = m.host(b)
  })
  group.dispatch(batch([Command(AppQuitRequested(4UL))]), _ => ())
  assert_eq(asked, ["A"])
  assert_eq(group.quit_state(), Accepted(4UL))
  group.finish()
  assert_eq(confirmed, [4UL])
}

///|
test "P1-6: an open in progress refuses turns and defers teardown" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let inner_turn : Ref[Error?] = Ref(None)
  let torn_inside = Ref(true)
  group.turn(m => {
    let first = m.open(one_text)
    assert_true(m.close(first))
    m.open(() => {
      inner_turn.val = catch_err(() => group.turn(_ => ()))
      group.flush()
      torn_inside.val = backend.window(first).unwrap().destroyed()
      one_text()
    })
    |> ignore
  })
  assert_true(inner_turn.val is Some(@signal_desktop.OutsideTurn))
  assert_false(torn_inside.val)
  group.flush()
  assert_true(backend.window(1U).unwrap().destroyed())
  assert_eq(group.ids(), [2U])
  group.finish()
}

///|
test "P1-7: an application menu command waits for the primary window's input" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let app_menus = []
  let group = headless_group(backend, on_app_menu=(rev, item) => {
    app_menus.push((rev, item))
  })
  group.turn(m => {
    m.open(one_text, primary=true) |> ignore
    m.open(one_text) |> ignore
  })
  during_submit(group, 1U, () => {
    group.dispatch(batch([Command(MenuCommand(0U, 3UL, 4U))]), _ => ())
    group.advance()
    assert_eq(app_menus, [])
  })
  group.step_all()
  group.advance()
  assert_eq(app_menus, [(3UL, 4U)])
  group.finish()
}

///|
test "P1-7: windows an application menu command ended take no more input from its batch" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let host_b : Ref[@signal_host.SignalHost?] = Ref(None)
  let group = headless_group(backend, on_app_menu=(_, _) => {
    host_b.val.unwrap().request_exit()
  })
  group.turn(m => {
    m.open(one_text, primary=true) |> ignore
    let b = m.open(one_text)
    m.open(one_text, role=AuxPanel(b)) |> ignore
    host_b.val = m.host(b)
  })
  group.dispatch(
    batch([
      Command(MenuCommand(0U, 1UL, 1U)),
      Events(3U, [Signal(3U, 0UL, ViewportChanged(640, 480, 1.0))]),
    ]),
    _ => (),
  )
  // Closed at once, with its panel, before the rest of the batch.
  assert_eq(group.ids(), [1U])
  group.finish()
}

///|
test "P2: a direct flush inside a turn runs teardown hooks outside the turn" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let closed_from_hook = Ref(true)
  group.turn(m => {
    let b = Ref(0U)
    let a = m.open(one_text, on_close_done=() => {
      closed_from_hook.val = m.close(b.val)
    })
    b.val = m.open(one_text)
    assert_true(m.close(a))
    group.flush()
  })
  assert_false(closed_from_hook.val)
  assert_eq(group.ids(), [2U])
  group.finish()
}

///|
test "P2: while a vote waits, due work on a ready window does not spin the loop" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  group.turn(m => {
    m.open(one_text, on_close=() => true) |> ignore
    m.open(one_text) |> ignore
  })
  let frozen = group.manager().host(2U).unwrap()
  let driver = frozen.host().driver()
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let tasks : @signal_work.ScopedTasks[Unit, String] = work
    .tasks(driver.root().unwrap().scope(), 1, _ => (), (_, _) => ())
    .unwrap()
  assert_true(tasks.start(1, () => (), timeout=(1UL, "late")))
  assert_eq(frozen.wait_ms(), 0)
  during_submit(group, 1U, () => {
    group.dispatch(batch([Command(AppQuitRequested(6UL))]), _ => ())
    assert_eq(group.quit_state(), Pending(6UL))
    assert_eq(group.wait_ms(), 8)
  })
  group.finish()
}
