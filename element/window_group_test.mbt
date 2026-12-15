///|
test "window group hides closed owners and rejects stale IDs after retirement" {
  let retired : Array[Int32] = []
  let group = @element.WindowGroup::new(owner => retired.push(owner))
  assert_false(group.add(0U, 0))
  assert_true(group.add(2U, 20))
  assert_false(group.add(2U, 21))
  assert_true(group.add(3U, 30))
  assert_eq(group.ids(), [2U, 3U])
  assert_false(group.close(4U))
  assert_true(group.close(2U))
  assert_false(group.close(2U))
  assert_eq(group.ids(), [3U])
  assert_eq(group.get(2U), None)
  assert_eq(group.get(3U), Some(30))
  assert_eq(retired, [])

  group.flush()
  group.flush()
  assert_eq(retired, [20])
  assert_false(group.add(2U, 22))
  assert_false(group.add(1U, 10))
  assert_true(group.add(4U, 40))
  assert_true(group.close(3U))

  group.dispose()
  group.dispose()
  group.flush()
  assert_eq(group.ids(), [])
  assert_eq(group.get(4U), None)
  assert_false(group.add(5U, 50))
  retired.sort()
  assert_eq(retired, [20, 30, 40])
}

///|
test "window group routes events and AX in ledger order and isolates a close" {
  let retired : Array[String] = []
  let group = @element.WindowGroup::new(owner => retired.push(owner))
  assert_true(group.add(1U, "first"))
  assert_true(group.add(2U, "second"))
  let first_event : @element.DispatchItem = Events(1U, [
    Signal(1U, 1UL, WindowExposed),
  ])
  let second_ax : @element.DispatchItem = AxAction(2U, Press(11UL))
  let closing : @element.DispatchItem = Events(1U, [
    Signal(1U, 2UL, WindowOccluded),
    Signal(1U, 3UL, CloseRequested),
  ])
  let second_event : @element.DispatchItem = Events(2U, [
    Signal(2U, 4UL, WindowExposed),
  ])
  let delivered : Array[(String, @element.DispatchItem)] = []
  let acks : Array[(UInt64, Int32)] = []
  group.dispatch(
    {
      items: [
        first_event,
        AxAction(9U, Press(12UL)),
        second_ax,
        closing,
        AxAction(1U, Press(13UL)),
        Events(1U, [Signal(1U, 4UL, WindowExposed)]),
        second_event,
      ],
      max_barrier_serial: 41UL,
    },
    (owner, item) => {
      if item == closing {
        assert_eq(group.get(1U), Some("first"))
      }
      if item == second_event {
        assert_eq(group.ids(), [2U])
        group.flush()
        assert_eq(retired, [])
      }
      delivered.push((owner, item))
    },
    serial => acks.push((serial, delivered.length())),
  )
  assert_eq(delivered, [
    ("first", first_event),
    ("second", second_ax),
    ("first", closing),
    ("second", second_event),
  ])
  assert_eq(acks, [(41UL, 4)])
  assert_eq(retired, [])
  group.flush()
  assert_eq(retired, ["first"])
  assert_eq(group.get(2U), Some("second"))
}

///|
test "window group routes toolbar actions to their peers and drops stale actions" {
  let group = @element.WindowGroup::new(_ => ())
  assert_true(group.add(1U, "first"))
  assert_true(group.add(2U, "second"))
  let first : @element.DispatchItem = Command(ToolbarAction(1U, 0U))
  let second : @element.DispatchItem = Command(ToolbarAction(2U, 1U))
  let closing : @element.DispatchItem = Events(1U, [
    Signal(1U, 1UL, CloseRequested),
  ])
  let after_close : @element.DispatchItem = Command(ToolbarAction(2U, 0U))
  let delivered : Array[(String, @element.DispatchItem)] = []
  group.dispatch(
    {
      items: [
        second,
        first,
        closing,
        Command(ToolbarAction(1U, 1U)),
        after_close,
      ],
      max_barrier_serial: 0UL,
    },
    (owner, item) => delivered.push((owner, item)),
    _ => (),
  )
  assert_eq(delivered, [
    ("second", second),
    ("first", first),
    ("first", closing),
    ("second", after_close),
  ])
}

///|
test "window group stops at the first nonzero quit token and defers retirement" {
  let retired : Array[String] = []
  let group = @element.WindowGroup::new(owner => retired.push(owner))
  assert_true(group.add(1U, "first"))
  assert_true(group.add(2U, "second"))
  let delivered : Array[String] = []
  let acks : Array[UInt64] = []
  group.dispatch(
    {
      items: [
        Command(AppQuitRequested(0UL)),
        AxAction(2U, Press(1UL)),
        Command(AppQuitRequested(17UL)),
        AxAction(1U, Press(2UL)),
        Command(AppQuitRequested(29UL)),
        Events(2U, [Signal(2U, 1UL, WindowExposed)]),
      ],
      max_barrier_serial: 42UL,
    },
    (owner, _) => delivered.push(owner),
    serial => acks.push(serial),
  )
  assert_eq(delivered, ["second"])
  assert_eq(acks, [42UL])
  assert_eq(group.quit_token(), 17UL)
  assert_eq(group.ids(), [])
  assert_false(group.add(3U, "stopped"))
  assert_eq(retired, [])
  group.flush()
  group.flush()
  retired.sort()
  assert_eq(retired, ["first", "second"])
}

///|
priv suberror WindowGroupDeliveryError {
  WindowGroupDeliveryFailed
}

///|
test "window group acknowledges once and can retire a closing owner when delivery raises" {
  let retired : Array[String] = []
  let group = @element.WindowGroup::new(owner => retired.push(owner))
  assert_true(group.add(1U, "first"))
  let acks : Array[UInt64] = []
  try
    group.dispatch(
      {
        items: [Events(1U, [Signal(1U, 1UL, CloseRequested)])],
        max_barrier_serial: 43UL,
      },
      (owner, _) => {
        assert_eq(owner, "first")
        assert_eq(group.get(1U), Some("first"))
        raise WindowGroupDeliveryFailed
      },
      serial => acks.push(serial),
    )
  catch {
    WindowGroupDeliveryFailed => ()
    err => raise err
  } noraise {
    _ => fail("expected WindowGroupDeliveryFailed")
  }
  assert_eq(acks, [43UL])
  assert_eq(group.ids(), [])
  assert_eq(retired, [])
  group.flush()
  group.flush()
  assert_eq(retired, ["first"])
}

///|
test "window group closes an owner when delivery consumes the event array" {
  let retired : Array[Int32] = []
  let group = @element.WindowGroup::new(owner => retired.push(owner))
  assert_true(group.add(1U, 10))
  let mut close_deliveries = 0
  let mut ax_deliveries = 0
  group.dispatch(
    {
      items: [
        Events(1U, [Signal(1U, 1UL, CloseRequested)]),
        AxAction(1U, Press(1UL)),
      ],
      max_barrier_serial: 44UL,
    },
    (_, item) => {
      match item {
        Events(_, events) => {
          close_deliveries += 1
          events.clear()
        }
        AxAction(_, _) => ax_deliveries += 1
        Command(_) => fail("unexpected host command")
      }
    },
    _ => (),
  )
  assert_eq(close_deliveries, 1)
  assert_eq(ax_deliveries, 0)
  assert_eq(group.get(1U), None)
  assert_eq(retired, [])
  group.flush()
  group.flush()
  assert_eq(retired, [10])
}
