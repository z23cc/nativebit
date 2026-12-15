///|
fn close_test_driver(
  id : UInt32,
  init : Int32,
  trace : Array[String],
) -> @desktop.Driver[Int32, Int32] {
  let app : @element.App[Int32, Int32] = {
    update: (state, delta) => {
      trace.push("message \{id} \{delta}")
      state + delta
    },
    view: _ => @element.div(),
    on_host: _ => None,
  }
  let runtime = @element.Runtime::new(app, init, 240.0, 160.0, 1.0)
  {
    id,
    session: @element.WindowSession::new(runtime, id),
    release: () => trace.push("release \{id}"),
    render: _ => (),
    process: item => {
      guard item is Events(target, events) else {
        fail("unexpected dispatch item")
      }
      assert_eq(target, id)
      assert_false(events.is_empty())
      for event in events {
        match event {
          Signal(_, delta, WindowExposed) =>
            runtime.dispatch_msg(delta.to_int())
          Signal(_, _, CloseRequested) => trace.push("close \{id}")
          _ => fail("unexpected event")
        }
      }
    },
    wait_ms: () => 0,
  }
}

///|
test "native close veto filters the close but keeps peer input in ledger order" {
  let trace : Array[String] = []
  let mut next_id = 0U
  let mut turn = 0
  let batches : Array[@element.DispatchBatch] = [
    {
      items: [
        Events(1U, [
          Signal(1U, 1UL, WindowExposed),
          Signal(1U, 2UL, CloseRequested),
          Signal(1U, 3UL, WindowExposed),
        ]),
        Events(2U, [Signal(2U, 4UL, WindowExposed)]),
      ],
      max_barrier_serial: 41UL,
    },
    {
      items: [
        Events(1U, [Signal(1U, 5UL, CloseRequested)]),
        Events(1U, [Signal(1U, 6UL, WindowExposed)]),
        Events(2U, [Signal(2U, 7UL, WindowExposed)]),
      ],
      max_barrier_serial: 42UL,
    },
  ]
  @desktop.drive(
    fn(manager) raise {
      assert_eq(manager.open(10, title="A", width=240, height=160), 1U)
      assert_eq(manager.open(100, title="B", width=240, height=160), 2U)
    },
    on_close=state => {
      trace.push("guard \{state}")
      if state == 11 || state == 111 {
        Some(20)
      } else {
        None
      }
    },
    on_turn=fn(manager) raise {
      if turn == 1 {
        assert_eq(manager.ids(), [1U, 2U])
        assert_eq(manager.state(1U), Some(34))
        assert_eq(manager.state(2U), Some(104))
      } else {
        assert_eq(manager.ids(), [2U])
        assert_eq(manager.state(2U), Some(111))
        assert_true(manager.close(2U))
      }
    },
    create=(init, _, _, _) => {
      next_id += 1U
      close_test_driver(next_id, init, trace)
    },
    poll=(_, _) => {
      assert_true(turn < batches.length())
      let batch = batches[turn]
      turn += 1
      batch
    },
    ack=serial => trace.push("ack \{serial}"),
    quit=token => trace.push("quit \{token}"),
    cancel_quit=token => trace.push("cancel \{token}"),
  )
  assert_eq(trace, [
    "message 1 1", "guard 11", "message 1 20", "message 1 3", "message 2 4", "ack 41",
    "guard 34", "close 1", "message 2 7", "ack 42", "release 1", "release 2",
  ])
}

///|
test "native quit veto preserves every peer and cancels its token once" {
  let trace : Array[String] = []
  let mut next_id = 0U
  let mut turn = 0
  let batches : Array[@element.DispatchBatch] = [
    {
      items: [
        Command(AppQuitRequested(17UL)),
        Command(AppQuitRequested(17UL)),
        Events(2U, [Signal(2U, 3UL, WindowExposed)]),
      ],
      max_barrier_serial: 51UL,
    },
    {
      items: [
        Command(AppQuitRequested(17UL)),
        Events(1U, [Signal(1U, 4UL, WindowExposed)]),
      ],
      max_barrier_serial: 52UL,
    },
    {
      items: [
        Command(AppQuitRequested(18UL)),
        Events(2U, [Signal(2U, 5UL, WindowExposed)]),
      ],
      max_barrier_serial: 53UL,
    },
  ]
  @desktop.drive(
    fn(manager) raise {
      assert_eq(manager.open(10, title="A", width=240, height=160), 1U)
      assert_eq(manager.open(100, title="B", width=240, height=160), 2U)
      assert_eq(manager.open(1000, title="C", width=240, height=160), 3U)
    },
    on_close=state => {
      trace.push("guard \{state}")
      match state {
        10 => Some(20)
        1000 => Some(2000)
        _ => None
      }
    },
    on_turn=fn(manager) raise {
      assert_eq(manager.ids(), [1U, 2U, 3U])
      assert_eq(manager.state(1U), Some(if turn == 1 { 30 } else { 34 }))
      assert_eq(manager.state(2U), Some(103))
      assert_eq(manager.state(3U), Some(3000))
    },
    create=(init, _, _, _) => {
      next_id += 1U
      close_test_driver(next_id, init, trace)
    },
    poll=(_, _) => {
      assert_true(turn < batches.length())
      let batch = batches[turn]
      turn += 1
      batch
    },
    ack=serial => trace.push("ack \{serial}"),
    quit=token => trace.push("quit \{token}"),
    cancel_quit=token => trace.push("cancel \{token}"),
  )
  assert_eq(trace, [
    "guard 10", "guard 100", "guard 1000", "cancel 17", "message 1 20", "message 3 2000",
    "message 2 3", "ack 51", "message 1 4", "ack 52", "guard 34", "guard 103", "guard 3000",
    "ack 53", "release 1", "release 2", "release 3", "quit 18",
  ])
}
