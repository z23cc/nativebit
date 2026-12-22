///|
test "memo Check propagates down a chain only when the preceding value changes" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let source = owner.signal(0)
  let pair = owner.memo(() => source.get() / 2)
  let group = owner.memo(() => pair.get() / 2)
  let tip = owner.memo(() => "group \{group.get()}")
  let seen : Array[String] = []
  owner.effect(() => seen.push(tip.get()))
  assert_eq(seen, ["group 0"])
  assert_eq(
    (pair.computations(), group.computations(), tip.computations()),
    (1, 1, 1),
  )

  source.set(1)
  assert_eq(graph.flush(), 0)
  assert_eq(
    (pair.computations(), group.computations(), tip.computations()),
    (2, 1, 1),
  )

  source.set(2)
  assert_eq(graph.flush(), 0)
  assert_eq(
    (pair.computations(), group.computations(), tip.computations()),
    (3, 2, 1),
  )

  source.set(4)
  assert_eq(graph.flush(), 1)
  assert_eq(
    (pair.computations(), group.computations(), tip.computations()),
    (4, 3, 2),
  )
  assert_eq(seen, ["group 0", "group 1"])
}

///|
test "Memo peek computes fresh values without subscribing the calling effect" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let source = owner.signal(2)
  let trigger = owner.signal(0)
  let doubled = owner.memo(() => source.get() * 2)
  let seen : Array[Int32] = []
  assert_eq(doubled.computations(), 0)
  owner.effect(() => {
    trigger.get() |> ignore
    seen.push(doubled.peek())
  })
  assert_eq(seen, [4])
  assert_eq(doubled.computations(), 1)
  assert_eq(doubled.subscriber_count(), 0)
  source.set(3)
  assert_eq(graph.pending_effects(), 0)
  assert_eq(graph.flush(), 0)
  assert_eq(doubled.computations(), 1)
  assert_eq(doubled.peek(), 6)
  assert_eq(doubled.computations(), 2)
  source.set(4)
  trigger.set(1)
  assert_eq(graph.flush(), 1)
  assert_eq(seen, [4, 8])
  assert_eq(doubled.computations(), 3)
  assert_eq(doubled.subscriber_count(), 0)
}

///|
test "nested batches run each dependent effect once with the final values" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let x = owner.signal(0)
  let y = owner.signal(0)
  let pairs : Array[(Int32, Int32)] = []
  let xs : Array[Int32] = []
  let ys : Array[Int32] = []
  owner.effect(() => pairs.push((x.get(), y.get())))
  owner.effect(() => xs.push(x.get()))
  owner.effect(() => ys.push(y.get()))
  let mut runs_inside = 0
  let mut pending_inside = 0
  graph.batch(() => {
    x.set(1)
    y.set(2)
    graph.batch(() => {
      x.set(3)
      y.set(4)
    })
    runs_inside = graph.total_effect_runs()
    pending_inside = graph.pending_effects()
    x.set(5)
  })
  assert_eq(runs_inside, 3)
  assert_eq(pending_inside, 3)
  assert_eq(pairs, [(0, 0), (5, 4)])
  assert_eq(xs, [0, 5])
  assert_eq(ys, [0, 4])
  assert_eq(graph.total_effect_runs(), 6)
  assert_eq(graph.pending_effects(), 0)
}

///|
test "a surviving reader can read a disposed memo without resubscribing" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let child = owner.child()
  let trigger = owner.signal(0)
  let memo = child.memo(() => trigger.get() + 1)
  let seen = []
  owner.effect(() => seen.push((trigger.get(), memo.get())))
  assert_eq(memo.subscriber_count(), 1)
  child.dispose()
  assert_eq(memo.subscriber_count(), 0)
  trigger.set(2)
  assert_eq(graph.flush(), 1)
  assert_eq(seen, [(0, 1), (2, 1)])
  assert_eq(memo.subscriber_count(), 0)
  assert_eq(graph.live_subscriptions(), 1)
  owner.dispose()
  assert_eq(graph.live_subscriptions(), 0)
}
