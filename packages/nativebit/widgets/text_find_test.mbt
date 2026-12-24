///|
test "reader find spans rich runs, cells and code without changing selection" {
  let r = reader(
    Markdown(
      "🌿 **Te**st Test testing\n\nA|B\n-| -\nTest|y\n\n```mbt\nTEST\n```",
    ),
    false,
  )
  let region = r.view.region.unwrap()
  region.select_all()
  let copy = region.selected_text()
  let f = r.view.finder
  assert_eq(f.plain_text(), copy)
  f.find("test", ignore_case=true, whole_word=true)
  assert_eq(f.matches().length(), 4)
  assert_eq(f.matches()[0].start, 3)
  assert_true(f.step(backward=true))
  assert_eq(f.current(), Some(3))
  assert_true(f.step())
  assert_eq(f.current(), Some(0))
  r.frame()
  assert_eq(region.selected_text(), copy)
  f.find("[", regex=true)
  assert_eq(f.find_error(), "Invalid regex")
  assert_false(f.step())
  f.find("x".repeat(129), regex=true)
  assert_eq(f.find_error(), "Search limit")
  let long = reader(Markdown("one\n\n".repeat(50) + "x".repeat(65500)), true)
  long.view.finder.find("ONE", ignore_case=true)
  assert_eq(long.view.finder.matches().length(), 50)
  long.view.finder.find("one", regex=true)
  assert_eq(long.view.finder.find_error(), "Search limit")
  assert_eq(long.view.finder.matches(), [])
  f.find("T.st", regex=true, whole_word=true)
  assert_eq(f.matches().length(), 3)
  assert_eq(f.find_error(), "")
}

///|
test "a snapshot keeps the growing prefix and drops changed hits permanently" {
  let r = reader(Growing("red\n\nred"), true, selectable=false)
  let f = r.view.finder
  f.find("red")
  let old = f.matches()
  assert_eq(old.length(), 2)
  assert_true(f.reveal(old[1]))
  r.source.set(Growing("red\n\nred wine\n\nred"))
  r.frame()
  assert_eq(f.matches(), old)
  r.source.set(Markdown("red\n\nnew red wine\n\nred"))
  r.frame()
  assert_eq(f.matches(), [old[0]])
  assert_false(f.reveal(old[1]))
  assert_eq(f.current(), None)
}

///|
test "virtual find reaches an unmounted paragraph" {
  let r = reader(Markdown("filler\n\n".repeat(300) + "end"), true, h=120)
  let f = r.view.finder
  f.find("end")
  assert_true(f.step())
  r.frame()
  assert_true(r.view.scroll.unwrap().offset().1 > 0)
  r.text_id("end") |> ignore
}

///|
test "log find retains the unfiltered wrapped lines and invalidates overwrite and eviction" {
  let f = fx(w=180)
  let b = @terminal.LogBuffer::new(line_limit=3)
  let wrap = f.scope.signal(true)
  b.append_text("first\n" + "x".repeat(50) + "\nlast")
  let v = f.ui.log_view(f.scope, f.root, 2UL, b, viewport_h=60, soft_wrap=() => {
    wrap.get()
  })
  f.frame()
  f.frame()
  let finder = v.finder
  let n = v.pane.list.total_rows()
  finder.find("first|last|x{40}", regex=true)
  let old = finder.matches()
  assert_eq(old.length(), 3)
  assert_true(finder.step())
  f.frame()
  assert_eq(n, v.pane.list.total_rows())
  assert_true(n > 3)
  wrap.set(false)
  f.frame()
  assert_eq(finder.matches(), old)
  b.append_text("\rLOST")
  f.frame()
  assert_eq(finder.matches(), [old[0], old[1]])
  b.append_text("\nmore")
  f.frame()
  assert_eq(finder.matches(), [old[1]])
  assert_false(finder.reveal(old[0]))
}

///|
test "readers can anchor a toolbar after dragging and clear its bounds" {
  let r = reader(Markdown("selected words"), false)
  let region = r.view.region.unwrap()
  let changes = []
  r.f.scope.effect(() => changes.push(region.dragging()))
  let (x, y) = r.point("selected words", 0)
  let (u, v) = r.point("selected words", 8)
  r.f.driver.push_pointer(x, y, Down)
  r.f.driver.push_pointer(u, v, Move)
  assert_true(region.dragging())
  r.f.driver.push_pointer(u, v, Up)
  assert_false(region.dragging())
  assert_true(changes.contains(true))
  assert_eq(changes.last(), Some(false))
  assert_true(region.bounds() is Some(box) && box.w > 0 && box.h > 0)
  region.clear()
  assert_eq(region.bounds(), None)
}
