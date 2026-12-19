///|
fn palette_items() -> Array[@widgets.CommandItem] {
  [
    @widgets.CommandItem::new(1U, "Open File", shortcut_label="⌘O"),
    @widgets.CommandItem::new(2U, "Save File", shortcut_label="⌘S"),
    @widgets.CommandItem::new(3U, "Close Buffer"),
    @widgets.CommandItem::new(4U, "Toggle Sidebar", subtitle="View"),
  ]
}

///|
test "command palette filters typed text, steps with arrows and runs on Return" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.CommandPaletteModel::closed())
  let ran : Array[UInt32] = []
  assert_true(
    f.ui.command_palette(
      f.scope,
      50UL,
      model,
      palette_items,
      id => ran.push(id),
      title="Open buffers",
    ),
  )
  f.frame()
  model.set({ ..@widgets.CommandPaletteModel::closed(), open: true, })
  f.frame()
  f.driver.push_key(@signal.KeyInput::text("file")) |> ignore
  f.frame()
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(ran, [2U])
  assert_false(model.peek().open)
}
