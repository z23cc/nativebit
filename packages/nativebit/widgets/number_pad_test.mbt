///|
/// The key at `at`, counted from the 1: 9 is left of the zero, 10 the zero and 11 delete.
fn pad_key_at(at : Int32) -> UInt64 {
  @widgets.part_key(@widgets.part_key(30UL, 0x5041444BUL), at.to_uint64())
}

///|
fn pad_fx(
  spec~ : @widgets.NumberPadSpec = @widgets.NumberPadSpec::new(),
  initial~ : String = "",
  enabled~ : () -> Bool = () => true,
  on_submit? : () -> Unit,
) -> (Fx, @signal.Signal[String]) raise {
  let f = fx()
  let text = f.scope.signal(initial)
  f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "Amount",
    () => text.get(),
    next => {
      assert_not_same(next, text.peek())
      text.set(next)
    },
    spec~,
    on_submit?,
    enabled~,
  )
  |> ignore
  f.frame()
  (f, text)
}

///|
test "a secret pad leaves no trace of which key was pressed" {
  for secret in [false, true] {
    let f = fx()
    let text = f.scope.signal("")
    f.ui.number_pad(
      f.scope,
      f.root,
      30UL,
      "PIN",
      () => text.get(),
      next => text.set(next),
      secret~,
    )
    |> ignore
    f.frame()
    let trace = @signal.InputTrace::new(f.driver)
    assert_true(trace.attach())
    f.click_key(pad_key_at(0))
    f.click_key(pad_key_at(4))
    f.type_char('7')
    let events = trace.events()
    assert_eq(text.peek(), "157")
    assert_eq(events.map(e => e.kind), [
      PointerDown,
      PointerUp,
      PointerDown,
      PointerUp,
      Key,
    ])
    for e in events {
      assert_eq((e.target is None, e.key is None), (secret, secret))
    }
    trace.detach()
  }
}

///|
fn assert_not_same(a : String, b : String) -> Unit {
  if a == b {
    abort("on_change got the text it already had")
  }
}

///|
fn Fx::type_char(self : Fx, c : Char) -> Unit {
  self.driver.push_key(@signal.KeyInput::chord(0U, c)) |> ignore
}

///|
test "a spec types digits and numbers by their own rules" {
  let digits = @widgets.NumberPadSpec::new(max_length=4)
  assert_eq(digits.type_text("", "0012345"), "0012")
  assert_eq(digits.type_text("12", "."), "12.")
  let number = @widgets.NumberPadSpec::new(decimals=2, max_length=7)
  assert_eq(number.type_text("", "007"), "7")
  assert_eq(number.type_text("", "."), "0.")
  assert_eq(number.type_text("-", "."), "-0.")
  assert_eq(number.type_text("0", "0"), "0")
  assert_eq(number.type_text("0.", "056"), "0.05")
  assert_eq(number.type_text("1.5", ".7"), "1.57")
  assert_eq(number.type_text("12345", ".67"), "12345.6")
  let comma = @widgets.NumberPadSpec::new(decimals=1, separator=',')
  assert_eq(comma.type_text("3", ",25"), "3,2")
}

///|
test "keys, keyboard and the delete key edit the caller's text" {
  let (f, text) = pad_fx(spec=@widgets.NumberPadSpec::new(decimals=2))
  f.click_key(pad_key_at(0))
  f.click_key(pad_key_at(4))
  f.click_key(pad_key_at(9))
  f.click_key(pad_key_at(10))
  assert_eq(text.peek(), "15.0")
  f.frame()
  f.type_char('8')
  f.type_char('3')
  f.type_char(',')
  assert_eq(text.peek(), "15.08")
  f.press(@engine.vk_backspace) |> ignore
  f.click_key(pad_key_at(11))
  assert_eq(text.peek(), "15.")
  f.press(@engine.vk_backspace, mods=f.driver.primary_mod()) |> ignore
  assert_eq(text.peek(), "")
  f.press(@engine.vk_backspace) |> ignore
  assert_eq(text.peek(), "")
}

///|
test "the pad is one Tab stop with arrows in both directions" {
  let (f, text) = pad_fx()
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(pad_key_at(0)))
  f.step_key(@engine.vk_down)
  assert_true(f.on(pad_key_at(3)))
  f.step_key(@engine.vk_right)
  assert_true(f.on(pad_key_at(4)))
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_down)
  assert_true(f.on(pad_key_at(10)))
  f.step_key(@engine.vk_down)
  assert_true(f.on(pad_key_at(10)))
  // Nothing stands beside the zero here.
  f.step_key(@engine.vk_left)
  assert_true(f.on(pad_key_at(8)))
  f.step_key(@engine.vk_space)
  f.step_key(@engine.vk_return)
  assert_eq(text.peek(), "99")
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(after))
}

///|
test "holding delete clears once, and its release deletes nothing more" {
  let (f, text) = pad_fx(initial="1234")
  let r = f.key_rect(pad_key_at(11))
  let (x, y) = (r.x + 5.0, r.y + 5.0)
  f.at_ms(1000UL)
  f.driver.push_pointer(x, y, Down)
  f.at_ms(1010UL)
  f.at_ms(1400UL)
  assert_eq(text.peek(), "1234")
  f.at_ms(1520UL)
  assert_eq(text.peek(), "")
  text.set("56")
  f.driver.push_pointer(x, y, Up)
  f.at_ms(1530UL)
  assert_eq(text.peek(), "56")
  // A short press after it deletes one again, and one that leaves the key none.
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x, y, Up)
  assert_eq(text.peek(), "5")
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(5.0, 5.0, Move)
  f.at_ms(1540UL)
  f.at_ms(3000UL)
  f.driver.push_pointer(5.0, 5.0, Up)
  f.at_ms(3010UL)
  f.at_ms(9000UL)
  assert_eq(text.peek(), "5")
}

///|
test "Return submits where there is something to submit, wherever focus is in the pad" {
  let sent = Ref(0)
  let (f, text) = pad_fx(on_submit=() => sent.val += 1)
  f.step_key(@engine.vk_tab)
  f.type_char('7')
  f.step_key(@engine.vk_return)
  assert_eq((text.peek(), sent.val), ("7", 1))
}

///|
test "custom keys insert, clear and run, and AX names every key" {
  let ran = Ref(0)
  let spec = @widgets.NumberPadSpec::new(
    max_length=5,
    left=@widgets.PadKey::insert("00", name="Double zero"),
    extra=[
      @widgets.PadKey::clear(),
      @widgets.PadKey::action("OK", () => ran.val += 1, name="Confirm"),
    ],
  )
  let (f, text) = pad_fx(spec~, initial="12")
  f.click_key(pad_key_at(9))
  f.click_key(pad_key_at(9))
  assert_eq(text.peek(), "12000")
  let buttons = f.ax().filter(r => r.flags.has_bit(ax_press))
  assert_eq(buttons.map(r => r.label), [
    "1", "2", "3", "4", "5", "6", "7", "8", "9", "Double zero", "0", "Delete", "Clear",
    "Confirm",
  ])
  assert_true(f.driver.push_ax_action_packed(1, buttons[12].packed))
  assert_eq(text.peek(), "")
  assert_true(f.driver.push_ax_action_packed(1, buttons[13].packed))
  assert_eq(ran.val, 1)
  assert_eq(f.scene().duplicate_key_count(), 0)
}

///|
test "a disabled pad changes nothing by pointer, key or AX" {
  let on = Ref(true)
  let (f, text) = pad_fx(initial="1", enabled=() => on.val)
  f.step_key(@engine.vk_tab)
  f.frame()
  on.val = false
  f.type_char('4')
  f.press(@engine.vk_backspace) |> ignore
  f.click_key(pad_key_at(3))
  assert_eq(text.peek(), "1")
  let (f, _) = pad_fx(enabled=() => false)
  assert_false(f.ax().iter().any(r => r.flags.has_bit(ax_press)))
  f.step_key(@engine.vk_tab)
  assert_false(f.focused().is_present())
}

///|
test "the keys share the width and fit a narrow parent" {
  let (f, _) = pad_fx()
  let one = f.key_rect(pad_key_at(0))
  for i in 1..<12 {
    let r = f.key_rect(pad_key_at(i))
    assert_true((r.w - one.w).abs() < 1.0 && r.h == one.h)
  }
  let f = fx(w=160.0)
  let _ = f.ui.number_pad(f.scope, f.root, 30UL, "PIN", () => "", _ => ())
  f.frame()
  let last = f.key_rect(pad_key_at(2))
  assert_true(last.x + last.w <= 160.0)
}

///|
test "allow_digit disables disallowed digits for pointer, keyboard, arrow navigation and AX" {
  let f = fx()
  let text = f.scope.signal("")
  // First digit must be 0..=2 (e.g. 24-hour tens); subsequent digits allow all 0..=9.
  let _ = f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "Hour",
    () => text.get(),
    next => text.set(next),
    allow_digit=d => !text.get().is_empty() || d <= 2,
  )
  f.frame()
  // Digit 5 (index 4) is disabled initially.
  assert_false(has(f.ax_by_key(pad_key_at(4)).flags, ax_enabled))
  assert_true(has(f.ax_by_key(pad_key_at(0)).flags, ax_enabled))
  assert_true(has(f.ax_by_key(pad_key_at(10)).flags, ax_enabled))
  f.click_key(pad_key_at(4))
  assert_eq(text.peek(), "")
  // Focus enters the pad on digit 1; Down skips disabled 4 and 7 (none below 1 is enabled).
  f.step_key(@engine.vk_tab)
  assert_true(f.on(pad_key_at(0)))
  // Physical keyboard rejects disallowed digit 5 and accepts allowed digit 2.
  f.type_char('5')
  assert_eq(text.peek(), "")
  f.type_char('2')
  assert_eq(text.peek(), "2")
  f.frame()
  // Now all digits are allowed reactively.
  assert_true(has(f.ax_by_key(pad_key_at(4)).flags, ax_enabled))
  f.click_key(pad_key_at(4))
  assert_eq(text.peek(), "25")
}
