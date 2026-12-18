///|
test "button fires on click, Space, Return and AX Press and never reaches the host queue" {
  let f = fx()
  let mut n = 0
  let b = f.ui.button(f.scope, f.root, 2UL, () => "Add", () => n = n + 1)
  f.frame()
  f.click(b)
  assert_eq(n, 1)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(b))
  assert_eq(f.press(@engine.vk_space), L2_5)
  assert_eq(n, 2)
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq(n, 3)
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(1, b.key()))
  assert_eq(n, 4)
  assert_eq(f.driver.take_actions(), [])
}

///|
test "a disabled button is no pointer target, no Tab stop and no AX action" {
  let f = fx()
  let enabled = f.scope.signal(false)
  let mut n = 0
  let off = f.ui.button(f.scope, f.root, 2UL, () => "Off", () => n = n + 1, enabled=() => {
    enabled.get()
  })
  let on = f.ui.button(f.scope, f.root, 3UL, () => "On", () => n = n + 10)
  f.frame()
  f.click(off)
  assert_eq(n, 0)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(on))
  let rec = f.ax_of(off)
  assert_eq(rec.role, 2U)
  assert_eq(rec.label, "Off")
  assert_false(has(rec.flags, ax_enabled))
  assert_false(has(rec.flags, ax_press))
  enabled.set(true)
  f.frame()
  assert_true(has(f.ax_of(off).flags, ax_enabled | ax_press))
  f.click(off)
  assert_eq(n, 1)
}

///|
test "a focused button takes Return before an ancestor's default action" {
  let f = fx()
  let mut pressed = 0
  let mut dialog = 0
  let b = f.ui.button(f.scope, f.root, 2UL, () => "OK", () => {
    pressed = pressed + 1
  })
  assert_true(
    f.driver.on_keys(f.root, () => {
      [(@engine.chord_key(0U, @engine.vk_return), () => dialog = dialog + 1)]
    }),
  )
  f.frame()
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq((pressed, dialog), (0, 1))
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(b))
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq((pressed, dialog), (1, 1))
}

///|
test "a button label and AX name follow the label closure" {
  let f = fx()
  let n = f.scope.signal(0)
  let b = f.ui.button(f.scope, f.root, 2UL, () => "Count \{n.get()}", () => ())
  f.frame()
  assert_eq(f.ax_of(b).label, "Count 0")
  n.set(5)
  f.frame()
  assert_eq(f.ax_of(b).label, "Count 5")
  assert_eq(f.ax().length(), 2)
}

///|
test "a held Space or Return does not press a button again" {
  let f = fx()
  let mut n = 0
  let b = f.ui.button(f.scope, f.root, 2UL, () => "Add", () => n = n + 1)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_space) |> ignore
  assert_eq(n, 1)
  f.driver.push_key({ ..@signal.KeyInput::key(@engine.vk_space), repeat: true, })
  |> ignore
  f.driver.push_key({
    ..@signal.KeyInput::key(@engine.vk_return),
    repeat: true,
  })
  |> ignore
  assert_eq(n, 1)
  f.press(@engine.vk_return) |> ignore
  assert_eq(n, 2)
  assert_true(f.is_focused(b))
}
