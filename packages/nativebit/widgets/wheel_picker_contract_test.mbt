///|
test "a wrapping wheel skips disabled rows spanning the seam in both directions" {
  let w = wheel_fx(count=10, value=7, wrap=true, disabled=i => i < 2 || i > 7)
  w.f.step_key(@engine.vk_tab)
  for
    code in [
      @engine.vk_down, @engine.vk_up, @engine.vk_page_up, @engine.vk_page_down,
    ] {
    w.f.press(code) |> ignore
    w.rest()
  }
  assert_eq(w.told, [2, 7, 2, 7])
  assert_eq(w.middle(), "r7")
}

///|
test "a wheel with no enabled row keeps the caller's row after scrolling and keys" {
  let w = wheel_fx(wrap=true, disabled=_ => true)
  w.f.step_key(@engine.vk_tab)
  for
    code in [
      @engine.vk_down, @engine.vk_page_up, @engine.vk_home, @engine.vk_end,
    ] {
    w.f.press(code) |> ignore
  }
  w.wheel(120.0)
  w.rest()
  assert_eq(w.middle(), "r3")
  assert_eq(w.told, [])
  let rows = w.f.ax().filter(r => r.label.has_prefix("r"))
  assert_true(rows.length() > 0)
  for row in rows {
    assert_false(has_any(row.flags, ax_press | ax_enabled))
    w.f.driver.push_ax_action_packed(1, row.packed) |> ignore
  }
  assert_eq(w.told, [])
}

///|
test "an empty wheel repopulated at its old size restores the caller's row" {
  let w = wheel_fx(count=8, value=5)
  w.count.set(0)
  w.rest()
  assert_false(w.f.ax().iter().any(r => r.label.has_prefix("r")))
  w.count.set(8)
  w.rest()
  assert_eq(w.middle(), "r5")
  assert_eq(w.told, [])
}

///|
test "a wrapping wheel shrinks to one row and then accepts a new value" {
  let w = wheel_fx(count=7, value=5, wrap=true)
  w.count.set(1)
  w.rest()
  assert_eq(w.middle(), "r0")
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_down) |> ignore
  w.wheel(40.0)
  w.rest()
  assert_eq(w.told, [0])
  w.count.set(12)
  w.value.set(8)
  w.rest()
  assert_eq(w.middle(), "r8")
  assert_eq(w.told, [0])
}

///|
test "the caller can redirect a wheel during its glide" {
  let w = wheel_fx(count=40, value=2)
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_end) |> ignore
  w.step(16UL)
  w.step(32UL)
  assert_eq(w.told, [39])
  w.value.set(11)
  w.rest()
  assert_eq(w.middle(), "r11")
  assert_eq(w.told, [39])
}

///|
test "disabling the picker during a drag returns to its value without reporting" {
  let f = fx()
  let enabled = f.scope.signal(true)
  let told : Array[Int32] = []
  f.ui.wheel_picker(
    f.scope,
    f.root,
    50UL,
    "Time",
    [
      @widgets.WheelColumn::new("Hour", () => 12, i => "r\{i}", () => 3, i => {
        told.push(i)
      }),
    ],
    enabled=() => enabled.get(),
  )
  |> ignore
  f.settle_layout()
  let r = f.key_rect(wheel_key(0))
  let (x, y) = (r.x + 8.0, r.y + r.h / 2.0)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x, y - 52.0, Move)
  f.at_ms(1000UL)
  enabled.set(false)
  f.at_ms(1016UL)
  f.driver.push_pointer(x, y - 52.0, Up)
  for i in 0..<40 {
    f.at_ms(1032UL + 16UL * i.to_uint64())
  }
  assert_eq(told, [])
  let rows = f.ax().filter(r => r.role == ax_option)
  assert_eq(rows.filter(r => has(r.flags, ax_selected)).map(r => r.label), [
    "r3",
  ])
  for row in rows {
    assert_false(has_any(row.flags, ax_press | ax_enabled))
    f.driver.push_ax_action_packed(1, row.packed) |> ignore
  }
  assert_eq(told, [])
  assert_false(f.driver.needs_frame())
}

///|
test "two two-column pickers fit in 340 points and retain the original columns" {
  let f = fx(w=340.0)
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let col = @widgets.WheelColumn::new(
    "Minute",
    () => 8,
    i => "m\{i}",
    () => 0,
    _ => (),
  )
  let columns = [col, col]
  for key in [50UL, 51UL] {
    f.ui.wheel_picker(f.scope, line, key, "Time", columns) |> ignore
  }
  columns.clear()
  f.settle_layout()
  assert_eq(f.scene().duplicate_key_count(), 0)
  assert_eq(f.ax().filter(r => r.label == "Minute").length(), 4)
  let first = f.key_rect(50UL)
  let second = f.key_rect(51UL)
  assert_true(first.x + first.w <= second.x && second.x + second.w <= 340.0)
}

///|
test "unmounting a wheel during a drag cancels its pending selection" {
  let f = fx()
  let sc = f.scope.child()
  let told : Array[Int32] = []
  f.ui.wheel_picker(sc, f.root, 50UL, "Time", [
    @widgets.WheelColumn::new("Hour", () => 12, i => "r\{i}", () => 3, i => {
      told.push(i)
    }),
  ])
  |> ignore
  f.settle_layout()
  let r = f.key_rect(wheel_key(0))
  let (x, y) = (r.x + 8.0, r.y + r.h / 2.0)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x, y - 52.0, Move)
  f.at_ms(1000UL)
  sc.dispose()
  f.driver.push_pointer(x, y - 52.0, Up)
  f.at_ms(2000UL)
  f.settle_layout()
  assert_eq(told, [])
  assert_true(f.driver.work_wait_ms(2000UL, -1) < 0)
}
