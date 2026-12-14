///|
test "stream admission opens only increasing tickets and retries a capacity rejection" {
  let opened : Array[Int32] = []
  let released : Array[Int32] = []
  let group : @streams.StreamGroup[Int32, String, Int32, String] = @streams.StreamGroup::new(
    1,
    handle => released.push(handle),
  )
  let open = (handle : Int32) => {
    opened.push(handle)
    handle
  }
  assert_false(group.active())
  assert_true(group.start(2, () => open(20)))
  assert_true(group.active())
  assert_false(group.start(7, () => open(71)))
  assert_eq(group.post(7, Data(1UL, "unadmitted")), Dropped)
  assert_eq(opened, [20])
  assert_eq(group.post(2, Data(1UL, "discard on cancel")), Accepted)
  assert_true(group.cancel(2))
  assert_false(group.cancel(2))
  assert_false(group.active())
  assert_eq(released, [20])
  assert_eq(group.poll(), None)
  assert_eq(group.post(2, Data(2UL, "cancelled")), Dropped)
  assert_false(group.start(1, () => open(10)))
  assert_false(group.start(2, () => open(21)))
  assert_true(group.start(7, () => open(70)))
  assert_eq(opened, [20, 70])
  group.dispose()
  assert_eq(released, [20, 70])
}

///|
test "stream resumes at the next sequence and retries data after backpressure" {
  let group : @streams.StreamGroup[Int32, String, Int32, String] = @streams.StreamGroup::new(
    1,
    _ => (),
  )
  assert_true(group.start(1, () => 10, after=40UL))
  assert_eq(group.post(1, Data(39UL, "older")), Duplicate)
  assert_eq(group.post(1, Data(40UL, "cursor")), Duplicate)
  assert_eq(group.post(1, Data(42UL, "future")), Gap(41UL))
  assert_eq(group.poll(), None)

  assert_eq(group.post(1, Data(41UL, "first")), Accepted)
  assert_eq(group.post(1, Data(41UL, "duplicate before poll")), Duplicate)
  assert_eq(group.post(1, Data(42UL, "second")), Backpressured)
  assert_eq(group.poll(), Some((1, Data(41UL, "first"))))
  assert_eq(group.post(1, Data(41UL, "duplicate after poll")), Duplicate)
  assert_eq(group.post(1, Data(43UL, "still a gap")), Gap(42UL))
  assert_eq(group.poll(), None)
  assert_eq(group.post(1, Data(42UL, "second")), Accepted)
  assert_eq(group.poll(), Some((1, Data(42UL, "second"))))
  assert_eq(group.poll(), None)
  group.dispose()
}

///|
test "stream coalesces progress and delivers data before a retried end" {
  let released : Array[Int32] = []
  let group : @streams.StreamGroup[Int32, String, Int32, String] = @streams.StreamGroup::new(
    1,
    handle => released.push(handle),
  )
  assert_true(group.start(1, () => 10))
  assert_eq(group.post(1, Progress(10)), Accepted)
  assert_eq(group.post(1, Progress(20)), Accepted)
  assert_eq(group.poll(), Some((1, Progress(20))))
  assert_eq(group.poll(), None)

  assert_eq(group.post(1, Progress(30)), Accepted)
  assert_eq(group.post(1, Data(1UL, "chunk")), Accepted)
  assert_eq(group.post(1, Progress(40)), Backpressured)
  assert_eq(group.post(1, End(Err("disconnected"))), Backpressured)
  assert_eq(group.poll(), Some((1, Data(1UL, "chunk"))))

  assert_eq(group.post(1, Progress(50)), Accepted)
  assert_eq(group.post(1, End(Err("disconnected"))), Accepted)
  assert_true(group.active())
  assert_eq(released, [])
  assert_eq(group.post(1, Data(2UL, "too late")), Dropped)
  assert_eq(group.post(1, End(Ok(()))), Dropped)
  assert_eq(group.poll(), Some((1, End(Err("disconnected")))))
  assert_false(group.active())
  assert_false(group.cancel(1))
  assert_eq(group.post(1, Progress(60)), Dropped)
  assert_eq(group.poll(), None)
  group.dispose()
  assert_eq(released, [10])
}

///|
test "stream polling gives a ready peer a turn while the first stream stays ready" {
  let group : @streams.StreamGroup[Int32, String, Int32, String] = @streams.StreamGroup::new(
    3,
    _ => (),
  )
  assert_true(group.start(1, () => 10))
  assert_true(group.start(2, () => 20))
  assert_true(group.start(3, () => 30))
  assert_eq(group.post(1, Data(1UL, "first")), Accepted)
  assert_eq(group.poll(), Some((1, Data(1UL, "first"))))

  assert_eq(group.post(1, Data(2UL, "second")), Accepted)
  assert_eq(group.post(3, Data(1UL, "peer")), Accepted)
  assert_eq(group.poll(), Some((3, Data(1UL, "peer"))))
  assert_eq(group.post(3, End(Ok(()))), Accepted)
  assert_eq(group.poll(), Some((1, Data(2UL, "second"))))
  assert_eq(group.poll(), Some((3, End(Ok(())))))
  assert_eq(group.poll(), None)
  group.dispose()
}

///|
test "stream disposal discards pending updates and releases each remaining handle once" {
  let released : Array[Int32] = []
  let group : @streams.StreamGroup[Int32, String, Int32, String] = @streams.StreamGroup::new(
    2,
    handle => released.push(handle),
  )
  assert_true(group.start(1, () => 10))
  assert_true(group.start(2, () => 20))
  assert_eq(group.post(1, Data(1UL, "discard")), Accepted)
  assert_eq(group.post(2, End(Ok(()))), Accepted)
  assert_eq(released, [])
  group.dispose()
  assert_eq(released.length(), 2)
  assert_true(released.contains(10))
  assert_true(released.contains(20))
  group.dispose()
  assert_eq(released.length(), 2)
  assert_false(group.active())
  assert_eq(group.poll(), None)
  assert_false(group.cancel(1))
  assert_false(group.cancel(2))
  assert_eq(group.post(2, End(Ok(()))), Dropped)
}
