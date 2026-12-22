///|
extern "C" fn count_allocations_begin() = "nb_signal_count_allocations_begin"

///|
extern "C" fn count_allocations_end() -> Int32 = "nb_signal_count_allocations_end"

///|
#borrow(array)
extern "C" fn read_probe(array : FixedArray[Int32]) -> Int32 = "nb_signal_read_probe"

///|
test "one of 1000 Signal cells updates with a constant allocation count" {
  // Force a MoonBit allocation to escape so a missing wrapper fails the test.
  count_allocations_begin()
  let probe = read_probe(FixedArray::make(32, 42))
  let probe_allocations = count_allocations_end()
  assert_eq(probe, 42)
  assert_true(
    probe_allocations > 0,
    msg="mi_malloc wrapper missed a MoonBit allocation",
  )

  let graph = @signal.Graph::new()
  let owner = @signal.Scope::root(graph)
  let rendered = FixedArray::make(1000, 0)
  let cells = Array::makei(1000, index => {
    let cell = owner.signal(0)
    owner.effect(() => rendered[index] = cell.get())
    cell
  })
  assert_eq(graph.live_subscriptions(), 1000)
  let cell = cells[0]
  for value in 1..<=20 {
    cell.set(value)
    assert_eq(graph.flush(), 1)
  }

  let mut first_count = 0
  for sample in 0..<300 {
    let value = sample + 21
    count_allocations_begin()
    cell.set(value)
    let ran = graph.flush()
    let count = count_allocations_end()
    assert_eq(ran, 1)
    assert_eq(rendered[0], value)
    if sample == 0 {
      first_count = count
    }
    assert_eq(
      count,
      first_count,
      msg="allocation count changed at sample \{sample}",
    )
  }
  assert_true(
    first_count <= 1,
    msg="single update allocated \{first_count} times",
  )
  owner.dispose()
}

///|
test "reordering a mounted virtual window has a fixed allocation budget" {
  for n in [8, 64, 256, 1024] {
    let scene = @engine.Scene::new()
    let layout = @engine.LayoutStyle::default()
    let list = scene.create_box(1UL, layout)
    assert_true(scene.set_root_node(list))
    let rows = Array::makei(n, i => {
      scene.create_box(i.to_uint64() + 2UL, layout)
    })
    let reversed = Array::makei(n, i => rows[n - 1 - i])
    let spec : @engine.VirtualListWindowSpec = {
      row_h_pt: 20.0,
      total_rows: n,
      first_row: 0,
      bucket_h_pt: 80.0,
      rendered_bucket: 0,
    }
    assert_true(scene.set_virtual_list_window(list, spec, rows) is Ok(_))
    for i in 0..<32 {
      let ordered = if i % 2 == 0 { reversed } else { rows }
      count_allocations_begin()
      let result = scene.set_virtual_list_window(list, spec, ordered)
      let calls = count_allocations_end()
      assert_true(result is Ok(_))
      assert_true(calls <= 3, msg="mounted rows=\{n}, allocations=\{calls}")
    }
    assert_eq(scene.children_ids(list), rows)
  }
}
