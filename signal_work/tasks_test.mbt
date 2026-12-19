///|
test "task groups admit only new tickets and release reverse admission order on close" {
  let (driver, work) = work_fixture()
  let owner = driver.root_scope().child()
  let opened = []
  let released = []
  let tasks : @signal_work.ScopedTasks[Int32, Unit] = work
    .tasks(owner, 2, handle => released.push(handle), (_, _) => ())
    .unwrap()
  let open_job = fn(ticket) {
    opened.push(ticket)
    ticket
  }
  assert_false(tasks.start(0, () => open_job(0)))
  assert_true(tasks.start(1, () => open_job(1)))
  assert_false(tasks.start(1, () => open_job(1)))
  assert_true(tasks.start(2, () => open_job(2)))
  assert_false(tasks.start(3, () => open_job(3)))
  assert_eq(opened, [1, 2])
  assert_eq(tasks.post(1, Event(())), Accepted)
  assert_true(tasks.cancel(1))
  assert_eq(tasks.post(1, Event(())), Dropped)
  assert_true(tasks.start(3, () => open_job(3)))
  assert_eq(tasks.post(2, Complete(())), Accepted)
  owner.dispose()
  owner.dispose()
  tasks.close()
  assert_eq(released, [1, 3, 2])
  assert_eq(tasks.post(2, Complete(())), Dropped)
  assert_false(tasks.start(3, () => open_job(3)))
  assert_false(tasks.start(4, () => open_job(4)))
  let zero : @signal_work.ScopedTasks[Int32, Unit] = work
    .tasks(driver.root_scope(), 0, _ => (), (_, _) => ())
    .unwrap()
  assert_false(zero.start(1, () => open_job(1)))
  assert_eq(opened, [1, 2, 3])
}

///|
test "mailbox coalesces progress, preserves events and reports timeout at the deadline" {
  let (driver, work) = work_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen : Array[(Int32, @task.TaskUpdate[String])] = []
  let released = []
  let tasks = work
    .tasks(driver.root_scope(), 2, handle => released.push(handle), (
      ticket,
      update,
    ) => seen.push((ticket, update)))
    .unwrap()
  driver.frame(shaper) |> ignore
  assert_true(tasks.start(1, () => 10, timeout=(50UL, "timeout")))
  assert_true(tasks.start(2, () => 20, timeout=(100UL, "unused")))
  assert_eq(tasks.post(1, Progress("stale")), Accepted)
  assert_eq(tasks.post(1, Progress("current")), Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(seen, [(1, Progress("current"))])
  assert_false(driver.needs_frame())
  assert_eq(driver.work_wait_ms(20UL, 250), 30)
  assert_eq(driver.work_wait_ms(20UL, 8), 8)
  assert_eq(driver.work_wait_ms(20UL, -1), 30)
  assert_eq(tasks.post(1, Event("event before timeout")), Accepted)
  assert_eq(tasks.post(1, Complete("backpressured")), Backpressured)
  assert_eq(tasks.post(2, Complete("posted")), Accepted)
  assert_eq(tasks.post(2, Progress("too late")), Dropped)
  driver.set_frame_time(49UL)
  driver.frame(shaper) |> ignore
  assert_eq(seen[1], (2, Complete("posted")))
  assert_eq(released, [20])
  driver.set_frame_time(50UL)
  assert_true(driver.needs_frame())
  driver.frame(shaper) |> ignore
  assert_eq(seen[2], (1, Event("event before timeout")))
  assert_eq(released, [20])
  assert_true(driver.needs_frame())
  driver.frame(shaper) |> ignore
  assert_eq(seen[3], (1, Complete("timeout")))
  assert_eq(released, [20, 10])
  assert_eq(tasks.post(1, Event("late")), Dropped)
  assert_false(tasks.start(2, () => 21))
  assert_eq(driver.work_wait_ms(50UL, -1), -1)

  assert_true(tasks.start(3, () => 30))
  assert_eq(tasks.post(3, Event("before retry")), Accepted)
  assert_eq(tasks.post(3, Complete("after drain")), Backpressured)
  driver.frame(shaper) |> ignore
  assert_eq(tasks.post(3, Complete("after drain")), Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(seen[4], (3, Event("before retry")))
  assert_eq(seen[5], (3, Complete("after drain")))
  assert_eq(released, [20, 10, 30])
}

///|
test "task reads wake an idle driver and ready peers take turns" {
  let (driver, work) = work_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen = []
  let read = []
  let releases = []
  let mut available = false
  let tasks : @signal_work.ScopedTasks[Int32, Int32] = work
    .tasks(
      driver.root_scope(),
      2,
      h => releases.push(h),
      (ticket, update) => seen.push((ticket, update)),
      read=h => {
        read.push(h)
        if !available {
          None
        } else if h == 1 {
          Some(Event(1))
        } else {
          Some(Complete(2))
        }
      },
    )
    .unwrap()
  assert_true(tasks.start(1, () => 1))
  assert_true(tasks.start(2, () => 2))
  driver.frame(shaper) |> ignore
  assert_eq(read, [1, 2])
  assert_false(driver.needs_frame())
  available = true
  tasks.wake()
  assert_true(driver.needs_frame())
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(seen, [(1, Event(1)), (2, Complete(2))])
  assert_eq(releases, [2])
  assert_true(tasks.cancel(1))
  assert_eq(releases, [2, 1])
  assert_false(driver.needs_frame())
}

///|
test "equal tickets in independent owning scopes are isolated and foreign scopes fail closed" {
  let (driver, work) = work_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let first = driver.root_scope().child()
  let second = driver.root_scope().child()
  let foreign = @signal.Scope::root(driver.graph())
  let seen = []
  let no_tasks : @signal_work.ScopedTasks[Int32, Int32]? = work.tasks(
    foreign,
    1,
    _ => (),
    (_, _) => (),
  )
  assert_true(no_tasks is None)
  assert_true(@signal_work.FrameWork::install(driver) is None)
  let a = work
    .tasks(first, 1, _ => (), (ticket, update) => seen.push((ticket, update)))
    .unwrap()
  let b = work
    .tasks(second, 1, _ => (), (ticket, update) => seen.push((ticket, update)))
    .unwrap()
  assert_true(a.start(1, () => 100))
  assert_true(b.start(1, () => 200))
  assert_eq(a.post(1, Complete(100)), Accepted)
  assert_eq(b.post(1, Complete(200)), Accepted)
  first.dispose()
  assert_eq(a.post(1, Complete(101)), Dropped)
  driver.frame(shaper) |> ignore
  assert_eq(seen, [(1, Complete(200))])
  let fresh = driver.root_scope().child()
  let binding = work.bind_append(fresh, 1U, _ => ()).unwrap()
  assert_false(
    work.append(second, Some(binding), 1UL, 1UL, "wrong scope", _ => ()),
  )
  assert_true(
    work.append(fresh, Some(binding), 1UL, 1UL, "correct scope", _ => ()),
  )
  foreign.dispose()
}

///|
test "scoped slot replaces once, consumes failed opens and ignores late clears" {
  let (driver, _) = work_fixture()
  let owner = driver.root_scope().child()
  let calls = []
  let slot = @signal_work.ScopedSlot::new(owner, handle => {
    calls.push(("release", handle))
  })
  slot.start(1, () => {
    calls.push(("open", 1))
    Some(1)
  })
  slot.start(2, () => {
    calls.push(("open", 2))
    Some(2)
  })
  slot.clear(ticket=1)
  assert_eq(slot.get(1), None)
  assert_eq(slot.get(2), Some(2))
  slot.start(3, () => {
    calls.push(("open", 3))
    None
  })
  slot.start(3, () => {
    calls.push(("unexpected", 3))
    Some(3)
  })
  slot.start(4, () => Some(4))
  owner.dispose()
  slot.clear()
  slot.start(5, () => {
    calls.push(("unexpected", 5))
    Some(5)
  })
  assert_eq(slot.get(4), None)
  assert_eq(calls, [
    ("open", 1),
    ("release", 1),
    ("open", 2),
    ("release", 2),
    ("open", 3),
    ("release", 4),
  ])
}

///|
test "scoped stream reports gaps and backpressure and drops posts after withdrawal" {
  let (driver, work) = work_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen : Array[(Int32, @streams.Update[String, Int32, Unit])] = []
  let released = []
  let stream = work
    .streams(driver.root_scope(), 1, h => released.push(h), (ticket, update) => {
      seen.push((ticket, update))
    })
    .unwrap()
  assert_true(stream.start(1, () => 100, after=2UL))
  assert_eq(stream.post(1, Data(2UL, "duplicate")), Duplicate)
  assert_eq(stream.post(1, Data(4UL, "gap")), Gap(3UL))
  assert_eq(stream.post(1, Data(3UL, "received")), Accepted)
  assert_eq(stream.post(1, Data(4UL, "backpressured")), Backpressured)
  driver.frame(shaper) |> ignore
  assert_eq(seen, [(1, Data(3UL, "received"))])
  assert_eq(stream.post(1, Data(4UL, "withdrawn")), Accepted)
  assert_true(stream.cancel(1))
  assert_eq(stream.post(1, Data(4UL, "late")), Dropped)
  assert_false(stream.start(1, () => 101))
  assert_true(stream.start(2, () => 200))
  assert_eq(stream.post(2, End(Ok(()))), Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(seen, [(1, Data(3UL, "received")), (2, End(Ok(())))])
  assert_eq(released, [100, 200])
}
