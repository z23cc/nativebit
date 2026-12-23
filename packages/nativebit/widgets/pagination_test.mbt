///|
test "pagination clamps pages, fills single gaps and keeps a stable number of places" {
  assert_true(@widgets.pagination_items(1, 0).is_empty())
  assert_true(@widgets.pagination_items(1, 1) is [Page(1)])
  assert_true(
    @widgets.pagination_items(-1, 10)
    is [Page(1), Page(2), Page(3), Page(4), Page(5), Gap, Page(10)],
  )
  assert_true(
    @widgets.pagination_items(11, 10)
    is [Page(1), Gap, Page(6), Page(7), Page(8), Page(9), Page(10)],
  )
  assert_true(
    @widgets.pagination_items(5, 10)
    is [Page(1), Gap, Page(4), Page(5), Page(6), Gap, Page(10)],
  )
  assert_true(
    @widgets.pagination_items(3, 9, siblings=0)
    is [Page(1), Page(2), Page(3), Gap, Page(9)],
  )
  for p in 1..<=20 {
    assert_eq(@widgets.pagination_items(p, 20, siblings=2).length(), 9)
  }
}

///|
fn page_button(page : UInt64) -> UInt64 {
  @widgets.part_key(
    @widgets.part_key(@widgets.part_key(30UL, 0x50474B45UL), page),
    0x42544EUL,
  )
}

///|
test "pagination roves without selecting and transfers focus at both ends" {
  let f = layered_fx()
  let page = f.scope.signal(3)
  let _ = f.ui.pagination(
    f.scope,
    f.root,
    30UL,
    "Results",
    () => page.get(),
    () => 5,
    p => page.set(p),
  )
  let prev = @widgets.part_key(30UL, 0x50474246UL)
  let next = @widgets.part_key(30UL, 0x50474657UL)
  f.settle_layout()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(page_button(3UL)))
  f.step_key(@engine.vk_right)
  assert_true(f.on(page_button(4UL)))
  assert_eq(page.peek(), 3)
  f.step_key(@engine.vk_return)
  assert_eq(page.peek(), 4)
  f.step_key(@engine.vk_end)
  assert_true(f.on(next))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(page.peek(), 5)
  assert_false(has(f.ax_by_key(next).flags, ax_enabled))
  assert_true(f.on(page_button(5UL)))
  page.set(2)
  f.frame()
  f.step_key(@engine.vk_home)
  assert_true(f.on(prev))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(page.peek(), 1)
  assert_false(has(f.ax_by_key(prev).flags, ax_enabled))
  assert_true(f.on(page_button(1UL)))
}

///|
test "pagination exposes clamped page names when compact and when expanded again" {
  let f = layered_fx(w=900.0)
  let (host, width) = f.resize_host(true)
  let page = f.scope.signal(25)
  let changes : Array[Int32] = []
  let _ = f.ui.pagination(
    f.scope,
    host,
    30UL,
    "Results",
    () => page.get(),
    () => 20,
    p => changes.push(p),
  )
  f.settle_layout()
  assert_eq(f.ax_by_key(page_button(20UL)).label, "Page 20, current page")
  width.set(200.0)
  f.settle_layout()
  assert_true(f.ax().iter().any(r => r.label == "Page 20 of 20"))
  assert_false(f.scene().find_unique_by_key(page_button(20UL)).is_present())
  page.set(-2)
  f.settle_layout()
  assert_true(f.ax().iter().any(r => r.label == "Page 1 of 20"))
  width.set(800.0)
  f.settle_layout()
  assert_eq(f.ax_by_key(page_button(1UL)).label, "Page 1, current page")
  assert_eq(f.ax_by_key(page_button(2UL)).label, "Page 2")
  assert_true(changes.is_empty())
}
