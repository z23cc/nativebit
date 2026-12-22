///|
test "primary shortcuts bind a typed command and format the host modifier" {
  let ctrl = @widgets.Shortcut::primary(@engine.mod_ctrl, 's', "Save").unwrap()
  let meta = @widgets.Shortcut::primary(
    @engine.mod_meta,
    'S',
    "Save",
    shift=true,
  ).unwrap()
  let mut sent = ""
  let (chord, run) = ctrl.bind(msg => sent = msg)
  assert_eq(chord, @engine.chord_char(@engine.mod_ctrl, 'S'))
  run()
  assert_eq(sent, "Save")
  assert_eq(@widgets.shortcut_label([ctrl, meta], "Save"), "Ctrl+S")
  assert_eq(@widgets.shortcut_label([meta], "Save"), "⇧⌘S")
  assert_eq(@widgets.shortcut_label([ctrl], "Close"), "")
  assert_true(@widgets.Shortcut::primary(@engine.mod_alt, 's', "Save") is None)
  assert_true(
    @widgets.Shortcut::primary(@engine.mod_ctrl, '存', "Save") is None,
  )
}

///|
test "the focused control handles its shortcut before the window" {
  let f = fx()
  let field = f.ui.button(f.scope, f.root, 10UL, () => "Document", () => ())
  f.ui.button(f.scope, f.root, 11UL, () => "Next", () => ()) |> ignore
  let window = @widgets.Shortcut::primary(@engine.mod_ctrl, 's', 1U).unwrap()
  let document_key = @widgets.Shortcut::primary(@engine.mod_ctrl, 's', 2U).unwrap()
  let sent : Array[UInt32] = []
  let send = (id : UInt32) => sent.push(id)
  f.driver.on_keys(f.root, () => [window.bind(send)]) |> ignore
  f.driver.on_keys(field, () => [document_key.bind(send)]) |> ignore
  f.frame()
  for _ in 0..<2 {
    f.step_key(@engine.vk_tab)
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, 's')) |> ignore
    f.frame()
  }
  assert_eq(sent, [2U, 1U])
}
