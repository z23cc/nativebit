///|
priv struct NumberFixture {
  f : Fx
  scope : @signal.Scope
  field : @signal.NodeHandle
  value : @signal.Signal[Double]
  changes : Array[Double]
  enabled : @signal.Signal[Bool]
}

///|
fn number_fixture(
  initial~ : Double = 0.0,
  step~ : Double = 1.0,
  precision? : Int32,
  min? : Double,
  max? : Double,
) -> NumberFixture raise {
  let f = fx()
  let scope = f.scope.child()
  let value = f.scope.signal(initial)
  let enabled = f.scope.signal(true)
  let changes = []
  let field = f.ui.number_input(
    scope,
    f.root,
    50UL,
    "Count",
    () => value.get(),
    n => {
      changes.push(n)
      value.set(n)
    },
    min?,
    max?,
    step~,
    precision?,
    enabled=() => enabled.get(),
  )
  f.ui.button(f.scope, f.root, 51UL, () => "Next", () => ()) |> ignore
  f.frame()
  { f, scope, field, value, changes, enabled, }
}

///|
fn NumberFixture::replace(self : NumberFixture, text : String) -> Unit raise {
  let f = self.f
  assert_true(f.driver.focus_id(self.field.id()))
  f.frame()
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::text(text)) |> ignore
  f.frame()
  assert_eq(f.ax_of(self.field).value, text)
}

///|
test "disabling a number input drops what was typed" {
  for frames in [0, 1] {
    let t = number_fixture(initial=3.0)
    t.replace("7")
    t.enabled.set(false)
    for _ in 0..<frames {
      t.f.frame()
    }
    t.f.click_key(51UL)
    t.f.frame()
    assert_true(t.changes.is_empty())
    assert_eq(t.f.ax_of(t.field).value, "3")
  }
}

///|
test "number input displays decimal sums and steps without accumulated error" {
  let t = number_fixture(initial=0.1 + 0.2, step=0.1)
  let f = t.f
  assert_eq(f.ax_of(t.field).value, "0.3")
  t.value.set(0.0)
  f.step_key(@engine.vk_tab)
  for _ in 0..<10 {
    f.step_key(@engine.vk_up)
  }
  assert_eq(t.changes.length(), 10)
  assert_eq(t.changes[2], 0.3)
  assert_eq(t.value.get(), 1.0)
  assert_eq(f.ax_of(t.field).value, "1")
  let fixed = number_fixture(initial=0.2, precision=2)
  assert_eq(fixed.f.ax_of(fixed.field).value, "0.20")
}

///|
test "number input commits on Return and blur, clamps and formats, and accepts full-width digits" {
  let t = number_fixture(min=0.0, max=10.0, precision=2)
  let f = t.f
  t.replace("12.45")
  assert_true(t.changes.is_empty())
  f.step_key(@engine.vk_return)
  assert_eq(f.ax_of(t.field).value, "10.00")
  t.replace("-1")
  assert_eq(t.changes, [10.0])
  f.step_key(@engine.vk_tab)
  assert_true(f.on(51UL))
  assert_eq(f.ax_of(t.field).value, "0.00")
  t.replace("０３.２５")
  f.step_key(@engine.vk_return)
  assert_eq(f.ax_of(t.field).value, "3.25")
  assert_eq(t.changes, [10.0, 0.0, 3.25])
}

///|
test "number input marks invalid text and restores the current outside value on Escape" {
  let t = number_fixture(initial=2.0)
  let f = t.f
  for text in ["oops", "1,5"] {
    t.replace(text)
    f.step_key(@engine.vk_return)
    let rec = f.ax_of(t.field)
    assert_true(has(rec.flags, ax_invalid))
    assert_eq(rec.value, text)
    assert_true(f.ax().any(r => r.label == "Enter a number"))
    f.step_key(@engine.vk_escape)
    assert_false(has(f.ax_of(t.field).flags, ax_invalid))
    assert_eq(f.ax_of(t.field).value, "2")
  }
  t.replace("14")
  t.value.set(9.0)
  assert_eq(f.ax_of(t.field).value, "14")
  f.step_key(@engine.vk_escape)
  assert_eq(f.ax_of(t.field).value, "9")
  t.value.set(8.0)
  assert_eq(f.ax_of(t.field).value, "8")
  assert_true(t.changes.is_empty())
}

///|
test "number keys start at typed text and reserve Home and End for clean, bounded values" {
  let t = number_fixture(step=0.5, min=1.0, max=20.0, initial=3.0)
  let f = t.f
  t.replace("10.25")
  f.step_key(@engine.vk_home)
  f.step_key(@engine.vk_end)
  assert_true(t.changes.is_empty())
  for
    (code, selector) in [
      (@engine.vk_up, @engine.sel_move_up),
      (@engine.vk_down, @engine.sel_move_down),
    ] {
    f.driver.push_key({
      ..@signal.KeyInput::selector(selector),
      key_code: code,
    })
    |> ignore
    f.frame()
  }
  assert_eq(t.changes, [10.75, 10.25])
  f.press(@engine.vk_up, mods=@engine.mod_shift) |> ignore
  f.frame()
  assert_eq(t.value.get(), 15.25)
  f.step_key(@engine.vk_home)
  assert_eq(t.value.get(), 1.0)
  f.step_key(@engine.vk_end)
  assert_eq(t.value.get(), 20.0)
  let one = number_fixture(min=0.0, initial=3.0)
  one.f.step_key(@engine.vk_tab)
  one.f.step_key(@engine.vk_home)
  one.f.step_key(@engine.vk_end)
  assert_true(one.changes.is_empty())
}

///|
let increase_count : UInt64 = part_key_of(50UL, 0x494E4352UL)

///|
fn NumberFixture::tick(self : NumberFixture, now : UInt64) -> Unit raise {
  self.f.driver.set_frame_time(now)
  self.f.frame()
}

///|
test "number step fires on Down only, AX Press fires once, and the released window sleeps" {
  let t = number_fixture()
  let f = t.f
  let r = f.key_rect(increase_count)
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  assert_eq(t.changes, [1.0])
  t.tick(1000UL)
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  t.tick(1100UL)
  assert_eq(t.changes, [1.0])
  assert_false(f.driver.needs_frame())
  assert_eq(f.driver.work_wait_ms(1100UL, -1), -1)
  let button = f.ax_by_key(increase_count)
  assert_true(has(button.flags, ax_press))
  assert_true(f.driver.push_ax_action_packed(1, button.packed))
  t.tick(2000UL)
  assert_eq(t.changes, [1.0, 2.0])
  assert_eq(f.driver.work_wait_ms(2000UL, -1), -1)
}

///|
test "number hold waits 400 ms, repeats every 60 ms, pauses outside and resumes inside" {
  let t = number_fixture()
  let d = t.f.driver
  let r = t.f.key_rect(increase_count)
  let x = r.x + 4.0
  let y = r.y + 4.0
  d.push_pointer(x, y, Down)
  t.tick(1000UL)
  t.tick(1399UL)
  assert_eq(t.value.get(), 1.0)
  t.tick(1400UL)
  assert_eq(t.value.get(), 2.0)
  t.tick(1459UL)
  assert_eq(t.value.get(), 2.0)
  t.tick(1460UL)
  assert_eq(t.value.get(), 3.0)
  d.push_pointer(x, y + 100.0, Move)
  t.tick(1470UL)
  t.tick(3000UL)
  assert_eq(t.value.get(), 3.0)
  d.push_pointer(x, y, Move)
  t.tick(3010UL)
  t.tick(3070UL)
  assert_eq(t.value.get(), 4.0)
  d.push_pointer(x, y, Up)
  t.tick(4000UL)
  assert_eq(t.changes, [1.0, 2.0, 3.0, 4.0])
  assert_false(d.needs_frame())
  assert_eq(d.work_wait_ms(4000UL, -1), -1)
}

///|
test "number hold stops on Cancel, disable, limit and scope disposal" {
  for action in ["Cancel", "Disable", "Limit", "Dispose"] {
    let t = number_fixture(max=if action == "Limit" { 2.0 } else { 20.0 })
    let f = t.f
    let r = f.key_rect(increase_count)
    f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
    t.tick(1000UL)
    t.tick(1400UL)
    assert_eq(t.changes, [1.0, 2.0])
    match action {
      "Cancel" => f.driver.push_pointer(r.x, r.y, Cancel)
      "Disable" => t.enabled.set(false)
      "Dispose" => t.scope.dispose()
      _ => assert_false(has(f.ax_by_key(increase_count).flags, ax_enabled))
    }
    t.tick(1410UL)
    t.tick(1460UL)
    t.tick(2000UL)
    assert_eq(t.changes, [1.0, 2.0])
    assert_eq(f.driver.work_wait_ms(2000UL, -1), -1)
  }
}
