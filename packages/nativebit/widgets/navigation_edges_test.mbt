///|
test "F10 with a menu open by pointer closes it and still returns to the first focus" {
  let f = layered_fx()
  let model = menu_bar_fixture(f, Ref(0U))
  f.click_key(menu_heading(200UL))
  f.settle_layout()
  assert_eq(model.peek().levels.length(), 1)
  f.step_key(@engine.vk_f10)
  f.settle_layout()
  assert_true(f.on(menu_heading(200UL)))
  assert_eq(model.peek().levels.length(), 0)
  assert_eq(f.menu_rows().length(), 0)
  f.step_key(@engine.vk_escape)
  f.settle_layout()
  assert_true(f.on(10UL))
}

///|
test "F10 from another menu closes that one and returns to its opener" {
  let f = layered_fx()
  let _ = menu_bar_fixture(f, Ref(0U))
  let other = f.scope.signal(@widgets.MenuModel::closed())
  let _ = f.ui.menu_button(
    f.scope,
    f.root,
    40UL,
    () => "Actions",
    500UL,
    other,
    two_rows,
    _ => (),
  )
  f.settle_layout()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(40UL)))
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(f.menu_rows().length(), 2)
  f.step_key(@engine.vk_f10)
  f.settle_layout()
  assert_eq(f.menu_rows().length(), 0)
  assert_true(f.on(menu_heading(100UL)))
  f.step_key(@engine.vk_f10)
  f.settle_layout()
  assert_true(f.on(40UL))
}

///|
test "a carousel that wraps keeps going round by itself" {
  let f = layered_fx()
  let slide = f.scope.signal(0)
  let seen : Array[Int32] = []
  let _ = f.ui.carousel(
    f.scope,
    f.root,
    90UL,
    "Photos",
    () => 3,
    () => slide.get(),
    i => slide.set(i),
    (_, _, _) => (),
    auto_ms=() => 1000,
    wrap=true,
  )
  f.at_ms(1000UL)
  for i in 1..<6 {
    f.at_ms(1000UL + i.to_uint64() * 1010UL)
    seen.push(slide.peek())
  }
  assert_eq(seen, [1, 2, 0, 1, 2])
}

///|
test "a hover card does not ask to open for an anchor that is gone" {
  let f = layered_fx()
  let calls : Array[Bool] = []
  let owner = f.scope.child()
  let anchor = f.ui.button(owner, f.root, 10UL, () => "Name", () => ())
  assert_true(
    f.ui.hover_card(f.scope, 20UL, anchor, () => false, v => calls.push(v), (
      _,
      _,
    ) => ()),
  )
  f.at_ms(1000UL)
  f.hover_key(10UL)
  f.at_ms(1010UL)
  owner.dispose()
  f.at_ms(1020UL)
  f.at_ms(1600UL)
  f.at_ms(2600UL)
  assert_true(calls.is_empty())
}

///|
test "focus stays in the pagination when the page button under it goes" {
  for start in [5, 10] {
    let f = layered_fx(w=900.0)
    let width = f.scope.signal((800.0 : Float))
    let total = f.scope.signal(10)
    let host = f.fold_host(Fixed(Stretch), () => width.get())
    let _ = f.ui.pagination(
      f.scope,
      host,
      30UL,
      "Pages",
      () => start,
      () => total.get(),
      _ => (),
    )
    let previous = @widgets.part_key(30UL, 0x50474246UL)
    let next = @widgets.part_key(30UL, 0x50474657UL)
    f.settle_layout()
    f.step_key(@engine.vk_tab)
    assert_true(f.on(page_button(start.to_uint64())))
    width.set(190.0)
    f.settle_layout()
    assert_true(f.on(if start == 10 { previous } else { next }))
    // And when there are fewer pages than the one it was on.
    width.set(800.0)
    f.settle_layout()
    f.focus_key(page_button(10UL))
    total.set(4)
    f.settle_layout()
    assert_true(f.on(page_button(4UL)))
  }
}

///|
test "pagination without pages names none at any width" {
  for w in ([50.0, 190.0, 800.0] : Array[Float]) {
    let f = layered_fx(w=900.0)
    let host = f.fold_host(Fixed(Stretch), () => w)
    let _ = f.ui.pagination(f.scope, host, 30UL, "Results", () => 1, () => 0, _ => {
      ()
    })
    f.settle_layout()
    let names = f.ax().map(r => r.label).filter(l => l.has_prefix("Page "))
    assert_eq(names, [])
  }
}
