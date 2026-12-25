///|
/// A bundle that mounts one text node.
struct OneText {
  host : @runtime_abi.RuntimeHost
}

///|
impl @runtime_abi.BundlePort for OneText with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for OneText with fn mount(self, scope, root) {
  let t = self.host.nb_rt_create_text(scope, root, 0x10, 0, "hello", 0)
  if t > 0 {
    0
  } else {
    t
  }
}

///|
impl @runtime_abi.BundlePort for OneText with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for OneText with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for OneText with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for OneText with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for OneText with fn close(_) {
  0
}

///|
fn one_text() -> @runtime_abi.RuntimeHost raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
  )
  guard host.load_static(OneText::{ host, }) == 0 else { fail("load failed") }
  host
}

///|
fn batch(items : Array[@host.DispatchItem]) -> @host.DispatchBatch {
  { items, max_barrier_serial: 0UL, }
}

///|
test "open and teardown run in the fixed native order" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let mut id = 0U
  group.turn(m => {
    id = m.open(
      one_text,
      title="A",
      width=200,
      height=100,
      on_closing=() => backend.log().push("closing"),
      on_close_done=() => backend.log().push("done"),
    )
  })
  assert_eq(backend.log(), ["1:open", "1:show", "1:step"])
  group.turn(m => assert_true(m.close(id)))
  group.flush()
  assert_eq(backend.log(), [
    "1:open", "1:show", "1:step", "1:demand:false", "closing", "1:demand:false",
    "1:release", "1:destroy", "done",
  ])
}

///|
test "a quit waits for a guarded window's frame in flight, then all allow" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
    confirm_quit=t => confirmed.push(t),
  )
  let asked = []
  group.turn(m => {
    m.open(one_text, on_close=() => {
      asked.push(1)
      true
    })
    |> ignore
    m.open(one_text, on_close=() => {
      asked.push(2)
      true
    })
    |> ignore
  })
  let b = backend.window(2U).unwrap()
  b.set_answer(Retry)
  group.dispatch(
    batch([Events(2U, [Signal(2U, 0UL, ViewportChanged(300, 200, 1.0))])]),
    _ => (),
  )
  group.step_all()
  group.dispatch(
    batch([Command(AppQuitRequested(7UL)), Command(AppQuitRequested(8UL))]),
    _ => (),
  )
  assert_eq(group.quit_state(), Pending(7UL))
  assert_eq(cancelled, [8UL])
  assert_eq(asked, [])
  let a_submits = backend.window(1U).unwrap().submits()
  group.step_all()
  // The ready window keeps its frame.
  assert_eq(backend.window(1U).unwrap().submits(), a_submits)
  b.set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(asked, [1, 2])
  assert_eq(group.quit_state(), Accepted(7UL))
  assert_eq(group.ids(), [])
  group.finish()
  group.finish()
  assert_eq(confirmed, [7UL])
  assert_eq(cancelled, [8UL])
}

///|
test "accepting a quit never invokes the refusal callback" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
  )
  group.turn(m => m.open(one_text) |> ignore)
  group.dispatch(batch([Command(AppQuitRequested(9UL))]), _ => ())
  group.finish()
  assert_eq(cancelled, [])
}

///|
test "one refusal hands the token back and replays the queued tail" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=t => cancelled.push(t),
    confirm_quit=_ => abort("refused quit was accepted"),
  )
  let mut closes = 0
  group.turn(m => {
    m.open(one_text, on_close=() => true) |> ignore
    m.open(one_text, on_close=() => {
      closes += 1
      false
    })
    |> ignore
  })
  group.dispatch(
    batch([
      Command(AppQuitRequested(3UL)),
      Events(1U, [Signal(1U, 0UL, CloseRequested)]),
    ]),
    _ => (),
  )
  assert_eq(cancelled, [3UL])
  assert_eq(group.quit_state(), Idle)
  assert_eq(closes, 1)
  // The replayed close reached window 1, which allows it.
  assert_eq(group.ids(), [2U])
  group.dispatch(batch([Command(AppQuitRequested(2UL))]), _ => ())
  assert_eq(cancelled, [3UL, 2UL])
  group.finish()
}

///|
test "local app quit waits for the frame and asks each guard, including a veto" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = headless_group(backend)
  let mut allow = false
  let events = []
  group.turn(m => {
    m.open(one_text, on_close=() => {
      events.push("first")
      allow
    })
    |> ignore
    m.open(one_text, on_close=() => {
      events.push("second")
      true
    })
    |> ignore
  })
  hold_frame(group, backend, 1U)
  let decide = () => {
    events.push("approve")
    true
  }
  group.turn(m => {
    assert_true(m.request_guarded_quit(decide))
    assert_false(m.request_guarded_quit(decide))
  })
  assert_eq(events, [])
  backend.window(1U).unwrap().set_answer(Accepted)
  group.step_all()
  group.advance()
  assert_eq(events, ["first", "second"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.live_count(), 2)
  allow = true
  group.turn(m => assert_true(m.request_guarded_quit(() => false)))
  assert_eq(group.live_count(), 2)
  group.turn(m => assert_true(m.request_guarded_quit(decide)))
  assert_eq(events, [
    "first", "second", "first", "second", "first", "second", "approve",
  ])
  assert_eq(group.live_count(), 0)
  group.finish()
}

///|
test "input asks for a turn, which the loop runs without a turn hook" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let started = []
  let manager : Ref[@signal_desktop.SignalWindowManager?] = Ref(None)
  @signal_desktop.drive(
    m => {
      manager.val = Some(m)
      m.open(one_text) |> ignore
    },
    create=req => backend.create(req),
    poll=(_, _) => {
      let m = manager.val.unwrap()
      assert_eq(started.length(), 0)
      started.push(m.request_guarded_quit(() => true))
      m.next_turn(() => started.push(m.request_guarded_quit(() => true)))
      batch([])
    },
    cancel_quit=_ => abort("unexpected platform token"),
    ack=_ => (),
  )
  assert_eq(started, [false, true])
}

///|
test "guarded quit releases hold after veto and calls exit only after teardown" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let events = []
  @signal_desktop.drive(
    m => {
      let id = m.open(one_text, on_close=() => false, on_close_done=() => {
        events.push("destroyed")
      })
      m.on_exit(normal => events.push(if normal { "done" } else { "aborted" }))
      assert_true(m.request_guarded_quit(() => abort("veto")))
      assert_true(m.close(id))
    },
    create=req => backend.create(req),
    poll=(_, _) => abort("hold leaked after veto"),
    cancel_quit=_ => abort("unexpected platform token"),
    ack=_ => (),
  )
  assert_eq(events, ["destroyed", "done"])
}
