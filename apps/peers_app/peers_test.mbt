///|
/// An empty ledger that fails a run still going after `limit` polls.
fn idle_poll(
  limit : Int32,
) -> (Int32, (() -> Unit)?) -> @host.DispatchBatch raise {
  let polls = Ref(0)
  fn(_, _) raise {
    polls.val += 1
    if polls.val > limit {
      fail("the run did not end after \{limit} polls")
    }
    { items: [], max_barrier_serial: 0UL, }
  }
}

///|
test "the peers smoke runs headless and tears every window down" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let peers = @peers_app.Peers::new()
  let cancels = Ref(0)
  @signal_desktop.drive(
    m => peers.start(m, smoke=true),
    on_turn=m => peers.route(m),
    create=req => backend.create(req),
    poll=idle_poll(100),
    ack=_ => (),
    cancel_quit=_ => cancels.val += 1,
  )
  assert_eq(cancels.val, 0)
  for id in [1U, 2U, 3U] {
    let win = backend.window(id).unwrap()
    assert_true(win.shown())
    assert_true(win.destroyed())
    assert_true(win.submits() > 0)
  }
  assert_true(backend.window(4U) is None)
  assert_true(peers.app(1U) is None)
}

///|
test "a send reaches the other window's scene on its next step" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let peers = @peers_app.Peers::new()
  let mut ids = (0U, 0U)
  group.turn(m => ids = (peers.open(m, true), peers.open(m, false)))
  let (a, b) = ids
  assert_eq(peers.app(b).unwrap().shown_count(), Some("0"))
  group.turn(m => {
    assert_true(peers.send(m, a))
    peers.route(m)
  })
  group.step_all()
  assert_eq(peers.app(b).unwrap().received(), 1)
  assert_eq(peers.app(b).unwrap().shown_count(), Some("1"))
  assert_eq(peers.app(a).unwrap().pending(), 0)
  group.finish()
  assert_true(backend.window(a).unwrap().destroyed())
  assert_true(backend.window(b).unwrap().destroyed())
}

///|
test "send returns false for unknown or closed windows and teardown forgets the counter" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let peers = @peers_app.Peers::new(platform="headless")
  let done_calls = Ref(0)
  let mut a = 0U
  let mut b = 0U
  group.turn(m => {
    a = peers.open(m, true, on_close_done=() => done_calls.val += 1)
    b = peers.open(m, false)
    assert_false(peers.send(m, 99U))
    assert_true(m.close(a))
    // Even before flush, send refuses a closing window.
    assert_false(peers.send(m, a))
  })
  assert_eq(done_calls.val, 0)
  group.flush()
  assert_eq(done_calls.val, 1)
  assert_true(peers.app(a) is None)
  assert_true(peers.app(b) is Some(_))
  group.turn(m => assert_false(peers.send(m, a)))
  group.finish()
  assert_true(peers.app(b) is None)
}

///|
test "route opens an opposite-side peer when alone and accumulates multiple pending sends" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let peers = @peers_app.Peers::new()
  let mut a = 0U
  let mut b = 0U
  let mut c = 0U
  group.turn(m => {
    a = peers.open(m, true)
    assert_true(peers.send(m, a))
    assert_true(peers.send(m, a))
    assert_eq(peers.app(a).unwrap().pending(), 2)
    peers.route(m)
    assert_eq(m.ids().length(), 2)
    b = m.ids()[1]
  })
  group.step_all()
  assert_eq(peers.app(a).unwrap().pending(), 0)
  assert_false(peers.app(b).unwrap().left)
  assert_eq(backend.window(b).unwrap().title, "Counter B")
  assert_eq(peers.app(b).unwrap().received(), 2)
  assert_eq(peers.app(b).unwrap().shown_count(), Some("2"))

  // Close A so B (right) is alone; routing from B opens a left Counter A window.
  group.turn(m => assert_true(m.close(a)))
  group.flush()
  group.turn(m => {
    assert_true(peers.send(m, b))
    peers.route(m)
    assert_eq(m.ids(), [b, 3U])
    c = 3U
  })
  group.step_all()
  assert_true(peers.app(c).unwrap().left)
  assert_eq(backend.window(c).unwrap().title, "Counter A")
  assert_eq(peers.app(c).unwrap().received(), 1)
  assert_eq(peers.app(c).unwrap().shown_count(), Some("1"))
  group.finish()
}

///|
test "route delivers to the newest peer among three open windows" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let peers = @peers_app.Peers::new()
  let mut a = 0U
  let mut b = 0U
  let mut c = 0U
  group.turn(m => {
    a = peers.open(m, true)
    b = peers.open(m, false)
    c = peers.open(m, true)
    assert_true(peers.send(m, a))
    assert_true(peers.send(m, c))
    peers.route(m)
  })
  group.step_all()
  // A routes to newest other (C); C routes to newest other (B); A receives nothing.
  assert_eq(peers.app(a).unwrap().received(), 0)
  assert_eq(peers.app(b).unwrap().received(), 1)
  assert_eq(peers.app(c).unwrap().received(), 1)
  assert_eq(peers.app(b).unwrap().shown_count(), Some("1"))
  assert_eq(peers.app(c).unwrap().shown_count(), Some("1"))
  group.finish()
}

///|
test "pressing the send button via AxAction dispatches and routes across windows in drive" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let peers = @peers_app.Peers::new()
  let poll_n = Ref(0)
  let mut button_pk = 0UL
  let mut b_received_final = 0
  @signal_desktop.drive(
    m => {
      peers.start(m, smoke=false)
      assert_eq(m.ids(), [1U, 2U])
      assert_eq(peers.app(1U).unwrap().shown_count(), Some("0"))
      assert_eq(peers.app(2U).unwrap().shown_count(), Some("0"))
      let d1 = m.host(1U).unwrap().host().driver()
      ignore(d1.encode_ax_publish_packet_v7(1U))
      d1.ax_published()
      let btn = d1.scene().find_by_key(@peers_app.key_button)
      button_pk = (btn.gen.to_uint64() << 32) |
        btn.idx.reinterpret_as_uint().to_uint64()
    },
    on_turn=m => {
      peers.route(m)
      if poll_n.val == 2 {
        b_received_final = peers.app(2U).unwrap().received()
        assert_true(m.request_quit())
      }
    },
    create=req => backend.create(req),
    poll=(_, _) => {
      poll_n.val += 1
      if poll_n.val == 1 {
        {
          items: [AxAction(1U, Press(button_pk), rev=0U)],
          max_barrier_serial: 1UL,
        }
      } else {
        { items: [], max_barrier_serial: 0UL, }
      }
    },
    ack=_ => (),
    cancel_quit=_ => (),
  )
  assert_eq(b_received_final, 1)
  assert_true(backend.window(1U).unwrap().destroyed())
  assert_true(backend.window(2U).unwrap().destroyed())
}
