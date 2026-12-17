///|
test "a single queued effect can enqueue itself for the next flush round" {
  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let cell = owner.signal(0)
  let rendered : Array[Int32] = []
  let nested_flushes : Array[Int32] = []
  owner.effect(() => {
    let value = cell.get()
    rendered.push(value)
    if value == 1 {
      cell.set(2)
      nested_flushes.push(graph.flush())
    }
  })
  cell.set(1)
  assert_eq(graph.flush(), 2)
  assert_eq(nested_flushes, [0])
  assert_eq(rendered, [0, 1, 2])
  assert_eq(graph.pending_effects(), 0)
  owner.dispose()
}
