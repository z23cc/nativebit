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

///|
async test "Esc from a command's second dialog restores the editor and the next input" {
  for query in ["Search project", "Open buffers"] {
    with_save_fixture(native_toolbar=true, studio => {
      defer studio.search.stop()
      let replay = LifecycleReplay::new(studio)
      let editor = replay.focus_editor()
      replay.key(35U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="P")
      assert_true(replay.node("Type a command").focused)
      replay.key(@engine.key_code_synthetic_ime, chars=query, interps=[
        InsertText(-1, 0, query),
      ])
      assert_true(replay.node(query).role is ListOption(_, true))
      replay.key(@engine.vk_return, chars="\r", interps=[
        Selector(@engine.sel_insert_newline),
      ])
      assert_false(studio.commands.peek().open)
      assert_true(
        if query == "Search project" {
          studio.search.open
        } else {
          studio.picker.peek().open
        },
      )
      replay.key(@engine.vk_escape, interps=[
        Selector(@engine.sel_cancel_operation),
      ])
      let restored = replay.node("Code editor")
      assert_eq(restored.packed_id, editor.packed_id)
      assert_true(restored.focused, msg=query)
      let buffer = studio.documents[studio.path].buffer
      let before = buffer.text()
      replay.key(0U, chars="a", interps=[InsertText(-1, 0, "a")])
      assert_true(buffer.text() != before, msg=query)
    })
  }
}
