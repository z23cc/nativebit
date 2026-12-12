///|
test "workbench shortcuts and hints use the host primary modifier" {
  for
    pair in [
      (@engine.mod_ctrl, "Ctrl+K", "Ctrl+Shift+T"),
      (@engine.mod_meta, "⌘K", "⇧⌘T"),
    ] {
    let (primary, palette, theme) = pair
    let shortcuts = wb_shortcuts_for_mod(primary)
    let menu = wb_menu_with_shortcuts(wb_menu_root_id, shortcuts)
    let commands = wb_commands_with_shortcuts(shortcuts)
    assert_eq(menu[0].shortcut_label, palette)
    assert_eq(commands[0].shortcut_label, theme)
    assert_eq(shortcuts[0].chord, @engine.chord_char(primary, 'K'))
    assert_eq(
      shortcuts[1].chord,
      @engine.chord_char(primary | @engine.mod_shift, 'T'),
    )
    let editor = wb_editor_shortcuts_for_mod(primary)
    assert_eq(editor[0].chord, @engine.chord_char(primary, 'Z'))
    assert_eq(
      editor[1].chord,
      @engine.chord_char(primary | @engine.mod_shift, 'Z'),
    )
  }
}
