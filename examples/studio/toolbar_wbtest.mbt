///|
async test "Studio native toolbar leaves document actions and Find off the initial canvas" {
  with_save_fixture(studio => {
    let studio = { ..studio, native_toolbar: true, }
    let studio = edit_save_draft_with_history(studio)
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    let nodes = runtime.capture_ax_snapshot().unwrap().nodes
    let duplicate_actions = nodes.filter(node => {
      node.role == Button &&
      ["Save", "Reload", "Close", "Undo", "Redo"].contains(node.label)
    })
    assert_eq(duplicate_actions.map(node => node.label), [])
    assert_false(runtime.state().find_open)
    assert_false(
      nodes.any(node => node.role == TextField && node.label == "Find"),
    )
  })
}

///|
async test "Studio Cmd+F focuses Find and Escape returns focus to the draft" {
  with_save_fixture(studio => {
    let studio = { ..studio, native_toolbar: true, }
    let studio = edit_save_draft(studio, "local draft\n")
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    assert_true(
      runtime.apply_ax_action(Focus(replay.node("Code editor").packed_id)),
    )
    replay.frame([])
    assert_true(replay.node("Code editor").focused)

    replay.key(3U, modifiers=@engine.mod_meta, chars="f")
    assert_true(runtime.state().find_open)
    let nodes = runtime.capture_ax_snapshot().unwrap().nodes
    assert_true(
      nodes.any(node => {
        node.role == TextField && node.label == "Find" && node.focused
      }),
    )

    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(runtime.state().find_open)
    let nodes = runtime.capture_ax_snapshot().unwrap().nodes
    assert_false(
      nodes.any(node => node.role == TextField && node.label == "Find"),
    )
    assert_true(replay.node("Code editor").focused)
    let doc = runtime.state().documents[save_test_path]
    assert_true(doc.dirty())
    assert_eq(doc.buffer.text(), "local draft\n")
  })
}

///|
async test "Studio cycles three buffers in both directions and resets Find on switches" {
  with_save_fixture(studio => {
    let studio = { ..studio, native_toolbar: true, }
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
async test "Studio guards Find and buffer cycling during close confirmation and IME" {
  with_save_fixture(studio => {
    let studio = { ..studio, native_toolbar: true, }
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
