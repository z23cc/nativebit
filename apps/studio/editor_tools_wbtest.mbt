///|
fn replay_editor_tools(
  studio : Studio,
  text : String,
  start : Int32,
  selected : String,
) -> (LifecycleReplay, AxNode) raise {
  let doc = studio.documents[studio.path]
  assert_true(doc.buffer.buffer().set_text(text))
  assert_true(doc.buffer.reveal_range(start, selected))
  let replay = LifecycleReplay::new(studio)
  let editor = replay.focus_editor()
  assert_eq(doc.buffer.buffer().selected_text(), selected)
  (replay, editor)
}

///|
async test "Studio Cmd+D replaces just the first two occurrences in one undo" {
  with_save_fixture(studio => {
    let text = "one + one + one"
    let (replay, editor) = replay_editor_tools(studio, text, 0, "one")
    let buffer = studio.documents[studio.path].buffer
    replay.key(2U, modifiers=@engine.mod_meta, chars="d")
    replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
    assert_eq(buffer.text(), "x + x + one")
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    assert_eq(buffer.text(), text)
    replay.assert_editor_focus(editor)
  })
}

///|
async test "Studio Ctrl+Space completes ret on Return and cancels on Escape" {
  with_save_fixture(studio => {
    let (replay, editor) = replay_editor_tools(studio, "ret", 0, "ret")
    let buffer = studio.documents[studio.path].buffer
    replay.key(@engine.vk_right, interps=[Selector(@engine.sel_move_right)])
    assert_eq(buffer.selection_range(), (3, 3))
    replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
    assert_true(replay.node("Completions").role is ModalDialog)
    assert_true(replay.node("return").role is ListOption(_, true))
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(replay.nodes().any(node => node.label == "Completions"))
    replay.assert_editor_focus(editor)
    assert_eq(buffer.text(), "ret")
    assert_eq(buffer.selection_range(), (3, 3))
    replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
    assert_true(replay.node("return").role is ListOption(_, true))
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(replay.nodes().any(node => node.label == "Completions"))
    replay.assert_editor_focus(editor)
    assert_eq(buffer.text(), "return")
  })
}

///|
async test "Studio Cmd+Shift+O folds the nearest block and jumps past its hidden lines" {
  with_save_fixture(studio => {
    let text = "outer {\n  inner {\n    hidden\n  }\n  after\n}"
    let (replay, editor) = replay_editor_tools(studio, text, 22, "hidden")
    let buffer = studio.documents[studio.path].buffer
    replay.key(31U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="O")
    assert_true(replay.node("Folded source").role is ModalDialog)
    let rows = replay.nodes().filter(node => node.role is ListOption(_, _))
    assert_true(rows.any(row => row.label.contains("inner")))
    assert_false(rows.any(row => row.label.contains("hidden")))
    assert_true(rows.any(row => row.label.contains("after")))
    for _ in 0..<rows.length() {
      if replay
        .nodes()
        .any(node => {
          node.role is ListOption(_, true) && node.label.contains("after")
        }) {
        break
      }
      replay.key(@engine.vk_down, interps=[Selector(@engine.sel_move_down)])
    }
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(replay.nodes().any(node => node.label == "Folded source"))
    replay.assert_editor_focus(editor)
    assert_eq(buffer.text(), text)
    assert_eq(buffer.buffer().selected_text().trim(), "after")
  })
}

///|
async test "Studio F8 reveals the unmatched closing delimiter in the editor" {
  with_save_fixture(studio => {
    let text = "before\n)\nafter"
    let (replay, editor) = replay_editor_tools(studio, text, 0, "before")
    let buffer = studio.documents[studio.path].buffer
    replay.key(@engine.vk_f8)
    assert_eq(buffer.selection_range(), (7, 8))
    assert_eq(buffer.text(), text)
    replay.assert_editor_focus(editor)
  })
}

///|
async test "Studio hover identifies the diagnostic under the glyph without moving focus" {
  with_save_fixture(studio => {
    let (replay, editor) = replay_editor_tools(studio, ") let value", 2, "let")
    let field = studio.mounted.unwrap().1
    let text = studio.driver.scene().accepted_text(field.id()).unwrap()
    let (x, y) = text.map_point(2.0, 6.0)
    studio.driver.push_pointer(x, y, Move)
    replay.frame()
    assert_false(replay.nodes().any(n => n.label == "Code information"))
    replay.now += 400_000_000UL
    replay.frame()
    assert_true(replay.node("Code information").role is Dialog)
    assert_true(
      replay
      .nodes()
      .any(n => n.role is StaticText && n.label.contains("Unexpected closing")),
    )
    replay.assert_editor_focus(editor)
    studio.driver.push_pointer(x + 28.0, y + 6.0, Move)
    replay.frame()
    assert_false(replay.nodes().any(n => n.label == "Code information"))
    assert_eq(
      studio.documents[studio.path].buffer.buffer().selected_text(),
      "let",
    )
  })
}

///|
async test "Studio expands and collapses a block and saves the complete edited source" {
  with_save_fixture(
    studio => {
      let text = "pub fn double(x : Int) -> Int {\n  x + x\n}\n"
      let (replay, editor) = replay_editor_tools(
        studio,
        text,
        text.find("x :").unwrap(),
        "x",
      )
      for _ in 0..<2 {
        replay.key(2U, modifiers=@engine.mod_meta, chars="d")
      }
      replay.key(45U, chars="n", interps=[InsertText(-1, 0, "n")])
      replay.key(31U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="O")
      let expanded = () => {
        replay
        .nodes()
        .any(n => n.role is ListOption(_, _) && n.label.contains("n + n"))
      }
      assert_false(expanded())
      replay.key(@engine.vk_right)
      assert_true(expanded())
      replay.key(@engine.vk_left)
      assert_false(expanded())
      replay.key(@engine.vk_escape)
      replay.assert_editor_focus(editor)
      replay.key(1U, modifiers=@engine.mod_meta, chars="s")
      assert_eq(
        @fs.read_text("\{studio.root}/\{studio.path}"),
        "pub fn double(n : Int) -> Int {\n  n + n\n}\n",
      )
    },
    native_toolbar=true,
  )
}

///|
async test "fold navigation preserves CRLF when replacing the selected source line" {
  with_save_fixture(studio => {
    let text = "fn f() {\r\n  body\r\n}\r\nnext\r\n"
    let (r, _) = replay_editor_tools(studio, text, 0, "fn")
    let ed = studio.documents[studio.path].buffer
    r.key(31U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="O")
    r.key(@engine.vk_down, interps=[Selector(@engine.sel_move_down)])
    r.key(@engine.vk_return, interps=[Selector(@engine.sel_insert_newline)])
    assert_eq(ed.buffer().selected_text(), "}")
    r.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
    assert_eq(ed.text(), "fn f() {\r\n  body\r\nx\r\nnext\r\n")
  })
}
