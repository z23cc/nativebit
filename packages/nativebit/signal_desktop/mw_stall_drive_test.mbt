///|
fn stall_window_to(
  group : @signal_desktop.SignalWindowGroup,
  wid : UInt32,
  win : @signal_desktop.HeadlessWindow,
  steps : Int32,
) -> Unit raise @signal_host.SignalRunError {
  win.set_answer(Retry)
  group.dispatch(
    batch([Events(wid, [Signal(wid, 0UL, ViewportChanged(320, 240, 1.0))])]),
    _ => (),
  )
  for _ in 0..<steps {
    group.step_all()
  }
}

///|
test "MW-7: stalled AuxPanel or non-only Peer closes alone and reports error while other windows survive" {
  // Case A: AuxPanel stalls; primary owner survives.
  let backend_a = @signal_desktop.HeadlessWindows::new()
  let errors_a : Array[(UInt32, @signal_host.SignalRunError)] = []
  let group_a = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_a.create(req),
    cancel_quit=_ => (),
    on_window_error=(id, err) => errors_a.push((id, err)),
  )
  let mut w1 = 0U
  let mut panel = 0U
  group_a.turn(m => {
    w1 = m.open(one_text, primary=true)
    panel = m.open(one_text, role=AuxPanel(w1))
  })
  let win_panel = backend_a.window(panel).unwrap()
  stall_window_to(group_a, panel, win_panel, 119)
  assert_eq(errors_a.length(), 0)
  assert_eq(group_a.ids(), [w1, panel])
  assert_eq(group_a.manager().host(panel).unwrap().unaccepted_submits(), 119)

  // 120th unaccepted submit isolates only the panel.
  group_a.step_all()
  assert_eq(errors_a.length(), 1)
  assert_eq(errors_a[0].0, panel)
  assert_true(errors_a[0].1 is SubmitStalled(Retry, 120))
  assert_eq(group_a.ids(), [w1])
  group_a.flush()
  assert_true(win_panel.destroyed())
  assert_false(backend_a.window(w1).unwrap().destroyed())

  // Surviving primary window still processes input and renders frames.
  let w1_submits = backend_a.window(w1).unwrap().submits()
  group_a.dispatch(
    batch([Events(w1, [Signal(w1, 0UL, ViewportChanged(500, 400, 1.0))])]),
    _ => (),
  )
  group_a.step_all()
  assert_true(backend_a.window(w1).unwrap().submits() > w1_submits)
  group_a.finish()

  // Case B: non-only Peer stalls; closes itself and its own AuxPanel while sibling Peer survives.
  let backend_b = @signal_desktop.HeadlessWindows::new()
  let errors_b : Array[(UInt32, @signal_host.SignalRunError)] = []
  let group_b = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_b.create(req),
    cancel_quit=_ => (),
    on_window_error=(id, err) => errors_b.push((id, err)),
  )
  let mut peer1 = 0U
  let mut peer2 = 0U
  let mut child = 0U
  group_b.turn(m => {
    peer1 = m.open(one_text, role=Peer)
    peer2 = m.open(one_text, role=Peer)
    child = m.open(one_text, role=AuxPanel(peer2))
  })
  stall_window_to(group_b, peer2, backend_b.window(peer2).unwrap(), 120)
  assert_eq(errors_b.length(), 1)
  assert_eq(errors_b[0].0, peer2)
  assert_true(errors_b[0].1 is SubmitStalled(Retry, 120))
  assert_eq(group_b.ids(), [peer1])
  group_b.flush()
  assert_true(backend_b.window(peer2).unwrap().destroyed())
  assert_true(backend_b.window(child).unwrap().destroyed())
  assert_false(backend_b.window(peer1).unwrap().destroyed())
  group_b.finish()
}

///|
test "MW-7: stalled primary window or last remaining owner raises SubmitStalled from step_all" {
  // Case A: primary window stalls even when another peer is open.
  let backend_p = @signal_desktop.HeadlessWindows::new()
  let errors_p : Array[(UInt32, @signal_host.SignalRunError)] = []
  let group_p = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_p.create(req),
    cancel_quit=_ => (),
    on_window_error=(id, err) => errors_p.push((id, err)),
  )
  let mut p = 0U
  group_p.turn(m => {
    p = m.open(one_text, primary=true)
    m.open(one_text, role=Peer) |> ignore
  })
  let err_p = catch_err(() => {
    stall_window_to(group_p, p, backend_p.window(p).unwrap(), 120)
  })
  assert_true(err_p is Some(@signal_host.SubmitStalled(Retry, 120)))
  assert_eq(errors_p.length(), 0)
  group_p.finish()

  // Case B: sole Peer (non-primary) stalls.
  let backend_s = @signal_desktop.HeadlessWindows::new()
  let group_s = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_s.create(req),
    cancel_quit=_ => (),
  )
  let mut sole = 0U
  group_s.turn(m => sole = m.open(one_text, role=Peer))
  let err_s = catch_err(() => {
    stall_window_to(group_s, sole, backend_s.window(sole).unwrap(), 120)
  })
  assert_true(err_s is Some(@signal_host.SubmitStalled(Retry, 120)))
  group_s.finish()

  // Case C: non-primary Peer whose only other live window is its own AuxPanel stalls.
  let backend_c = @signal_desktop.HeadlessWindows::new()
  let errors_c : Array[(UInt32, @signal_host.SignalRunError)] = []
  let group_c = @signal_desktop.SignalWindowGroup::new(
    create=req => backend_c.create(req),
    cancel_quit=_ => (),
    on_window_error=(id, err) => errors_c.push((id, err)),
  )
  let mut owner = 0U
  group_c.turn(m => {
    owner = m.open(one_text, role=Peer)
    m.open(one_text, role=AuxPanel(owner)) |> ignore
  })
  let err_c = catch_err(() => {
    stall_window_to(group_c, owner, backend_c.window(owner).unwrap(), 120)
  })
  assert_true(err_c is Some(@signal_host.SubmitStalled(Retry, 120)))
  assert_eq(errors_c.length(), 0)
  group_c.finish()
}

///|
test "MW-7: occluded window does not increment unaccepted submits and resets on Accepted" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let mut sig : @signal_host.SignalHost? = None
  group.turn(m => {
    let w = m.open(one_text)
    sig = m.host(w)
  })
  let s = sig.unwrap()
  let win = backend.window(1U).unwrap()
  stall_window_to(group, 1U, win, 10)
  assert_eq(s.unaccepted_submits(), 10)

  // Occlude the window: 150 steps while occluded must not advance unaccepted count or stall.
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, WindowOccluded)])]), _ => ())
  for _ in 0..<150 {
    group.step_all()
  }
  assert_eq(s.unaccepted_submits(), 10)
  assert_eq(group.ids(), [1U])

  // Exposing and accepting a frame clears the counter to 0.
  win.set_answer(Accepted)
  group.dispatch(batch([Events(1U, [Signal(1U, 0UL, WindowExposed)])]), _ => ())
  group.step_all()
  assert_eq(s.unaccepted_submits(), 0)
  group.finish()
}

///|
test "MW-8: wait_ms returns 0 when empty, min across live windows, 8 when held, and <=8 during Pending" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  // No live windows -> 0.
  assert_eq(group.wait_ms(), 0)

  group.turn(m => {
    m.open(one_text, on_menu_command=(_, _) => (), on_close=() => true)
    |> ignore
    m.open(one_text) |> ignore
  })
  // Both windows idle after initial accepted step -> idle wait (250).
  let idle_wait = group.wait_ms()
  assert_true(idle_wait > 8)

  // Making window 2 need a frame drops group.wait_ms() to the minimum (8).
  group.dispatch(
    batch([Events(2U, [Signal(2U, 0UL, ViewportChanged(400, 300, 1.0))])]),
    _ => (),
  )
  assert_eq(group.wait_ms(), 8)
  group.step_all()
  assert_eq(group.wait_ms(), idle_wait)

  // Put window 1 into Retry so it is unready.
  let win1 = backend.window(1U).unwrap()
  win1.set_answer(Retry)
  group.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(360, 240, 1.0))])]),
    _ => (),
  )
  group.step_all()

  // Pending quit (with no held menu command) keeps wait_ms() <= 8.
  group.dispatch(batch([Command(AppQuitRequested(5UL))]), _ => ())
  assert_eq(group.quit_state(), Pending(5UL))
  assert_true(group.wait_ms() <= 8)

  // Holding a MenuCommand in Idle (after accepting and retrying again) yields wait_ms() == 8.
  win1.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(group.quit_state(), Accepted(5UL))
  assert_eq(group.wait_ms(), 0)
  group.finish()

  // Separate check: held MenuCommand in Idle with an idle sibling yields wait_ms() == 8.
  let backend2 = @signal_desktop.HeadlessWindows::new()
  let group2 = @signal_desktop.SignalWindowGroup::new(
    create=req => backend2.create(req),
    cancel_quit=_ => (),
  )
  group2.turn(m => {
    m.open(one_text, on_menu_command=(_, _) => ()) |> ignore
    m.open(one_text) |> ignore
  })
  backend2.window(1U).unwrap().set_answer(Retry)
  group2.dispatch(
    batch([Events(1U, [Signal(1U, 0UL, ViewportChanged(360, 240, 1.0))])]),
    _ => (),
  )
  group2.step_all()
  group2.dispatch(batch([Command(MenuCommand(1U, 1UL, 1U))]), _ => ())
  assert_eq(group2.quit_state(), Idle)
  assert_eq(group2.wait_ms(), 8)
  group2.turn(m => assert_true(m.request_quit()))
  assert_eq(group2.wait_ms(), 0)
  group2.finish()
}

///|
test "MW-8: drive offers live-resize callback only with a single live window, without flush or open/close" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let offered : Array[Bool] = []
  let acks : Array[UInt64] = []
  let live_resize_guard_ok = Ref(false)
  let in_resize_now = Ref(false)
  let closed_w2_done = Ref(false)
  let close_done_during_resize = Ref(false)
  let poll_n = Ref(0)
  let tracking_n = Ref(0)
  let mut w1 = 0U
  let mut w2 = 0U
  let mut mgr_ref : @signal_desktop.SignalWindowManager? = None
  let mut sig1 : @signal_host.SignalHost? = None

  @signal_desktop.drive(
    m => {
      mgr_ref = Some(m)
      w1 = m.open(
        one_text,
        after_step=_ => {
          if in_resize_now.val {
            // Inside live resize, open/close/request_quit are blocked (MW-3/MW-8).
            let open_err = catch_err(() => m.open(one_text) |> ignore)
            live_resize_guard_ok.val = open_err
              is Some(@signal_desktop.OutsideTurn) &&
              !m.close(w1) &&
              !m.request_quit()
          }
        },
        on_close_done=() => {
          if in_resize_now.val {
            close_done_during_resize.val = true
          }
        },
      )
      w2 = m.open(one_text, on_close_done=() => closed_w2_done.val = true)
      sig1 = m.host(w1)
    },
    on_turn=m => {
      // After poll 2 (single window live resize), re-open a second window so poll 3 sees None again.
      if poll_n.val == 2 {
        m.open(one_text) |> ignore
      }
      // After poll 3 (2 windows -> None), close window 3 so poll 4 is single-window again.
      if poll_n.val == 3 {
        assert_true(m.close(3U))
      }
    },
    create=req => backend.create(req),
    poll=(_, on_live_resize) => {
      poll_n.val += 1
      offered.push(on_live_resize is Some(_))
      if poll_n.val == 1 {
        // 2 windows open -> callback must be None. Close w2 to enter single-window mode.
        {
          items: [Events(w2, [Signal(w2, 0UL, CloseRequested)])],
          max_barrier_serial: 10UL,
        }
      } else if poll_n.val == 2 {
        // Single window open -> invoke on_live_resize; tracking_poll sends ViewportChanged.
        in_resize_now.val = true
        on_live_resize.unwrap()()
        in_resize_now.val = false
        { items: [], max_barrier_serial: 20UL, }
      } else if poll_n.val == 3 {
        // 2 windows open again -> callback must be None.
        { items: [], max_barrier_serial: 30UL, }
      } else if poll_n.val == 4 {
        // Single window again -> tracking_poll sends CloseRequested during live resize;
        // on_close_done must NOT run inside live resize (no flush in callback).
        in_resize_now.val = true
        on_live_resize.unwrap()()
        in_resize_now.val = false
        assert_false(close_done_during_resize.val)
        // Window 1 is already marked closing, not yet destroyed before outer flush.
        assert_false(backend.window(w1).unwrap().destroyed())
        { items: [], max_barrier_serial: 40UL, }
      } else {
        { items: [], max_barrier_serial: 0UL, }
      }
    },
    tracking_poll=() => {
      tracking_n.val += 1
      if tracking_n.val == 1 {
        {
          items: [Events(w1, [Signal(w1, 0UL, ViewportChanged(640, 480, 1.0))])],
          max_barrier_serial: 21UL,
        }
      } else if tracking_n.val == 3 {
        {
          items: [Events(w1, [Signal(w1, 0UL, CloseRequested)])],
          max_barrier_serial: 41UL,
        }
      } else {
        { items: [], max_barrier_serial: 0UL, }
      }
    },
    ack=s => acks.push(s),
    cancel_quit=_ => (),
    pace_in_loop=true,
  )

  assert_true(mgr_ref is Some(_))
  assert_eq(offered, [false, true, false, true])
  assert_true(closed_w2_done.val)
  assert_true(live_resize_guard_ok.val)
  assert_false(close_done_during_resize.val)
  assert_true(backend.window(w1).unwrap().destroyed())
  // Viewport update from tracking_poll applied during live resize.
  assert_eq(sig1.unwrap().host().driver().viewport(), (640.0, 480.0))
  // Every outer batch and tracking batch was acknowledged exactly once.
  assert_eq(acks, [10UL, 21UL, 20UL, 30UL, 41UL, 40UL])
}

///|
test "MW-8: error raised inside live-resize callback rethrows after poll and still acks the outer batch" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let acks : Array[UInt64] = []
  let poll_n = Ref(0)
  let tracking_n = Ref(0)
  let err = catch_err(() => {
    @signal_desktop.drive(
      m => {
        m.open(one_text) |> ignore
        backend.window(1U).unwrap().set_answer(Retry)
      },
      create=req => backend.create(req),
      poll=(_, on_live_resize) => {
        poll_n.val += 1
        if poll_n.val == 1 {
          // Trigger initial in-flight Retry frame (unaccepted = 1 after step_all).
          {
            items: [
              Events(1U, [Signal(1U, 0UL, ViewportChanged(300, 200, 1.0))]),
            ],
            max_barrier_serial: 1UL,
          }
        } else if poll_n.val <= 119 {
          // Advance up to 119 unaccepted submits.
          { items: [], max_barrier_serial: 0UL, }
        } else {
          // 120th step happens inside live-resize callback and hits SubmitStalled.
          on_live_resize.unwrap()()
          // poll still returns an outer batch with barrier serial 777, which drive must ack!
          { items: [], max_barrier_serial: 777UL, }
        }
      },
      tracking_poll=() => {
        tracking_n.val += 1
        { items: [], max_barrier_serial: 0UL, }
      },
      ack=s => if s != 0UL { acks.push(s) },
      cancel_quit=_ => (),
    )
  })
  assert_true(err is Some(@signal_host.SubmitStalled(Retry, 120)))
  assert_eq(acks, [1UL, 777UL])
  assert_true(backend.window(1U).unwrap().destroyed())
}
