///|
test "hardware separators share one place and replacing zero works at the length limit" {
  let spec = @widgets.NumberPadSpec::new(
    decimals=2,
    separator=',',
    max_length=5,
  )
  let (f, text) = pad_fx(spec~, initial="-0")
  f.step_key(@engine.vk_tab)
  for c in "7.,045" {
    f.type_char(c)
  }
  assert_eq(text.peek(), "-7,04")
  f.press(@engine.vk_backspace, mods=f.driver.primary_mod()) |> ignore
  for c in ",.300" {
    f.type_char(c)
  }
  assert_eq(text.peek(), "0,30")
  let one = @widgets.NumberPadSpec::new(decimals=2, max_length=1)
  assert_eq(one.type_text("", "."), "")
  assert_eq(one.type_text("0", "78"), "7")
}

///|
test "a refused edit is never the base for the next key or delete" {
  let f = fx()
  let edits : Array[String] = []
  let extra = [@widgets.PadKey::insert("00", name="Pair")]
  let spec = @widgets.NumberPadSpec::new(extra~)
  extra.clear()
  f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "Code",
    () => "08",
    s => edits.push(s),
    spec~,
  )
  |> ignore
  f.settle_layout()
  f.step_key(@engine.vk_tab)
  f.type_char('2')
  f.click_key(pad_key_at(1))
  let pair = f.ax().iter().find_first(r => r.label == "Pair").unwrap()
  assert_true(f.driver.push_ax_action_packed(1, pair.packed))
  f.click_key(pad_key_at(11))
  assert_eq(edits, ["082", "082", "0800", "0"])
}

///|
test "arrows skip the empty cell to reach a custom key and Space runs it" {
  let calls = Ref(0)
  let spec = @widgets.NumberPadSpec::new(extra=[
    @widgets.PadKey::action("OK", () => calls.val += 1),
  ])
  let (f, _) = pad_fx(spec~)
  f.step_key(@engine.vk_tab)
  for _ in 0..<3 {
    f.step_key(@engine.vk_down)
  }
  assert_true(f.on(pad_key_at(12)))
  f.step_key(@engine.vk_space)
  assert_eq(calls.val, 1)
  f.step_key(@engine.vk_up)
  assert_true(f.on(pad_key_at(6)))
}

///|
test "disposing a pad cancels its delete timer and release" {
  let f = fx()
  let sc = f.scope.child()
  let edits : Array[String] = []
  f.ui.number_pad(sc, f.root, 30UL, "Code", () => "012", s => edits.push(s))
  |> ignore
  f.at_ms(1000UL)
  let r = f.key_rect(pad_key_at(11))
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  f.at_ms(1010UL)
  assert_true(f.driver.work_wait_ms(1010UL, -1) >= 0)
  sc.dispose()
  f.at_ms(1700UL)
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  f.at_ms(1800UL)
  f.settle_layout()
  assert_eq(edits, [])
  assert_true(f.driver.work_wait_ms(1800UL, -1) < 0)
}

///|
test "disabling a held delete prevents clear and a stale AX press" {
  let f = fx()
  let on = f.scope.signal(true)
  let edits : Array[String] = []
  f.ui.number_pad(
    f.scope,
    f.root,
    30UL,
    "Code",
    () => "012",
    s => edits.push(s),
    enabled=() => on.get(),
  )
  |> ignore
  f.at_ms(1000UL)
  let r = f.key_rect(pad_key_at(11))
  let key = f.ax_by_key(pad_key_at(11))
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
  f.at_ms(1010UL)
  on.set(false)
  f.at_ms(1050UL)
  f.at_ms(1700UL)
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
  f.driver.push_ax_action_packed(1, key.packed) |> ignore
  f.settle_layout()
  assert_eq(edits, [])
  assert_false(f.ax().iter().any(r => has(r.flags, ax_press)))
}

///|
test "side by side pads send hardware digits only to the focused pad" {
  let f = fx(w=520.0)
  let line = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default(),
    direction: Row,
  })
  let edits : Array[(UInt64, String)] = []
  for key in [30UL, 31UL] {
    f.ui.number_pad(f.scope, line, key, "Code", () => "", s => {
      edits.push((key, s))
    })
    |> ignore
  }
  f.settle_layout()
  assert_eq(f.scene().duplicate_key_count(), 0)
  f.step_key(@engine.vk_tab)
  f.type_char('2')
  f.step_key(@engine.vk_tab)
  f.type_char('3')
  assert_eq(edits, [(30UL, "2"), (31UL, "3")])
}
