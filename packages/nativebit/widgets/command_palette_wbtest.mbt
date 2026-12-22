///|
test "incremental ranking matches full search across edits, ties and source changes" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let list = sc.signal([
    CommandItem::new(1U, "Open"),
    CommandItem::new(2U, "Open", subtitle="open by path"),
    CommandItem::new(3U, "打开文件", subtitle="open file"),
    CommandItem::new(4U, "Open Folder"),
  ])
  let query = sc.signal("")
  let matches = palette_search(
    sc,
    sc.memo(() => list.get().copy()),
    sc.memo(() => query.get()),
  )
  for
    q in [
      "", " o", " op", " op ", " op f", " op fo", " op foo", "op", "打", "打开",
      "打开文", "", "OP", "open",
    ] {
    query.set(q)
    assert_eq(matches.get(), filter_commands(list.peek(), q))
  }
  list.set([CommandItem::new(5U, "Open File"), list.peek()[0]])
  query.set("open f")
  assert_eq(matches.get(), filter_commands(list.peek(), "open f"))
  sc.dispose()
}
