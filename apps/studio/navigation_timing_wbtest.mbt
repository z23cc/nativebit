///|
async test "Late definition responses cannot move the selection after cancel, movement or Find" {
  for action in ["escape", "move", "find", "supersede", "accept"] {
    with_language_peer("navigate", replay => {
      let studio = replay.studio
      let editor = studio.documents[save_test_path].buffer
      replay.key(@engine.vk_f12)
      wait_language(replay, () => @fs.exists(studio.root + "/sent"))
      match action {
        "escape" => replay.key(@engine.vk_escape)
        "move" => {
          replay.key(@engine.vk_left, interps=[Selector(@engine.sel_move_left)])
          replay.key(@engine.vk_right, interps=[
            Selector(@engine.sel_move_right),
          ])
        }
        "find" => replay.key(3U, modifiers=@engine.mod_meta, chars="f")
        "supersede" => replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
        _ => ()
      }
      @fs.write_text(studio.root + "/release", "")
      wait_language(replay, () => {
        replay
        .nodes()
        .any(n => n.label == "Definition processed" || n.label == "1 issues")
      })
      if action == "accept" {
        assert_eq(editor.selection_range(), (0, 11))
        replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
      } else {
        assert_true(studio.back.is_empty())
      }
      if action == "supersede" {
        wait_language(replay, () => {
          replay.nodes().any(n => n.label == "fn newer()")
        })
      }
      if action == "find" {
        assert_true(replay.nodes().any(n => n.label == "Find" && n.focused))
      }
      assert_eq(editor.selection_range(), (11, 11))
      assert_eq(editor.text(), "project_ans")
      assert_eq(studio.path, save_test_path)
    })
  }
}

///|
async test "Find consumes Escape even with a symbol notice in the editor" {
  for hover in [false, true] {
    with_language_peer("navigate", replay => {
      if hover {
        replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
        wait_language(replay, () => {
          replay.nodes().any(n => n.label == "fn newer()")
        })
      }
      replay.key(3U, modifiers=@engine.mod_meta, chars="f")
      assert_true(replay.nodes().any(n => n.label == "Find" && n.focused))
      replay.key(@engine.vk_escape)
      assert_false(replay.studio.find_open)
    })
  }
}

///|
async test "Reload confirmation keeps both the draft and the symbol notice visible" {
  with_language_peer("navigate", replay => {
    let studio = replay.studio
    let doc = studio.documents[studio.path]
    let draft = doc.buffer.text()
    studio.send(Reload(studio.path))
    replay.frame()
    ignore(replay.focus_editor())
    replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
    wait_language(replay, () => studio.language.unwrap().query is None)
    assert_true(doc.confirm_reload && doc.dirty())
    assert_true(replay.nodes().any(n => n.label == "Keep editing"))
    let signature = replay.node("fn newer()").rect
    assert_true(signature.w > 0 && signature.h > 0)
    assert_true(signature.y + signature.h <= replay.node("Code editor").rect.y)
    assert_eq(doc.buffer.text(), draft)
  })
}
