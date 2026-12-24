///|
async fn with_live_problems(
  run : async (LifecycleReplay, Int32, String) -> Unit,
) -> Unit {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    !executable.is_empty() &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(project) &&
    !project.is_empty() else {
    return
  }
  let tmp = @fs.tmpdir(prefix="studio problems")
  defer @async.protect_from_cancel(() => remove_live_project(tmp))
  let root = mounted_lsp_project(project, tmp)
  let library = "pub fn project_answer() -> Int { let mut count = 3; count }\n"
  let prefix = "pub fn sample() -> Int { project_"
  let sample = prefix + "answer() }\n"
  @fs.write_text(root + "/lib.mbt", library)
  @fs.write_text(root + "/sample.mbt", sample)
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [
    { name: "lib.mbt", kind: File, },
    { name: "sample.mbt", kind: File, },
  ])
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell, root~)
  defer studio.owner.dispose()
  studio.language_server = Some(executable)
  studio.activate("sample.mbt")
  let source = studio.documents["sample.mbt"]
  let caret = prefix.length()
  ignore(source.buffer.set_selections([(caret, caret)]))
  let replay = LifecycleReplay::new(studio)
  ignore(replay.focus_editor())
  assert_eq(source.buffer.selection_range(), (caret, caret))
  assert_false(source.dirty())
  run(replay, caret, library)
  assert_eq(source.buffer.text(), sample)
  assert_false(source.dirty())
  assert_eq(@fs.read_text(root + "/sample.mbt"), sample)
}

///|
async fn open_live_problems(replay : LifecycleReplay) -> Unit {
  replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
  assert_true(replay.node("Project problems").role is ModalDialog)
  wait_live_navigation(replay, "lib.mbt E0015", () => {
    replay
    .nodes()
    .any(n => {
      n.role is ListOption(_, true) &&
      n.label.contains("lib.mbt") &&
      n.label.contains("E0015")
    })
  })
}

///|
async fn preview_live_quick_fix(replay : LifecycleReplay) -> AxNode {
  replay.key(47U, modifiers=@engine.mod_ctrl, chars=".")
  wait_live_navigation(replay, "Remove unused mutability", () => {
    replay.nodes().any(n => n.label.contains("Remove unused mutability"))
  })
  assert_true(replay.node("Quick fix").role is ModalDialog)
  let apply = replay.node("Apply fix")
  assert_true(apply.role is Button)
  apply
}

///|
async test "Studio project problems jump to count and quick fix applies one undoable buffer edit" {
  with_live_problems((replay, caret, library) => {
    let s = replay.studio
    open_live_problems(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    let target = s.documents[s.path]
    let editor = replay.node("Code editor")
    assert_true(editor.focused)
    assert_eq(target.buffer.buffer().selected_text(), "count")
    ignore(preview_live_quick_fix(replay))
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    replay.assert_editor_focus(editor)
    assert_eq(target.buffer.text(), library)
    assert_false(target.dirty())
    assert_false(target.buffer.can_undo())
    let apply = preview_live_quick_fix(replay)
    assert_eq(@fs.read_text(s.root + "/lib.mbt"), library)
    assert_true(replay.press(apply))
    replay.frame()
    replay.assert_editor_focus(editor)
    assert_eq(
      target.buffer.text(),
      "pub fn project_answer() -> Int { let count = 3; count }\n",
    )
    assert_true(target.dirty())
    assert_eq(@fs.read_text(s.root + "/lib.mbt"), library)
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    assert_eq(target.buffer.text(), library)
    assert_false(target.dirty())
    replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
    assert_eq(s.path, "sample.mbt")
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
    assert_true(replay.node("Code editor").focused)
    assert_eq(@fs.read_text(s.root + "/lib.mbt"), library)
  })
}

///|
async test "Studio project problems Escape and stale results leave the editor and history unchanged" {
  with_live_problems((replay, caret, library) => {
    let s = replay.studio
    let editor = replay.node("Code editor")
    fn assert_no_jump() -> Unit raise {
      assert_eq(s.path, "sample.mbt")
      assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
      assert_true(s.documents.get("lib.mbt") is None)
      assert_true(s.back.is_empty() && s.forward.is_empty())
    }
    open_live_problems(replay)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    replay.assert_editor_focus(editor)
    assert_no_jump()
    open_live_problems(replay)
    let path = s.root + "/lib.mbt"
    let changed = library + "// external edit\n"
    @fs.write_text(path, changed)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_no_jump()
    assert_eq(@fs.read_text(path), changed)
  })
}

///|
async test "Studio quick fix refuses a file changed on disk after preview" {
  with_live_problems((replay, _, library) => {
    let s = replay.studio
    open_live_problems(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    let target = s.documents[s.path]
    let apply = preview_live_quick_fix(replay)
    assert_false(target.buffer.can_undo())
    let path = s.root + "/lib.mbt"
    let changed = library + "// edited after preview\n"
    @fs.write_text(path, changed)
    assert_true(replay.press(apply))
    replay.frame()
    assert_eq(target.buffer.text(), library)
    assert_false(target.dirty())
    assert_false(target.buffer.can_undo())
    assert_eq(@fs.read_text(path), changed)
  })
}

///|
async test "Studio project problems filter and clear a corrected unsaved draft diagnostic" {
  with_live_problems((replay, _, _) => {
    let s = replay.studio
    let source = s.documents["sample.mbt"]
    let path = s.root + "/sample.mbt"
    let saved = @fs.read_text(path)
    fn insert(text : String) -> Unit raise {
      replay.key(@engine.key_code_synthetic_ime, chars=text, interps=[
        InsertText(-1, 0, text),
      ])
    }
    let start = "pub fn sample() -> Int { ".length()
    let end = start + "project_answer()".length()
    ignore(source.buffer.set_selections([(start, end)]))
    replay.frame()
    insert("true")
    assert_eq(source.buffer.text(), "pub fn sample() -> Int { true }\n")
    assert_true(source.dirty())
    replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
    assert_true(replay.node("Project problems").role is ModalDialog)
    insert("sample.mbt")
    wait_live_navigation(replay, "sample.mbt E4014", () => {
      replay
      .nodes()
      .any(n => {
        n.role is ListOption(_, true) &&
        n.label.contains("sample.mbt") &&
        n.label.contains("E4014")
      })
    })
    assert_false(
      replay
      .nodes()
      .any(n => n.role is ListOption(_, _) && n.label.contains("lib.mbt")),
    )
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "sample.mbt")
    assert_true(replay.node("Code editor").focused)
    assert_eq(source.buffer.buffer().selected_text(), "true")
    assert_eq(@fs.read_text(path), saved)
    insert("42")
    assert_eq(source.buffer.text(), "pub fn sample() -> Int { 42 }\n")
    // Wait for the sibling warning before checking the filtered empty list.
    open_live_problems(replay)
    insert("sample.mbt")
    assert_true(replay.node("Project problems").role is ModalDialog)
    assert_false(replay.nodes().any(n => n.role is ListOption(_, _)))
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_true(source.dirty())
    assert_eq(@fs.read_text(path), saved)
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
  })
}

///|
async test "Studio project problems and quick fix preserve UTF-16 offsets after an emoji" {
  with_live_problems((replay, _, _) => {
    let s = replay.studio
    let path = s.root + "/lib.mbt"
    let prefix = "pub fn project_answer() -> Int { let _ = \"😀\"; let mut "
    let library = prefix + "count = 3; count }\n"
    @fs.write_text(path, library)
    open_live_problems(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    let target = s.documents[s.path]
    let start = prefix.length()
    assert_eq(
      target.buffer.selection_range(),
      (start, start + "count".length()),
    )
    assert_eq(target.buffer.buffer().selected_text(), "count")
    let apply = preview_live_quick_fix(replay)
    let preview = replay.nodes()
    assert_true(
      preview.any(n => {
        n.label.has_prefix("−  ") &&
        n.label.contains("\"😀\"; let mut count = 3; count }")
      }),
    )
    assert_true(
      preview.any(n => {
        n.label.has_prefix("+  ") &&
        n.label.contains("\"😀\"; let count = 3; count }")
      }),
    )
    assert_eq(target.buffer.text(), library)
    assert_true(replay.press(apply))
    replay.frame()
    assert_eq(
      target.buffer.text(),
      "pub fn project_answer() -> Int { let _ = \"😀\"; let count = 3; count }\n",
    )
    assert_true(target.dirty())
    assert_eq(@fs.read_text(path), library)
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    assert_eq(target.buffer.text(), library)
    assert_false(target.dirty())
    assert_eq(@fs.read_text(path), library)
  })
}
