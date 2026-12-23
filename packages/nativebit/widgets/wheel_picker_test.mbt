///|
priv struct WheelFx {
  f : Fx
  value : @signal.Signal[Int32]
  count : @signal.Signal[Int32]
  told : Array[Int32]
  mut ms : UInt64
}

///|
fn wheel_key(column : Int32) -> UInt64 {
  @widgets.part_key(@widgets.part_key(50UL, 0x5748434CUL), column.to_uint64())
}

///|
fn wheel_list(column : Int32) -> UInt64 {
  @widgets.part_key(wheel_key(column), 0x4C495354UL)
}

///|
/// One column of `count` rows named "r0", "r1"; `takes` says which changes the caller accepts.
fn wheel_fx(
  count~ : Int32 = 12,
  value~ : Int32 = 3,
  wrap~ : Bool = false,
  disabled~ : (Int32) -> Bool = _ => false,
  takes~ : (Int32) -> Bool = _ => true,
  enabled~ : () -> Bool = () => true,
) -> WheelFx raise {
  let f = fx()
  let value = f.scope.signal(value)
  let count = f.scope.signal(count)
  let told : Array[Int32] = []
  f.ui.wheel_picker(
    f.scope,
    f.root,
    50UL,
    "Time",
    [
      @widgets.WheelColumn::new(
        "Hour",
        () => count.get(),
        i => "r\{i}",
        () => value.get(),
        i => {
          told.push(i)
          if takes(i) {
            value.set(i)
          }
        },
        wrap~,
        disabled~,
      ),
      @widgets.WheelColumn::new("Half", () => 2, i => "h\{i}", () => 0, _ => ()),
    ],
    enabled~,
  )
  |> ignore
  let w = { f, value, count, told, ms: 1000UL, }
  w.rest()
  w
}

///|
fn WheelFx::step(self : WheelFx, ms : UInt64) -> Unit raise {
  self.ms += ms
  self.f.driver.set_frame_time_ns(self.ms * 1_000_000UL)
  self.f.frame()
}

///|
/// Steps only as long as the window asks for it.
fn WheelFx::rest(self : WheelFx) -> Unit raise {
  self.step(16UL)
  for _ in 0..<600 {
    if !self.f.driver.needs_frame() &&
      self.f.driver.work_wait_ms(self.ms, -1) < 0 {
      return
    }
    self.step(16UL)
  }
  fail("the wheel never came to rest")
}

///|
/// The label in the middle, which must sit there exactly.
fn WheelFx::middle(self : WheelFx, column~ : Int32 = 0) -> String raise {
  let key = wheel_list(column)
  let view = self.f.key_rect(key)
  let mid = view.y + view.h / 2.0
  let scene = self.f.scene()
  for row in scene.children_ids(scene.find_unique_by_key(key)) {
    let r = scene.abs_rect(row).unwrap()
    if (r.y + r.h / 2.0 - mid).abs() < 0.6 {
      let line = scene.children_ids(row)[0]
      return scene.text_of(scene.children_ids(line)[0]).unwrap().0
    }
  }
  fail("no row is in the middle")
}

///|
fn WheelFx::wheel(self : WheelFx, dy : Float, precise~ : Bool = false) -> Unit {
  let r = self.f.key_rect(wheel_key(0))
  self.f.driver.push_scroll(
    r.x + 5.0,
    r.y + 5.0,
    0.0,
    dy,
    now_ns=self.ms * 1_000_000UL,
    precise~,
  )
  |> ignore
}

///|
test "a wheel shows its value in the middle, at both ends too, and tells nothing by itself" {
  for start in [0, 3, 11] {
    let w = wheel_fx(value=start)
    assert_eq(w.middle(), "r\{start}")
    assert_true(w.told.is_empty())
  }
  let w = wheel_fx()
  w.value.set(9)
  w.rest()
  assert_eq(w.middle(), "r9")
  assert_true(w.told.is_empty())
  assert_eq(w.f.scene().duplicate_key_count(), 0)
}

///|
test "a fling comes to rest on a row and reports it once" {
  for dy in ([13.0, 41.0, 300.0, -37.0] : Array[Float]) {
    let w = wheel_fx(value=5, count=40)
    w.wheel(dy)
    w.rest()
    assert_eq(w.told.length(), 1)
    assert_eq(w.middle(), "r\{w.told[0]}")
    assert_eq(w.value.peek(), w.told[0])
  }
}

///|
test "a wheel that did not get past half a row goes back and tells nothing" {
  let w = wheel_fx(value=5)
  w.wheel(4.0, precise=true)
  w.rest()
  assert_eq(w.middle(), "r5")
  assert_true(w.told.is_empty())
}

///|
test "disabled rows never come to rest and the keyboard passes them" {
  let w = wheel_fx(count=8, value=2, disabled=i => {
    i == 0 || i == 3 || i == 4 || i == 7
  })
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_down) |> ignore
  w.rest()
  assert_eq(w.told, [5])
  assert_eq(w.middle(), "r5")
  w.f.press(@engine.vk_end) |> ignore
  w.rest()
  assert_eq(w.middle(), "r6")
  w.f.press(@engine.vk_down) |> ignore
  w.rest()
  assert_eq(w.middle(), "r6")
  w.f.press(@engine.vk_home) |> ignore
  w.rest()
  assert_eq(w.middle(), "r1")
  w.f.press(@engine.vk_page_down) |> ignore
  w.rest()
  assert_eq(w.middle(), "r6")
  assert_eq(w.told, [5, 6, 1, 6])
  // The wheel itself stops beside them.
  let w = wheel_fx(count=8, value=2, disabled=i => i == 3 || i == 4)
  let row = w.f.ui.metrics.peek().row_h_pt
  w.wheel(Float::from_double(row * 1.2), precise=true)
  w.rest()
  assert_eq(w.told, [])
  assert_eq(w.middle(), "r2")
}

///|
test "a wheel that wraps goes on past both ends and stays in the middle turn" {
  let w = wheel_fx(value=11, wrap=true)
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_down) |> ignore
  w.rest()
  assert_eq(w.middle(), "r0")
  w.f.press(@engine.vk_up) |> ignore
  w.f.press(@engine.vk_up) |> ignore
  w.rest()
  assert_eq(w.middle(), "r10")
  assert_eq(w.told, [0, 11, 10])
  let home = w.f
    .scene()
    .scroll_offset_d(w.f.scene().find_unique_by_key(wheel_list(0)))
  for _ in 0..<12 {
    w.f.press(@engine.vk_down) |> ignore
    w.rest()
  }
  assert_eq(w.middle(), "r10")
  assert_eq(
    w.f.scene().scroll_offset_d(w.f.scene().find_unique_by_key(wheel_list(0))),
    home,
  )
}

///|
test "held keys do not wait for the wheel" {
  let w = wheel_fx(count=40, value=0)
  w.f.step_key(@engine.vk_tab)
  for _ in 0..<10 {
    w.f.press(@engine.vk_down) |> ignore
    w.step(16UL)
  }
  w.rest()
  assert_eq(w.middle(), "r10")
  assert_eq(w.told.length(), 10)
}

///|
test "a caller that refuses gets its value back in the middle" {
  let w = wheel_fx(value=5, takes=_ => false)
  let row = Float::from_double(w.f.ui.metrics.peek().row_h_pt)
  w.wheel(row * 2.0, precise=true)
  w.rest()
  assert_eq(w.told, [7])
  assert_eq(w.middle(), "r5")
  w.f.step_key(@engine.vk_tab)
  w.f.press(@engine.vk_down) |> ignore
  w.rest()
  assert_eq(w.told, [7, 6])
  assert_eq(w.middle(), "r5")
}

///|
test "a list that gets shorter reports its new last row" {
  let w = wheel_fx(count=31, value=30)
  w.count.set(28)
  w.rest()
  assert_eq(w.middle(), "r27")
  assert_eq(w.told, [27])
  w.count.set(0)
  w.rest()
  w.count.set(3)
  w.rest()
  assert_eq(w.middle(), "r2")
}

///|
test "a drag turns the wheel by the pointer and a press on a row goes to it" {
  let w = wheel_fx(value=5)
  let r = w.f.key_rect(wheel_key(0))
  let row = Float::from_double(w.f.ui.metrics.peek().row_h_pt)
  let (x, y) = (r.x + 10.0, r.y + r.h / 2.0)
  w.f.driver.push_pointer(x, y, Down)
  w.step(16UL)
  w.f.driver.push_pointer(x, y - row * 1.7, Move)
  w.step(16UL)
  w.step(500UL)
  assert_true(w.told.is_empty())
  w.f.driver.push_pointer(x, y - row * 1.7, Up)
  w.rest()
  assert_eq(w.told, [7])
  assert_eq(w.middle(), "r7")
  // The row above the middle one.
  w.f.driver.push_pointer(x, y - row, Down)
  w.f.driver.push_pointer(x, y - row, Up)
  w.rest()
  assert_eq(w.told, [7, 6])
  assert_eq(w.middle(), "r6")
}

///|
test "AX reads each wheel as a list box with one selected option" {
  let w = wheel_fx(value=4)
  let all = w.f.ax()
  let boxes = all.filter(r => r.label == "Hour" || r.label == "Half")
  assert_eq(boxes.map(r => r.label), ["Hour", "Half"])
  let chosen = all.filter(r => r.flags.has_bit(ax_selected)).map(r => r.label)
  assert_eq(chosen, ["r4", "h0"])
  let next = all.iter().find_first(r => r.label == "r5").unwrap()
  assert_true(w.f.driver.push_ax_action_packed(1, next.packed))
  w.rest()
  assert_eq(w.told, [5])
  assert_eq(w.middle(), "r5")
}

///|
test "Left and Right move between the wheels and a disabled picker does not move" {
  let w = wheel_fx()
  w.f.step_key(@engine.vk_tab)
  assert_true(w.f.on(wheel_key(0)))
  w.f.step_key(@engine.vk_right)
  assert_true(w.f.on(wheel_key(1)))
  w.f.step_key(@engine.vk_left)
  assert_true(w.f.on(wheel_key(0)))
  let w = wheel_fx(enabled=() => false)
  w.f.step_key(@engine.vk_tab)
  assert_false(w.f.focused().is_present())
  w.wheel(60.0)
  w.rest()
  assert_eq(w.middle(), "r3")
  assert_true(w.told.is_empty())
}
