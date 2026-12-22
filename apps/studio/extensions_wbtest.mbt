///|
async test "Studio Cmd+Shift+P runs Search project and leaves Cmd+Shift+F available" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = LifecycleReplay::new(studio)
    let commands : @signal.Signal[@widgets.CommandPaletteModel] = studio.commands
    let modifiers = @engine.mod_meta | @engine.mod_shift
    replay.key(35U, modifiers~, chars="p")
    assert_true(commands.peek().open)
    assert_false(studio.picker.peek().open)
    assert_false(studio.search.open)
    assert_eq(commands.peek().active, 0)
    assert_true(
      replay
      .nodes()
      .any(node => node.label == "Commands" && node.role is ModalDialog),
    )
    assert_true(replay.node("Search project").role is ListOption(_, true))

    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(commands.peek().open)
    assert_true(studio.search.open)
    replay.key(35U, modifiers~, chars="p")
    assert_false(commands.peek().open)
    assert_true(studio.search.open)

    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(studio.search.open)
    replay.key(3U, modifiers~, chars="f")
    assert_true(studio.search.open)
    assert_false(commands.peek().open)
  })
}

///|
async test "Studio commands respect the buffer picker, dismiss on Escape and filter to Show Activity" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    let commands : @signal.Signal[@widgets.CommandPaletteModel] = studio.commands
    let modifiers = @engine.mod_meta | @engine.mod_shift
    assert_true(replay.focus(replay.node("Code editor")))
    replay.key(35U, modifiers=@engine.mod_meta, chars="p")
    assert_true(studio.picker.peek().open)
    replay.key(35U, modifiers~, chars="p")
    assert_true(studio.picker.peek().open)
    assert_false(commands.peek().open)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(studio.picker.peek().open)

    replay.key(35U, modifiers~, chars="p")
    assert_true(commands.peek().open)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(commands.peek().open)
    assert_false(studio.search.open)

    assert_true(
      studio.dock.peek().content_bounds("Activity", studio.bounds()) is None,
    )
    replay.key(35U, modifiers~, chars="p")
    replay.key(@engine.key_code_synthetic_ime, chars="Show Activity", interps=[
      InsertText(-1, 0, "Show Activity"),
    ])
    assert_eq(commands.peek().query, "Show Activity")
    assert_true(replay.node("Show Activity").role is ListOption(_, true))
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(commands.peek().open)
    assert_true(
      studio.dock.peek().content_bounds("Activity", studio.bounds()) is Some(_),
    )
  })
}
