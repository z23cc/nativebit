///|
test "last scope releases the graph queue after flush and cancellation" {
  for flush in [true, false] {
    let graph = Graph::new()
    let owner = Scope::root(graph)
    let other = Scope::root(graph)
    let cell = owner.signal(1)
    owner.effect(() => cell.get() |> ignore)
    cell.set(2)
    other.dispose()
    assert_eq(graph.pending_effects(), 1)
    if flush {
      assert_eq(graph.flush(), 1)
    }
    owner.dispose()
    assert_eq(graph.live_scopes(), 0)
    assert_eq(graph.pending_effects(), 0)
    assert_eq(graph.pending.capacity(), 0)
  }
}

///|
test "deferred cleanup drops its closure storage after draining" {
  let graph = Graph::new()
  let seen = []
  graph.write_gate_closed = true
  graph.run_or_defer(() => seen.push(1))
  graph.run_or_defer(() => seen.push(2))
  assert_eq(graph.drain_deferred(), 0)
  graph.write_gate_closed = false
  assert_eq(graph.drain_deferred(), 2)
  assert_eq(seen, [1, 2])
  assert_eq(graph.deferred.capacity(), 0)
}

///|
test "last native binding releases the scene claim storage" {
  let graph = Graph::new()
  let driver = SceneDriver::new(graph)
  let root = driver.mount_root(1UL).unwrap()
  assert_true(driver.on_action(root, () => ()))
  assert_eq(graph.claims.length(), 1)
  driver.root_scope().dispose()
  assert_eq(graph.claims.length(), 0)
  assert_eq(graph.claims.capacity(), 0)
}
