///|
test "toggle exposes the full name and pressed state through AX" {
  let f = fx()
  let pressed = f.scope.signal(false)
  let bold = f.ui.toggle(
    f.scope,
    f.root,
    10UL,
    "Bold",
    () => pressed.get(),
    () => pressed.update(v => !v),
    text="B",
  )
  let off = f.ax_of(bold)
  assert_eq(off.label, "Bold")
  assert_eq(off.role, 11U)
  assert_false(has(off.flags, ax_checked))
  f.click(bold)
  assert_true(has(f.ax_of(bold).flags, ax_checked))
  assert_true(f.driver.focus_id(bold.id()))
  f.step_key(@engine.vk_return)
  assert_false(has(f.ax_of(bold).flags, ax_checked))
}

///|
test "toggle group is one Tab stop and arrows skip disabled toggles without changing them" {
  let f = fx()
  let pressed = f.scope.signal([11UL])
  let changes = []
  f.ui.toggle_group(
    f.scope,
    f.root,
    10UL,
    "Format",
    [
      @widgets.Choice::new(11UL, "Bold"),
      @widgets.Choice::new(12UL, "Italic", disabled=true),
      @widgets.Choice::new(13UL, "Underline"),
    ],
    k => pressed.get().contains(k),
    k => {
      changes.push(k)
      pressed.update(keys => {
        if keys.contains(k) {
          keys.filter(x => x != k)
        } else {
          [..keys, k]
        }
      })
    },
  )
  |> ignore
  let after = f.ui.button(f.scope, f.root, 20UL, () => "Next", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(11UL))
  f.step_key(@engine.vk_right)
  assert_true(f.on(13UL))
  f.step_key(@engine.vk_left)
  assert_true(f.on(11UL))
  assert_eq(changes, [])
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_space)
  assert_eq(changes, [13UL])
  assert_true(has(f.ax_by_key(11UL).flags, ax_checked))
  assert_true(has(f.ax_by_key(13UL).flags, ax_checked))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(after))
}
