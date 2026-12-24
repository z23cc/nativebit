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
test "a disabled number draft survives outside changes until a real focus visit ends" {
  for tab in [true, false] {
    let t = number_fixture(initial=3.0)
    let f = t.f
    t.replace("7")
    t.enabled.set(false)
    f.frame()
    t.value.set(9.0)
    let disabled = f.ax_of(t.field)
    assert_false(has(disabled.flags, ax_enabled))
    assert_eq(disabled.value, "7")
    t.enabled.set(true)
    f.frame()
    if tab {
      f.step_key(@engine.vk_tab)
    } else {
      f.click_key(51UL)
      f.frame()
    }
    assert_eq(f.ax_of(t.field).value, "7")
    assert_true(t.changes.is_empty())
    f.click(t.field)
    f.frame()
    assert_true(f.is_focused(t.field))
    f.step_key(@engine.vk_tab)
    assert_eq(t.changes, [7.0])
    assert_eq(f.ax_of(t.field).value, "7")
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

///|
test "number commits round decimal ties away from zero, round limits inward and preserve integers" {
  for
    (text, expected, shown) in [
      ("1.005", 1.01, "1.01"),
      ("-1.005", -1.01, "-1.01"),
      ("4503599627370497", 4503599627370497.0, "4503599627370497.00"),
      ("55", 5.99, "5.99"),
      ("8", 10.0, "10.00"),
    ] {
    let t = match text {
      "55" => number_fixture(precision=2, max=5.999)
      "8" => number_fixture(precision=2, min=10.0, max=2.0)
      _ => number_fixture(precision=2)
    }
    t.replace(text)
    t.f.step_key(@engine.vk_return)
    let actual = t.f.ax_of(t.field).value
    assert_eq(actual, shown)
    assert_eq(t.changes, [expected])
    assert_eq(@string.parse_double(actual), t.changes[0])
  }
}

///|
test "number steps use decimal rounding, clamp inside the shown limit and reject overflow" {
  for button in [false, true] {
    for
      (initial, step, expected) in [
        (1.0, 0.005, 1.01),
        (-1.0, 0.005, -1.01),
        (5.0, 1.0, 5.99),
        (1.0e308, 1.0e308, 1.0e308),
      ] {
      let t = if initial == 5.0 {
        number_fixture(initial~, step~, precision=2, max=5.999)
      } else {
        number_fixture(initial~, step~, precision=2)
      }
      let f = t.f
      let before = f.ax_of(t.field).value
      if button {
        f.click_key(
          if initial < 0.0 {
            part_key_of(50UL, 0x44454352UL)
          } else {
            increase_count
          },
        )
        f.frame()
      } else {
        f.step_key(@engine.vk_tab)
        f.step_key(if initial < 0.0 { @engine.vk_down } else { @engine.vk_up })
      }
      let shown = f.ax_of(t.field).value
      if initial == expected {
        assert_true(t.changes.is_empty())
        assert_eq(shown, before)
      } else {
        assert_eq(t.changes, [expected])
        assert_eq(@string.parse_double(shown), t.changes[0])
      }
    }
  }
}

///|
test "a nonfinite number stays blank and sends nothing until a finite value arrives" {
  for initial in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    let t = number_fixture(initial~, precision=2)
    let f = t.f
    assert_eq(f.ax_of(t.field).value, "")
    f.step_key(@engine.vk_tab)
    f.step_key(@engine.vk_return)
    f.step_key(@engine.vk_up)
    f.click_key(increase_count)
    f.frame()
    assert_true(t.changes.is_empty())
    assert_eq(f.ax_of(t.field).value, "")
    t.value.set(2.5)
    assert_eq(f.ax_of(t.field).value, "2.50")
  }
}

///|
test "invalid number drafts cannot step by key or button and survive blur and an outside write" {
  for text in ["-", "1e2"] {
    let t = number_fixture(initial=4.0)
    let f = t.f
    t.replace(text)
    for key in [@engine.vk_return, @engine.vk_up, @engine.vk_down] {
      f.step_key(key)
      let rec = f.ax_of(t.field)
      assert_true(has(rec.flags, ax_invalid))
      assert_eq(rec.value, text)
    }
    for button in [increase_count, part_key_of(50UL, 0x44454352UL)] {
      f.click_key(button)
      f.frame()
      let rec = f.ax_of(t.field)
      assert_true(has(rec.flags, ax_invalid))
      assert_eq(rec.value, text)
    }
    f.step_key(@engine.vk_escape)
    assert_eq(f.ax_of(t.field).value, "4")
    t.replace(text)
    f.step_key(@engine.vk_tab)
    t.value.set(10.0)
    assert_eq(f.ax_of(t.field).value, text)
    assert_true(t.changes.is_empty())
  }
}

///|
test "number composition defers an outside change until commit or cancellation" {
  for finish in ["commit", "cancel mark", "empty commit"] {
    let t = number_fixture(initial=4.0)
    let f = t.f
    let d = f.driver
    f.step_key(@engine.vk_tab)
    d.push_key(@signal.KeyInput::selector(@engine.sel_move_to_end_of_line))
    |> ignore
    let session = d.ime_session()
    assert_true(d.push_ime_marked("５", session~))
    f.frame()
    t.value.set(9.0)
    f.frame()
    assert_eq(d.ime_model().unwrap().text, "4５")
    assert_true(t.changes.is_empty())
    if finish == "commit" {
      assert_true(d.push_ime_commit("５", session~))
      f.frame()
      assert_eq(f.ax_of(t.field).value, "4５")
      f.step_key(@engine.vk_return)
      assert_eq(t.changes, [45.0])
      assert_eq(@string.parse_double(f.ax_of(t.field).value), t.changes[0])
    } else {
      if finish == "cancel mark" {
        d.push_ime_marked("", session~) |> ignore
      } else {
        d.push_ime_commit("", session~) |> ignore
      }
      f.frame()
      assert_eq(f.ax_of(t.field).value, "9")
      assert_true(t.changes.is_empty())
    }
  }
}

///|
test "a refused number commit displays the caller's own value" {
  let f = fx()
  let changes = []
  let field = f.ui.number_input(f.scope, f.root, 50UL, "Count", () => 3.0, n => {
    changes.push(n)
  })
  f.frame()
  f.step_key(@engine.vk_tab)
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::text("79")) |> ignore
  f.frame()
  f.step_key(@engine.vk_return)
  assert_eq(changes, [79.0])
  assert_eq(f.ax_of(field).value, "3")
}

///|
test "a repeating step stays stopped after cancel inside on_change, window blur or Tab" {
  for stop in ["handler", "window", "Tab"] {
    let f = fx()
    let d = f.driver
    let value = f.scope.signal(0.0)
    let changes = []
    let cancelled = Ref(false)
    f.ui.number_input(f.scope, f.root, 50UL, "Count", () => value.get(), v => {
      changes.push(v)
      value.set(v)
      if v == 2.0 && stop == "handler" {
        cancelled.val = d.cancel_drag()
      }
    })
    |> ignore
    f.ui.button(f.scope, f.root, 51UL, () => "Next", () => ()) |> ignore
    f.frame()
    f.step_key(@engine.vk_tab)
    let r = f.key_rect(increase_count)
    d.push_pointer(r.x + 4.0, r.y + 4.0, Down)
    d.set_frame_time(1000UL)
    f.frame()
    d.set_frame_time(1400UL)
    f.frame()
    assert_eq(changes, [1.0, 2.0])
    match stop {
      "handler" => assert_true(cancelled.val)
      "window" => d.push_window_focus(false)
      _ => f.step_key(@engine.vk_tab)
    }
    assert_false(d.dragging())
    d.push_pointer(r.x + 4.0, r.y + 4.0, Up)
    for now in [1460UL, 1520UL, 3000UL] {
      d.set_frame_time(now)
      f.frame()
      assert_eq(changes, [1.0, 2.0])
      assert_eq(d.work_wait_ms(now, -1), -1)
    }
  }
}

///|
test "optional number commits an empty filter separately from zero and invalid input" {
  let f = fx()
  let value : @signal.Signal[Double?] = f.scope.signal(Some(0.0))
  let changes = []
  let field = f.ui.optional_number_input(
    f.scope,
    f.root,
    50UL,
    "Amount",
    () => value.get(),
    n => {
      changes.push(n)
      value.set(n)
    },
  )
  f.ui.button(f.scope, f.root, 51UL, () => "Next", () => ()) |> ignore
  f.frame()
  assert_true(f.driver.focus_id(field.id()))
  f.frame()
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
  |> ignore
  f.frame()
  f.step_key(@engine.vk_return)
  assert_eq(changes, [None])
  assert_eq(f.ax_of(field).value, "")
  assert_false(has(f.ax_of(field).flags, ax_invalid))
  f.driver.push_key(@signal.KeyInput::text("x")) |> ignore
  f.step_key(@engine.vk_return)
  assert_true(has(f.ax_of(field).flags, ax_invalid))
  assert_eq(changes, [None])
  f.step_key(@engine.vk_escape)
  f.step_key(@engine.vk_up)
  f.step_key(@engine.vk_down)
  assert_eq(changes, [None, Some(1.0), Some(0.0)])
  f.driver.push_key(@signal.KeyInput::chord(f.driver.primary_mod(), 'a'))
  |> ignore
  f.driver.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_eq(changes, [None, Some(1.0), Some(0.0), None])
}
