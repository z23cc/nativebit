///|
async test "Studio native toolbar leaves document actions and Find off the initial canvas" {
  with_save_fixture(native_toolbar=true, studio => {
    let studio = edit_save_draft_with_history(studio)
    let replay = LifecycleReplay::new(studio)
    let nodes = replay.nodes()
    let duplicate_actions = nodes.filter(node => {
      node.role == Button &&
      ["Save", "Reload", "Close", "Undo", "Redo"].contains(node.label)
    })
    assert_eq(duplicate_actions.map(node => node.label), [])
    assert_false(studio.find_open)
    assert_false(
      nodes.any(node => node.role == TextField && node.label == "Find"),
    )
  })
}

///|
fn find_field(replay : LifecycleReplay) -> AxNode raise {
  let nodes = replay.nodes()
  guard nodes.search_by(node => node.role == TextField && node.label == "Find")
    is Some(index) else {
    fail("missing Find text field")
  }
  nodes[index]
}

///|
async test "Studio Cmd+F focuses Find and Escape returns focus to the draft" {
  with_save_fixture(native_toolbar=true, studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let replay = LifecycleReplay::new(studio)
    assert_true(replay.focus(replay.node("Code editor")))
    replay.frame()
    assert_true(replay.node("Code editor").focused)

    replay.key(3U, modifiers=@engine.mod_meta, chars="f")
    assert_true(studio.find_open)
    let initial_find = find_field(replay)
    assert_true(initial_find.focused)
    for (chars, expected) in [("a", "a"), ("b", "ab")] {
      replay.key(0U, chars~, interps=[InsertText(-1, 0, chars)])
      let find = find_field(replay)
      assert_eq(find.packed_id, initial_find.packed_id)
      assert_true(find.focused)
      assert_eq(find.value, expected)
    }

    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(studio.find_open)
    let nodes = replay.nodes()
    assert_false(
      nodes.any(node => node.role == TextField && node.label == "Find"),
    )
    assert_true(replay.node("Code editor").focused)
    let doc = studio.documents[save_test_path]
    assert_true(doc.dirty())
    assert_eq(doc.buffer.text(), "local draft\n")
  })
}

///|
async test "Studio keeps Find composition focused when asked to close the window" {
  with_save_fixture(native_toolbar=true, studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let replay = LifecycleReplay::new(studio)
    studio.send(ToggleFind)
    replay.frame()
    let initial_find = find_field(replay)
    assert_true(initial_find.focused)

    replay.key(0U, chars="a", interps=[SetMarkedText(-1, 0, 1, 0, "a", [])])
    assert_true(studio.documents[save_test_path].buffer.is_composing())
    studio.send(CloseWindow)
    replay.frame()

    let state = studio
    assert_true(state.find_open)
    assert_true(state.pending_close is None)
    assert_false(state.exit_ready)
    assert_true(state.documents[save_test_path].buffer.is_composing())
    let find = find_field(replay)
    assert_eq(find.packed_id, initial_find.packed_id)
    assert_true(find.focused)

    replay.key(0U, chars="あ", interps=[InsertText(-1, 0, "あ")])
    assert_true(studio.find_open)
    let doc = studio.documents[save_test_path]
    assert_false(doc.buffer.is_composing())
    assert_eq(doc.buffer.text(), "local draft\n")
    let find = find_field(replay)
    assert_eq(find.packed_id, initial_find.packed_id)
    assert_true(find.focused)
    assert_eq(find.value, "あ")
  })
}

///|
async test "Studio cycles three buffers in both directions and resets Find on switches" {
  with_save_fixture(native_toolbar=true, studio => {
    let third = "third.mbt"
    @fs.write_text("\{studio.root}/\{third}", "third\n")
    assert_true(studio.tree.refresh(""))
    complete_listing(studio.tree, "", [
      { name: save_test_path, kind: File, },
      { name: save_test_other, kind: File, },
      { name: third, kind: File, },
    ])
    studio.reload_rows()
    studio.activate(third)
    studio.activate(save_test_path)
    assert_eq(studio.paths(), [save_test_path, save_test_other, third])

    for
      (message, expected) in [
        (NextBuffer, save_test_other),
        (NextBuffer, third),
        (NextBuffer, save_test_path),
        (PreviousBuffer, third),
        (PreviousBuffer, save_test_other),
        (PreviousBuffer, save_test_path),
      ] {
      ignore(update(studio, ToggleFind))
      assert_true(studio.find_open)
      ignore(update(studio, message))
      assert_eq(studio.path, expected)
      assert_false(studio.find_open)
    }
  })
}

///|
async test "Studio buffer cycling sends typing to the newly focused editor" {
  with_save_fixture(native_toolbar=true, studio => {
    let replay = LifecycleReplay::new(studio)
    assert_true(replay.focus(replay.node("Local shell command")))
    replay.frame()
    assert_true(replay.node("Local shell command").focused)
    studio.send(PreviousBuffer)
    replay.frame()
    assert_eq(studio.path, save_test_other)
    assert_true(replay.node("Code editor").focused)
    replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
    assert_eq(studio.documents[save_test_other].buffer.text(), "unrelated\nx")
    assert_eq(studio.documents[save_test_path].buffer.text(), "original\n")
  })
}

///|
async test "Studio guards Find and buffer cycling during close confirmation and IME" {
  with_save_fixture(native_toolbar=true, studio => {
    let studio = edit_save_draft(studio, "local draft\n")
    let studio = update(studio, CloseBuffer(save_test_path))
    assert_eq(studio.pending_close, Some(save_test_path))
    for message in [ToggleFind, NextBuffer, PreviousBuffer] {
      ignore(update(studio, message))
      assert_eq(studio.path, save_test_path)
      assert_false(studio.find_open)
      assert_eq(studio.pending_close, Some(save_test_path))
    }

    let studio = update(studio, CancelClose(save_test_path))
    let edit = @engine.TextEditState::new(text="local draft\n").apply_set_marked_text(
      -1,
      0,
      0,
      2,
      "ni",
      [],
      multiline=true,
    )
    let studio = update(studio, Edit(save_test_path, Edit(edit)))
    assert_true(studio.documents[save_test_path].buffer.is_composing())
    for message in [ToggleFind, NextBuffer, PreviousBuffer] {
      ignore(update(studio, message))
      assert_eq(studio.path, save_test_path)
      assert_false(studio.find_open)
      assert_true(studio.documents[save_test_path].buffer.is_composing())
    }
    assert_eq(studio.documents[save_test_path].buffer.text(), "local draft\n")
  })
}

///|
async test "Studio composing through the reload bar resize cancels confirmation in place" {
  with_save_fixture(native_toolbar=true, studio => {
    let studio = edit_save_draft(studio, "draft")
    let replay = LifecycleReplay::new(studio)
    let editor = replay.focus_editor()
    let doc = studio.documents[save_test_path]
    assert_eq(studio.header_h(), 32.0)
    studio.send(Reload(save_test_path))
    replay.frame()
    assert_true(doc.confirm_reload)
    assert_eq(studio.header_h(), 48.0)
    assert_true(replay.node("Keep editing").role == Button)
    assert_true(replay.node("Discard & reload").role == Button)
    replay.assert_editor_focus(editor)
    replay.key(0U, chars="あ", interps=[SetMarkedText(-1, 0, 1, 0, "あ", [])])
    assert_false(doc.confirm_reload)
    assert_eq(studio.header_h(), 32.0)
    replay.assert_editor_focus(editor)
    assert_true(doc.buffer.is_composing())
    assert_eq(doc.buffer.buffer().marked(), "あ")
    assert_eq(doc.buffer.text(), "draft")
  })
}

///|
async test "Studio resizing with Find open leaves focus in Replace" {
  with_save_fixture(native_toolbar=true, studio => {
    let replay = LifecycleReplay::new(studio)
    let editor = replay.focus_editor()
    studio.send(ToggleFind)
    replay.frame()
    assert_true(find_field(replay).focused)
    let replace = replay.node("Replace with")
    assert_true(replay.focus(replace))
    replay.frame()
    assert_true(replay.node("Replace with").focused)
    studio.height -= 80
    studio.touch()
    replay.frame()
    assert_eq(replay.node("Code editor").packed_id, editor.packed_id)
    assert_false(find_field(replay).focused)
    let after = replay.node("Replace with")
    assert_eq(after.packed_id, replace.packed_id)
    assert_true(after.focused)
  })
}
