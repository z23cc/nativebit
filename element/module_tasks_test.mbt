///|
test "ModuleTasks sync drops queued completion when the owner closes" {
  let modules = @element.ModuleSet::subscribed([], (
    interests : Array[@element.ModuleSubscription],
  ) => interests).open([@element.Ticket("work", 1UL)])
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(tasks.start(modules, 1, () => 10))
  assert_eq(tasks.post_status(modules, 1, Complete("queued")), Accepted)
  assert_eq(released, [])

  let closed = modules.close(modules.active_id())
  tasks.sync(closed)
  assert_eq(tasks.tickets(), [])
  assert_eq(released, [10])
  assert_true(tasks.poll(closed, 0) is None)
  assert_eq(tasks.post_status(closed, 1, Event("late")), Dropped)
  tasks.sync(closed)
  tasks.dispose()
  assert_eq(released, [10])
}

///|
test "ModuleTasks drops queued and late mail after ticket withdrawal" {
  let modules = @element.ModuleSet::subscribed([@element.Ticket("work", 1UL)], (
    interests : Array[@element.ModuleSubscription],
  ) => interests)
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(tasks.start(modules, 1, () => 10))
  assert_eq(tasks.post_status(modules, 1, Event("queued")), Accepted)

  let withdrawn = modules.replace(modules.active_id(), [])
  assert_eq(tasks.post_status(withdrawn, 1, Event("late")), Dropped)
  assert_eq(tasks.tickets(), [])
  assert_eq(released, [10])
  assert_true(tasks.poll(withdrawn, 0) is None)
  tasks.sync(withdrawn)
  tasks.dispose()
  assert_eq(released, [10])
}

///|
test "ModuleTasks isolates matching owner IDs and tickets in independent module sets" {
  let describe = (_ : String) => [@element.Ticket("work", 1UL)]
  let left = @element.ModuleSet::subscribed("left", describe)
  let right = @element.ModuleSet::subscribed("right", describe)
  assert_eq(left.active_id(), right.active_id())
  let released : Array[Int32] = []
  let left_tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  let right_tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(left_tasks.start(left, 1, () => 10))
  assert_true(right_tasks.start(right, 1, () => 20))
  assert_eq(left_tasks.post_status(left, 1, Event("left")), Accepted)
  assert_eq(right_tasks.post_status(right, 1, Complete("right")), Accepted)

  guard left_tasks.poll(left, 0) is Some((owner, 1, Event("left"))) else {
    fail("expected the left task's event")
  }
  assert_eq(left.resolve(owner), Some("left"))
  assert_eq(right.resolve(owner), None)
  assert_eq(left_tasks.post_status(left, 1, Event("left again")), Accepted)
  assert_true(left_tasks.poll(right, 0) is None)
  assert_eq(left_tasks.tickets(), [])
  assert_eq(released, [10])

  guard right_tasks.poll(right, 0) is Some((owner, 1, Complete("right"))) else {
    fail("expected the right task's completion")
  }
  assert_eq(right.resolve(owner), Some("right"))
  assert_eq(left.resolve(owner), None)
  assert_eq(released, [10, 20])
}

///|
test "ModuleTasks reads from an inactive owner and returns its reference" {
  let owner_modules = @element.ModuleSet::subscribed("worker", name => {
    if name == "worker" {
      [@element.Ticket("work", 1UL)]
    } else {
      []
    }
  })
  let modules = owner_modules.open("visible")
  let released : Array[Int32] = []
  let reads : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(tasks.start(owner_modules, 1, () => 10))
  let update = tasks.poll(modules, 0, read=handle => {
    reads.push(handle)
    Some(Complete("read"))
  })
  guard update is Some((owner, 1, Complete("read"))) else {
    fail("expected completion from the inactive owner")
  }
  assert_eq(modules.active(), "visible")
  assert_eq(owner.id, owner_modules.active_id())
  assert_eq(modules.resolve(owner), Some("worker"))
  assert_eq(reads, [10])
  assert_eq(tasks.tickets(), [])
  assert_eq(released, [10])
}

///|
test "ModuleTasks returns timeout completion to the owner at the deadline" {
  let modules = @element.ModuleSet::subscribed([@element.Ticket("work", 1UL)], (
    interests : Array[@element.ModuleSubscription],
  ) => interests)
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(tasks.start(modules, 1, () => 10, timeout=(50UL, "timeout")))
  assert_true(tasks.poll(modules, 49) is None)
  assert_eq(released, [])
  assert_eq(tasks.post_status(modules, 1, Progress("pending")), Accepted)
  guard tasks.poll(modules, 50) is Some((owner, 1, Complete("timeout"))) else {
    fail("expected timeout at the deadline")
  }
  assert_eq(owner.id, modules.active_id())
  assert_eq(tasks.tickets(), [])
  assert_eq(tasks.post_status(modules, 1, Complete("late")), Dropped)
  assert_true(tasks.poll(modules, 51) is None)
  tasks.dispose()
  assert_eq(released, [10])
}

///|
test "ModuleTasks rejects reused tickets after close and drops stale mail" {
  let base = @element.ModuleSet::subscribed([], (
    interests : Array[@element.ModuleSubscription],
  ) => interests)
  let modules = base.open([@element.Ticket("work", 2UL)])
  let opened : Array[Int32] = []
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  let open = (handle : Int32) => {
    opened.push(handle)
    handle
  }
  assert_true(tasks.start(modules, 2, () => open(20)))

  let reopened = modules
    .close(modules.active_id())
    .open([
      @element.Ticket("work", 1UL),
      @element.Ticket("work", 2UL),
      @element.Ticket("work", 3UL),
      @element.Ticket("other", 4UL),
    ])
  assert_false(tasks.start(reopened, 2, () => open(21)))
  assert_eq(released, [20])
  assert_false(tasks.start(reopened, 1, () => open(10)))
  assert_false(tasks.start(reopened, 4, () => open(40)))
  assert_true(tasks.start(reopened, 3, () => open(30)))
  assert_eq(opened, [20, 30])
  assert_eq(tasks.post_status(reopened, 2, Complete("stale")), Dropped)
  assert_eq(tasks.tickets(), [3])
  assert_eq(tasks.post_status(reopened, 3, Complete("fresh")), Accepted)
  guard tasks.poll(reopened, 0) is Some((owner, 3, Complete("fresh"))) else {
    fail("expected the fresh ticket to complete")
  }
  assert_eq(owner.id, reopened.active_id())
  assert_eq(released, [20, 30])
}

///|
test "ModuleTasks backpressures a full mailbox until its event is polled" {
  let modules = @element.ModuleSet::subscribed([@element.Ticket("work", 1UL)], (
    interests : Array[@element.ModuleSubscription],
  ) => interests)
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    1,
    handle => released.push(handle),
  )
  assert_true(tasks.start(modules, 1, () => 10))
  assert_eq(tasks.post_status(modules, 1, Event("first")), Accepted)
  assert_eq(tasks.post_status(modules, 1, Complete("done")), Backpressured)
  assert_true(tasks.poll(modules, 0) is Some((_, 1, Event("first"))))
  assert_eq(released, [])
  assert_eq(tasks.post_status(modules, 1, Complete("done")), Accepted)
  assert_eq(tasks.post_status(modules, 1, Event("late")), Dropped)
  assert_true(tasks.poll(modules, 0) is Some((_, 1, Complete("done"))))
  assert_eq(released, [10])
}

///|
test "ModuleTasks dispose discards mail and releases each handle once" {
  let modules = @element.ModuleSet::subscribed(
    [
      @element.Ticket("work", 1UL),
      @element.Ticket("work", 2UL),
      @element.Ticket("work", 3UL),
    ],
    (interests : Array[@element.ModuleSubscription]) => interests,
  )
  let released : Array[Int32] = []
  let tasks : @element.ModuleTasks[Int32, String] = @element.ModuleTasks::new(
    "work",
    2,
    handle => released.push(handle),
  )
  assert_true(tasks.start(modules, 1, () => 10))
  assert_true(tasks.start(modules, 2, () => 20))
  assert_eq(tasks.post_status(modules, 1, Event("queued")), Accepted)
  assert_eq(tasks.post_status(modules, 2, Complete("queued")), Accepted)
  tasks.dispose()
  assert_eq(tasks.tickets(), [])
  assert_true(tasks.poll(modules, 0) is None)
  assert_eq(tasks.post_status(modules, 1, Event("late")), Dropped)
  let mut opened = false
  assert_false(
    tasks.start(modules, 3, () => {
      opened = true
      30
    }),
  )
  assert_false(opened)
  tasks.sync(modules)
  tasks.dispose()
  released.sort()
  assert_eq(released, [10, 20])
}
