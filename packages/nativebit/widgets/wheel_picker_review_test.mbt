///|
/// Drags the first wheel by one row and lets go. It has not reported yet.
fn WheelFx::drag_row(self : WheelFx) -> Unit raise {
  let row = Float::from_double(self.f.ui.metrics.peek().row_h_pt)
  let r = self.f.key_rect(wheel_key(0))
  let (x, y) = (r.x + 4.0, r.y + r.h / 2.0)
  self.f.driver.push_pointer(x, y, Down)
  self.f.driver.push_pointer(x, y - row, Move)
  self.step(16UL)
  self.f.driver.push_pointer(x, y - row, Up)
  self.step(16UL)
  assert_eq(self.told, [])
}

///|
/// A touch of the trackpad over the second wheel.
fn WheelFx::nudge_other(self : WheelFx) -> Unit {
  let r = self.f.key_rect(wheel_key(1))
  self.f.driver.push_scroll(
    r.x + 5.0,
    r.y + 5.0,
    0.0,
    1.0,
    now_ns=self.ms * 1_000_000UL,
    precise=true,
  )
  |> ignore
}

///|
test "a scroll over one wheel leaves the turn of another alone" {
  let w = wheel_fx(count=40, value=1)
  w.value.set(30)
  for _ in 0..<5 {
    w.step(16UL)
  }
  w.nudge_other()
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r30")
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_end) |> ignore
  for _ in 0..<5 {
    w.step(16UL)
  }
  w.nudge_other()
  w.rest()
  assert_eq(w.told, [39])
  assert_eq(w.middle(), "r39")
}

///|
test "a wheel that was moved by nobody goes back to its value and tells nothing" {
  let w = wheel_fx(count=40, value=5)
  let row_h = w.f.ui.metrics.peek().row_h_pt
  let scene = w.f.scene()
  let list = scene.find_unique_by_key(wheel_list(0))
  scene.apply_scroll_request(list, 0.0, row_h * 20.4) |> ignore
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r5")
}

///|
test "a person who turns the wheel while the model does has the last word" {
  let w = wheel_fx(count=40, value=1)
  w.value.set(30)
  for _ in 0..<5 {
    w.step(16UL)
  }
  w.wheel(1.0, precise=true)
  w.rest()
  assert_eq(w.told.length(), 1)
  assert_eq(w.middle(), "r\{w.told[0]}")
  assert_eq(w.value.peek(), w.told[0])
}

///|
test "a list that gets shorter reports an enabled row, or nothing" {
  let w = wheel_fx(count=31, value=30, disabled=i => i == 27)
  w.count.set(28)
  w.rest()
  assert_eq(w.told, [26])
  assert_eq(w.middle(), "r26")
  let w = wheel_fx(count=31, value=30, disabled=_ => true)
  w.count.set(28)
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r27")
}

///|
test "a row that is disabled before it is reported is not reported" {
  let blocked = Ref(false)
  let w = wheel_fx(count=40, value=1, disabled=i => blocked.val && i == 2)
  w.drag_row()
  blocked.val = true
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r1")
}

///|
test "a newer value or a shorter list outranks a report that waits" {
  let w = wheel_fx(count=40, value=1)
  w.drag_row()
  w.value.set(30)
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r30")
  let w = wheel_fx(count=40, value=25)
  w.drag_row()
  w.count.set(5)
  w.rest()
  assert_eq(w.told, [4])
}

///|
test "losing the window's focus lets a turned wheel come to rest" {
  let w = wheel_fx()
  let r = w.f.key_rect(wheel_key(0))
  let row = Float::from_double(w.f.ui.metrics.peek().row_h_pt)
  w.f.driver.push_scroll(
    r.x + 5.0,
    r.y + 5.0,
    0.0,
    row * 1.7,
    now_ns=w.ms * 1_000_000UL,
    precise=true,
    phase=Began,
  )
  |> ignore
  w.step(16UL)
  w.f.driver.push_window_focus(false)
  w.rest()
  assert_eq(w.told, [5])
  assert_eq(w.middle(), "r5")
}

///|
test "AX may focus a wheel, but not one that is disabled" {
  for enabled in [true, false] {
    let w = wheel_fx(enabled=() => enabled)
    let wheels = w.f.ax().filter(r => r.role == 19U)
    assert_eq(wheels.length(), 2)
    w.f.driver.push_ax_action_packed(2, wheels[1].packed) |> ignore
    w.f.settle_layout()
    assert_eq(w.f.on(wheel_key(1)), enabled)
  }
}
