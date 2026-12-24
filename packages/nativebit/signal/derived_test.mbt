///|
test "writable memo settles selected row and record in the same batch" {
  let g = @signal.Graph::new()
  let sc = @signal.Scope::root(g)
  let rows = sc.signal(["a", "b"])
  let selected = sc.writable_memo(() => rows.get().get(0))
  selected.set(Some("b"))
  let field = sc.writable_memo(() => selected.get().unwrap_or(""))
  let seen = []
  sc.effect(() => seen.push(field.get()))
  g.batch(() => field.set("draft"))
  let reads = []
  g.batch(() => {
    rows.set(["a", "c"])
    reads.push(field.get())
    selected.set(Some("c"))
    reads.push(field.peek())
  })
  assert_eq(reads, ["a", "c"])
  assert_eq(seen, ["b", "draft", "c"])
  g.batch(() => rows.set([]))
  assert_eq(field.get(), "")
  sc.dispose()
  assert_eq(g.live_subscriptions(), 0)
}

///|
test "typed bindings are nearest, independent and scoped across 1000 rows" {
  let g = @signal.Graph::new()
  let root = @signal.Scope::root(g)
  let page = root.child()
  let row = @signal.ContextKey::new(-1)
  let other = @signal.ContextKey::new(-1)
  page.provide(row, 7)
  page.provide(other, 8)
  let rows = Array::makei(1000, i => {
    let sc = page.child()
    sc.provide(row, i)
    sc.child()
  })
  for i, cell in rows {
    assert_eq(row.get(cell), i)
    assert_eq(other.get(cell), 8)
  }
  assert_eq(row.get(page), 7)
  assert_eq(row.get(root.child()), -1)
  let source = root.signal(0)
  let key = @signal.ContextKey::new(root.signal(-1))
  let accessor = @signal.ContextKey::new(() => -1)
  page.provide(key, source)
  page.provide(accessor, () => source.get() + 1)
  let seen = []
  rows[0].effect(() => {
    seen.push((key.get(rows[0]).get(), accessor.get(rows[0])()))
  })
  g.batch(() => source.set(3))
  assert_eq(seen, [(0, 1), (3, 4)])
  page.dispose()
  page.provide(row, 9)
  assert_eq(row.get(rows[0]), -1)
  assert_eq(row.get(page), -1)
  root.dispose()
  assert_eq(g.live_scopes(), 0)
  assert_eq(g.live_subscriptions(), 0)
}
