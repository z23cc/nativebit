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
