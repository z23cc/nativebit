///|
async fn with_live_workspace(
  run : async (LifecycleReplay, Int32, Map[String, String]) -> Unit,
) -> Unit {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    !executable.is_empty() &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(project) &&
    !project.is_empty() else {
    return
  }
  let tmp = @fs.tmpdir(prefix="studio workspace")
  defer @fs.remove(tmp, recursive=true)
  let root = mounted_lsp_project(project, tmp)
  let prefix = "pub fn sample() -> Int { project_"
  let saved : Map[String, String] = {
    "sample.mbt": prefix + "answer() }\n",
    "lib.mbt": "pub fn project_answer() -> Int { 42 }\n",
    "other.mbt": "pub fn other() -> Int { project_answer() }\n",
  }
  for path, text in saved {
    @fs.write_text(root + "/" + path, text)
  }
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [
    { name: "lib.mbt", kind: File, },
    { name: "other.mbt", kind: File, },
    { name: "sample.mbt", kind: File, },
  ])
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell, root~)
  defer studio.owner.dispose()
  studio.language_server = Some(executable)
  studio.language_drafts = true
  studio.activate("sample.mbt")
  let caret = prefix.length()
  ignore(studio.documents["sample.mbt"].buffer.set_selections([(caret, caret)]))
  let replay = LifecycleReplay::new(studio)
  ignore(replay.focus_editor())
  run(replay, caret, saved)
  for path, text in saved {
    assert_eq(@fs.read_text(root + "/" + path), text)
  }
}

///|
async test "Studio F2 drafts support a sibling problem jump, quick fix, undo and Back" {
  with_live_workspace((replay, caret, saved) => {
    let s = replay.studio
    let rename = preview_live_rename(replay, caret)
    assert_true(replay.press(rename))
    replay.frame()
    assert_eq(s.documents.length(), 3)
    for path, text in saved {
      let doc = s.documents[path]
      assert_eq(
        doc.buffer.text(),
        text.replace(old="project_answer", new="renamed_answer"),
      )
      assert_true(doc.dirty())
      assert_eq(@fs.read_text(s.root + "/" + path), text)
    }
    let source = s.documents["sample.mbt"]
    let target = s.documents["lib.mbt"]
    s.send(PickBuffer(target.key.to_uint()))
    replay.frame()
    assert_eq(s.path, "lib.mbt")
    let head = "pub fn renamed_answer() -> Int { "
    let start = head.length()
    ignore(target.buffer.set_selections([(start, start + 2)]))
    replay.frame()
    let body = "let _ = \"😀\"; let mut count = 3; count"
    replay.key(@engine.key_code_synthetic_ime, chars=body, interps=[
      InsertText(-1, 0, body),
    ])
    let draft = head + body + " }\n"
    assert_eq(target.buffer.text(), draft)
    s.send(PickBuffer(source.key.to_uint()))
    replay.frame()
    assert_eq(s.path, "sample.mbt")
    let origin = source.buffer.selection_range()
    open_live_problems(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    let editor = replay.node("Code editor")
    assert_true(editor.focused)
    let count = (head + "let _ = \"😀\"; let mut ").length()
    assert_eq(
      target.buffer.selection_range(),
      (count, count + "count".length()),
    )
    assert_eq(target.buffer.buffer().selected_text(), "count")
    let apply = preview_live_quick_fix(replay)
    assert_eq(target.buffer.text(), draft)
    assert_true(replay.press(apply))
    replay.frame()
    replay.assert_editor_focus(editor)
    assert_eq(target.buffer.text(), draft.replace(old="let mut", new="let"))
    assert_true(target.dirty())
    assert_eq(@fs.read_text(s.root + "/lib.mbt"), saved["lib.mbt"])
    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    assert_eq(target.buffer.text(), draft)
    assert_true(target.dirty())
    replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
    assert_eq(s.path, "sample.mbt")
    assert_eq(source.buffer.selection_range(), origin)
    assert_true(replay.node("Code editor").focused)
    for path in ["sample.mbt", "other.mbt"] {
      assert_eq(
        s.documents[path].buffer.text(),
        saved[path].replace(old="project_answer", new="renamed_answer"),
      )
      assert_true(s.documents[path].dirty())
    }
  })
}

///|
async test "Studio F12 selects the moved definition in a dirty sibling" {
  with_live_workspace((replay, caret, saved) => {
    let s = replay.studio
    s.send(Files(Activate(0), Some("lib.mbt")))
    replay.frame()
    assert_eq(s.path, "lib.mbt")
    let target = s.documents["lib.mbt"]
    let prefix = "// moved in the editor\n"
    let draft = prefix + saved["lib.mbt"]
    assert_true(target.buffer.buffer().set_text(draft, dirty=true))
    replay.frame()
    s.send(PickBuffer(s.documents["sample.mbt"].key.to_uint()))
    replay.frame()
    assert_eq(s.path, "sample.mbt")
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
    replay.key(@engine.vk_f12)
    wait_live_navigation(replay, "moved definition", () => s.path == "lib.mbt")
    let start = (prefix + "pub fn ").length()
    assert_eq(
      target.buffer.selection_range(),
      (start, start + "project_answer".length()),
    )
    assert_eq(target.buffer.buffer().selected_text(), "project_answer")
    assert_eq(target.buffer.text(), draft)
    assert_true(target.dirty())
    assert_true(replay.node("Code editor").focused)
  })
}
