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

///|
test "custom_button supports pointer, keyboard, AX name, disabled and live state functions" {
  let f = fx()
  let enabled = f.scope.signal(true)
  let presses = Ref(0)
  let built = Ref(0)
  let state_ref : Ref[@widgets.ButtonState?] = Ref(None)
  let b = f.ui.custom_button(
    f.scope,
    f.root,
    40UL,
    () => "Star item",
    () => presses.val += 1,
    (s, parent, st) => {
      built.val += 1
      state_ref.val = Some(st)
      f.ui.text(s, parent, () => "★", size=14.0, color=_ => (st.foreground)())
      |> ignore
      f.ui.text(s, parent, () => "Star", size=14.0, color=_ => (st.foreground)())
      |> ignore
    },
    enabled=() => enabled.get(),
    primary=true,
  )
  f.frame()
  assert_eq(built.val, 1)
  let st = state_ref.val.unwrap()
  // AX exposes only the button with its required label, not the inner text nodes.
  let rec = f.ax_of(b)
  assert_eq(rec.role, 2U)
  assert_eq(rec.label, "Star item")
  assert_true(has(rec.flags, ax_enabled | ax_press))
  assert_eq(f.ax().length(), 2)
  let active_fg = (st.foreground)()
  assert_false((st.hovered)())
  assert_false((st.pressed)())
  assert_false((st.focused)())
  // Hover, press, click, Space, Return, AX Press.
  let r = f.scene().abs_rect(b.id()).unwrap()
  let cx = r.x + r.w / 2.0
  let cy = r.y + r.h / 2.0
  f.driver.push_pointer(cx, cy, Move)
  f.frame()
  assert_true((st.hovered)())
  f.driver.push_pointer(cx, cy, Down)
  f.frame()
  assert_true((st.pressed)())
  f.driver.push_pointer(cx, cy, Up)
  f.frame()
  assert_false((st.pressed)())
  assert_eq(presses.val, 1)
  assert_true(f.is_focused(b))
  assert_true((st.focused)())
  f.step_key(@engine.vk_space)
  f.step_key(@engine.vk_return)
  assert_true(f.driver.push_ax_action(1, b.key()))
  assert_eq(presses.val, 4)
  // Disabled updates foreground colour, clears state and blocks activation.
  enabled.set(false)
  f.frame()
  assert_false((st.enabled)())
  assert_false((st.hovered)())
  assert_true((st.foreground)() != active_fg)
  assert_false(has(f.ax_of(b).flags, ax_enabled))
  f.click(b)
  assert_eq(presses.val, 4)
  // Content builder was never remounted across state changes.
  assert_eq(built.val, 1)
}
