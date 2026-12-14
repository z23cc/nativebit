///|
test "task group opens only admitted tickets and allows retry after capacity rejection" {
  let opened : Array[Int32] = []
  let released : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(2, handle => {
    released.push(handle)
  })
  let open = (handle : Int32) => {
    opened.push(handle)
    handle
  }
  assert_false(group.active())
  assert_false(group.start(-1, () => open(-1)))
  assert_false(group.start(0, () => open(0)))
  assert_true(group.start(2, () => open(20)))
  assert_false(group.start(1, () => open(10)))
  assert_false(group.start(2, () => open(21)))
  assert_true(group.start(4, () => open(40)))
  assert_false(group.start(7, () => open(71)))
  assert_eq(opened, [20, 40])
  assert_eq(group.tickets(), [2, 4])
  assert_true(group.active())
  assert_eq(group.post_status(7, Event("unadmitted ticket")), Dropped)
  assert_true(group.post(2, Event("discard on cancel")))
  assert_true(group.cancel(2))
  assert_false(group.cancel(2))
  assert_false(group.start(2, () => open(22)))
  assert_false(group.post(2, Complete("stale")))
  assert_eq(group.post_status(2, Complete("cancelled")), Dropped)
  assert_eq(group.poll(0), None)
  assert_true(group.start(7, () => open(70)))
  assert_eq(opened, [20, 40, 70])
  assert_eq(released, [20])
  assert_eq(group.tickets(), [4, 7])
}

///|
test "task group with zero capacity never opens a handle" {
  let calls : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(0, handle => {
    calls.push(handle)
  })
  assert_false(
    group.start(1, () => {
      calls.push(1)
      1
    }),
  )
  assert_eq(group.tickets(), [])
  assert_false(group.active())
  group.dispose()
  assert_eq(calls, [])
}

///|
test "task group coalesces progress and protects event and completion mailboxes" {
  let released : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(1, handle => {
    released.push(handle)
  })
  assert_true(group.start(1, () => 10))
  assert_eq(group.post_status(1, Progress("first")), Accepted)
  assert_eq(group.post_status(1, Progress("latest")), Accepted)
  assert_eq(group.poll(0), Some((1, Progress("latest"))))
  assert_eq(group.poll(0), None)

  assert_true(group.post(1, Progress("replace with event")))
  assert_true(group.post(1, Event("event")))
  assert_false(group.post(1, Event("would overwrite event")))
  assert_false(group.post(1, Complete("would overwrite event")))
  assert_eq(group.post_status(1, Progress("event pending")), Backpressured)
  assert_eq(group.poll(0), Some((1, Event("event"))))
  assert_eq(group.tickets(), [1])
  assert_eq(released, [])

  assert_true(group.post(1, Progress("replace with completion")))
  assert_true(group.post(1, Complete("done")))
  assert_false(group.post(1, Progress("too late")))
  assert_false(group.post(1, Complete("would overwrite completion")))
  assert_eq(group.post_status(1, Event("completion pending")), Dropped)
  assert_eq(group.poll(0), Some((1, Complete("done"))))
  assert_false(group.active())
  assert_false(group.start(1, () => 11))
  assert_false(group.cancel(1))
  assert_false(group.post(1, Event("stale")))
  assert_eq(group.poll(0), None)
  group.dispose()
  assert_eq(released, [10])
}

///|
test "task group polling gives a ready peer a turn while a subscription stays ready" {
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(2, _ => {
    ()
  })
  assert_true(group.start(1, () => 10))
  assert_true(group.start(2, () => 20))
  assert_true(group.post(1, Event("hot")))
  assert_eq(group.poll(0), Some((1, Event("hot"))))
  for _ in 0..<3 {
    assert_true(group.post(1, Event("hot")))
    assert_true(group.post(2, Event("peer")))
    assert_eq(group.poll(0), Some((2, Event("peer"))))
    assert_eq(group.poll(0), Some((1, Event("hot"))))
  }
}

///|
test "task group read polls idle handles once and retires a completed handle" {
  let read_handles : Array[Int32] = []
  let released : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(2, handle => {
    released.push(handle)
  })
  assert_true(group.start(1, () => 10))
  assert_true(group.start(2, () => 20))
  assert_eq(
    group.poll(0, read=handle => {
      read_handles.push(handle)
      None
    }),
    None,
  )
  assert_eq(read_handles, [10, 20])
  assert_eq(
    group.poll(0, read=handle => {
      if handle == 20 {
        Some(Complete("read result"))
      } else {
        None
      }
    }),
    Some((2, Complete("read result"))),
  )
  assert_eq(group.tickets(), [1])
  assert_eq(released, [20])
}

///|
test "task group expires at the deadline and delivers accepted events and completions" {
  let released : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(1, handle => {
    released.push(handle)
  })
  assert_true(group.start(1, () => 10, timeout=(50, "timed out")))
  assert_eq(group.poll(49), None)
  assert_true(group.post(1, Progress("superseded by timeout")))
  assert_eq(group.poll(50), Some((1, Complete("timed out"))))
  assert_eq(released, [10])
  assert_false(group.post(1, Event("stale")))

  assert_true(group.start(2, () => 20, timeout=(60, "timed out")))
  assert_true(group.post(2, Complete("finished")))
  assert_eq(group.poll(60), Some((2, Complete("finished"))))
  assert_eq(released, [10, 20])

  assert_true(group.start(3, () => 30, timeout=(70, "timed out")))
  assert_true(group.post(3, Event("accepted before deadline")))
  assert_eq(group.poll(70), Some((3, Event("accepted before deadline"))))
  assert_eq(released, [10, 20])
  assert_false(group.post(3, Complete("too late")))
  assert_eq(group.poll(70), Some((3, Complete("timed out"))))
  assert_eq(released, [10, 20, 30])
  assert_false(group.active())
}

///|
test "task group disposal discards queued messages and permanently closes admission" {
  let released : Array[Int32] = []
  let group : @element.TaskGroup[Int32, String] = @element.TaskGroup::new(2, handle => {
    released.push(handle)
  })
  assert_true(group.start(1, () => 10))
  assert_true(group.start(2, () => 20))
  assert_true(group.post(1, Event("queued event")))
  assert_true(group.post(2, Complete("queued completion")))
  group.dispose()
  group.dispose()
  assert_false(group.active())
  assert_eq(group.tickets(), [])
  assert_false(group.cancel(1))
  assert_false(group.post(2, Progress("closed")))
  assert_false(
    group.start(3, () => {
      released.push(30)
      30
    }),
  )
  assert_eq(
    group.poll(0, read=handle => {
      released.push(handle)
      Some(Event("must not read after dispose"))
    }),
    None,
  )
  released.sort()
  assert_eq(released, [10, 20])
}
