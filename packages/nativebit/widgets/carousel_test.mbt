///|
test "carousel steps wrap in both directions only when requested" {
  assert_eq(@widgets.carousel_step(0, 0, 1, true), 0)
  assert_eq(@widgets.carousel_step(0, 1, -1, true), 0)
  assert_eq(@widgets.carousel_step(0, 3, -1, false), 0)
  assert_eq(@widgets.carousel_step(2, 3, 1, false), 2)
  assert_eq(@widgets.carousel_step(0, 3, -1, true), 2)
  assert_eq(@widgets.carousel_step(2, 3, 1, true), 0)
  assert_eq(@widgets.carousel_step(1, 3, -5, true), 2)
}

///|
test "carousel stays still by default and honours keyboard navigation at both ends" {
  for wrap in [true, false] {
    let f = layered_fx()
    let index = f.scope.signal(0)
    let _ = f.ui.carousel(
      f.scope,
      f.root,
      90UL,
      "Photos",
      () => 3,
      () => index.get(),
      i => index.set(i),
      (_, _, _) => (),
      wrap~,
    )
    f.at_ms(1000UL)
    f.at_ms(61000UL)
    assert_eq(index.peek(), 0)
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_right)
    assert_eq(index.peek(), 1)
    f.step_key(@engine.vk_end)
    assert_eq(index.peek(), 2)
    f.step_key(@engine.vk_right)
    assert_eq(index.peek(), if wrap { 0 } else { 2 })
    f.step_key(@engine.vk_home)
    assert_eq(index.peek(), 0)
    f.step_key(@engine.vk_left)
    assert_eq(index.peek(), if wrap { 2 } else { 0 })
  }
}

///|
test "carousel pauses for hover, focus and a hidden window and stops at the last slide" {
  let f = layered_fx()
  let index = f.scope.signal(0)
  let outside = f.ui.button(f.scope, f.root, 10UL, () => "Outside", () => ())
  let _ = f.ui.carousel(
    f.scope,
    f.root,
    90UL,
    "Photos",
    () => 3,
    () => index.get(),
    i => index.set(i),
    (_, _, _) => (),
    auto_ms=() => 1000,
  )
  f.at_ms(1000UL)
  f.at_ms(2010UL)
  assert_eq(index.peek(), 1)
  f.hover_key(90UL)
  f.at_ms(2020UL)
  f.at_ms(5020UL)
  assert_eq(index.peek(), 1)
  f.driver.push_pointer(400.0, 600.0, Move)
  let next = @widgets.part_key(90UL, 0x43524E58UL)
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(next)))
  f.at_ms(5030UL)
  f.at_ms(8030UL)
  assert_eq(index.peek(), 1)
  assert_true(f.driver.focus_id(outside.id()))
  f.at_ms(8040UL)
  f.driver.set_occluded(true)
  f.at_ms(14040UL)
  assert_eq(index.peek(), 1)
  f.driver.set_occluded(false)
  f.at_ms(14050UL)
  f.at_ms(15100UL)
  assert_eq(index.peek(), 2)
  f.at_ms(18100UL)
  assert_eq(index.peek(), 2)
}

///|
test "empty, single and disabled carousels ignore next and automatic changes" {
  for n in [0, 1, 3] {
    let f = layered_fx()
    let built : Array[Int32] = []
    let changes : Array[Int32] = []
    let _ = f.ui.carousel(
      f.scope,
      f.root,
      90UL,
      "Photos",
      () => n,
      () => 0,
      i => changes.push(i),
      (_, _, i) => built.push(i),
      wrap=true,
      auto_ms=() => 1000,
      enabled=() => n != 3,
    )
    f.at_ms(1000UL)
    f.at_ms(5000UL)
    assert_eq(built, if n == 0 { [] } else { [0] })
    let next = @widgets.part_key(90UL, 0x43524E58UL)
    assert_false(has(f.ax_by_key(next).flags, ax_enabled))
    f.click_key(next)
    f.frame()
    assert_true(changes.is_empty())
  }
}

///|
test "a carousel reserves horizontal drags and advances one slide on release" {
  let f = layered_fx()
  let index = f.scope.signal(0)
  let root = f.ui.carousel(
    f.scope,
    f.root,
    90UL,
    "Photos",
    () => 3,
    () => index.get(),
    i => index.set(i),
    (_, _, _) => (),
  )
  f.at_ms(1000UL)
  let r = f.driver.scene().abs_rect(root.id()).unwrap()
  let x = r.x + r.w / 2
  let y = r.y + 40
  assert_eq(f.driver.touch_axes(x, y), 1)
  f.drag((x, y), (x - 32, y))
  assert_eq(index.peek(), 1)
  f.drag((x, y), (x - 2, y + 45))
  assert_eq(index.peek(), 1)
}

///|
test "multi-slide carousel announces range, steps by one or page and keeps mounted slides reachable by keyboard" {
  let f = layered_fx()
  let index = f.scope.signal(2)
  let pressed = []
  let root = f.ui.carousel(
    f.scope,
    f.root,
    95UL,
    "Cards",
    () => 9,
    () => index.get(),
    i => index.set(i),
    (s, slide, i) => {
      f.ui.button(s, slide, 200UL + i.to_uint64(), () => "Card \{i + 1}", () => {
        pressed.push(i)
      })
      |> ignore
    },
    visible=3,
    peek=24.0,
  )
  f.frame()
  assert_eq(f.ax_of(root).value, "3 to 5 of 9")
  // All three visible slides and both peeking neighbours are mounted.
  assert_true(f.key_rect(202UL).w > 50.0)
  assert_true(f.key_rect(203UL).w > 50.0)
  assert_true(f.key_rect(204UL).w > 50.0)
  // Keyboard Tab reaches the peeking neighbour and all three visible slides.
  f.step_key(@engine.vk_tab)
  assert_true(f.on(201UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(202UL))
  f.step_key(@engine.vk_return)
  assert_eq(pressed, [2])
  // Right arrow steps by 1 when by_page is false.
  f.step_key(@engine.vk_right)
  assert_eq(index.peek(), 3)
  assert_eq(f.ax_of(root).value, "4 to 6 of 9")
  // End jumps to the last valid start (9 - 3 = 6 -> "7 to 9 of 9").
  f.step_key(@engine.vk_end)
  assert_eq(index.peek(), 6)
  assert_eq(f.ax_of(root).value, "7 to 9 of 9")
  // Home jumps back to 0 ("1 to 3 of 9").
  f.step_key(@engine.vk_home)
  assert_eq(index.peek(), 0)
  assert_eq(f.ax_of(root).value, "1 to 3 of 9")
}

///|
test "carousel with by_page steps by the visible count and handles hostile visible/peek values" {
  let f = layered_fx()
  let index = f.scope.signal(0)
  let root = f.ui.carousel(
    f.scope,
    f.root,
    96UL,
    "Pages",
    () => 9,
    () => index.get(),
    i => index.set(i),
    (s, slide, i) => {
      f.ui.button(s, slide, 300UL + i.to_uint64(), () => "S\{i}", () => ())
      |> ignore
    },
    visible=3,
    by_page=true,
    peek=0.0 / 0.0,
  )
  f.frame()
  assert_eq(f.ax_of(root).value, "1 to 3 of 9")
  // Tab through all three mounted slides' buttons.
  f.step_key(@engine.vk_tab)
  assert_true(f.on(300UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(301UL))
  f.step_key(@engine.vk_tab)
  assert_true(f.on(302UL))
  // Right arrow advances by a full page (3).
  f.step_key(@engine.vk_right)
  assert_eq(index.peek(), 3)
  assert_eq(f.ax_of(root).value, "4 to 6 of 9")
  f.step_key(@engine.vk_right)
  assert_eq(index.peek(), 6)
  assert_eq(f.ax_of(root).value, "7 to 9 of 9")
  f.step_key(@engine.vk_left)
  assert_eq(index.peek(), 3)
}
