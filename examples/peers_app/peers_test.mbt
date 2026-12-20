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
