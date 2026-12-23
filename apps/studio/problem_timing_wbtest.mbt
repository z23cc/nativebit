///|
async test "Problems follows late diagnostics and clears each file before Return" {
  with_language_peer("late_problems", replay => {
    let studio = replay.studio
    let editor = studio.documents[save_test_path].buffer
    let selection = editor.selection_range()
    @fs.write_text(studio.root + "/lib.mbt", "pub fn library() -> Int { 42 }\n")
    replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
    assert_true(replay.node("Project problems").role is ModalDialog)
    let session = studio.language.unwrap()
    fn rows() -> Array[AxNode] raise {
      replay.nodes().filter(n => n.role is ListOption(_, _))
    }
    wait_language(replay, () => !session.workspace.checking && rows().is_empty())
    @fs.write_text(studio.root + "/publish", "")
    wait_language(replay, () => {
      let items = rows()
      items.length() == 2 &&
      items.any(n => {
        n.label.contains("lib.mbt") && n.label.contains("Sibling error")
      }) &&
      items.any(n => {
        n.label.contains(save_test_path) && n.label.contains("Draft error")
      })
    })
    @fs.write_text(studio.root + "/clear_draft", "")
    wait_language(replay, () => {
      rows() is [item] && item.label.contains("lib.mbt")
    })
    @fs.write_text(studio.root + "/clear_sibling", "")
    wait_language(replay, () => rows().is_empty())
    assert_true(replay.node("Project problems").role is ModalDialog)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(studio.path, save_test_path)
    assert_true(studio.documents.get("lib.mbt") is None)
    assert_true(studio.back.is_empty() && studio.forward.is_empty())
    assert_eq(editor.selection_range(), selection)
    assert_eq(editor.text(), "project_ans")
  })
}

///|
async test "Quick fix distinguishes a code action error from an empty retry" {
  with_language_peer("fix_error", replay => {
    for
      expected in [
        "Quick fix failed · try again", "No supported quick fix here",
      ] {
      replay.key(47U, modifiers=@engine.mod_ctrl, chars=".")
      wait_language(replay, () => replay.nodes().any(n => n.label == expected))
      assert_false(
        replay.nodes().any(n => n.label == "Quick fix" && n.role is ModalDialog),
      )
    }
  })
}
