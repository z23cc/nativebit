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
  defer @async.protect_from_cancel(() => remove_live_project(tmp))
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

///|
async test "Studio rejects a quick fix after an unrelated draft edit and undo" {
  with_live_workspace((replay, _, _) => {
    let s = replay.studio
    let other = s.open_document("other.mbt")
    let target = s.open_document("lib.mbt")
    s.documents["other.mbt"] = other
    s.documents["lib.mbt"] = target
    let unrelated = "pub fn other() -> Int { 1 }\n"
    let warning = "pub fn project_answer() -> Int { let mut count = 3; count }\n"
    assert_true(other.buffer.buffer().set_text(unrelated, dirty=true))
    assert_true(target.buffer.buffer().set_text(warning, dirty=true))
    replay.frame()
    open_live_problems(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    assert_eq(target.buffer.buffer().selected_text(), "count")
    let apply = preview_live_quick_fix(replay)
    assert_false(target.buffer.can_undo())
    // The modal owns keyboard input. Commit both background changes before
    // the next frame so the workspace sees the same text at Apply.
    let changed = unrelated + "// edited during preview\n"
    s.apply_editor(other, Edit(@engine.TextEditState::new(text=changed)))
    s.note_edit("other.mbt", other)
    assert_eq(other.buffer.text(), changed)
    s.apply_editor(other, Undo)
    s.note_edit("other.mbt", other)
    assert_eq(other.buffer.text(), unrelated)
    assert_true(replay.press(apply))
    replay.frame()
    assert_true(
      replay.nodes().any(n => n.label == "File changed · no fix applied"),
    )
    assert_eq(target.buffer.text(), warning)
    assert_true(target.dirty())
    assert_false(target.buffer.can_undo())
    assert_eq(other.buffer.text(), unrelated)
    assert_true(other.dirty())
  })
}

///|
async test "Studio disk index references refuse a dirty target from a clean origin" {
  with_live_workspace((replay, caret, saved) => {
    let s = replay.studio
    let origin = s.documents["sample.mbt"]
    let target = s.open_document("lib.mbt")
    s.documents["lib.mbt"] = target
    let draft = saved["lib.mbt"] + "// unsaved\n"
    assert_true(target.buffer.buffer().set_text(draft, dirty=true))
    replay.frame()
    assert_false(origin.dirty())
    assert_true(target.dirty())
    replay.key(@engine.vk_f12, modifiers=@engine.mod_ctrl)
    let title = "Project references · disk index"
    wait_live_navigation(replay, title, () => {
      replay.nodes().any(n => n.label == title && n.role is ModalDialog)
    })
    assert_true(replay.node("Filter by file or line").focused)
    assert_true(replay.node("lib.mbt:1:8").role is ListOption(_, true))
    assert_true(replay.node("other.mbt:1:25").role is ListOption(_, false))
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_true(
      replay.nodes().any(n => n.label == "Save the target before jumping"),
    )
    assert_eq(s.path, "sample.mbt")
    assert_eq(origin.buffer.selection_range(), (caret, caret))
    assert_false(origin.dirty())
    assert_true(s.back.is_empty() && s.forward.is_empty())
    assert_eq(target.buffer.text(), draft)
    assert_true(target.dirty())
  })
}

///|
async test "Each open package reports its own draft and keeps it on an editor switch" {
  for invalid in [true, false] {
    with_live_workspace((replay, _, _) => {
      let s = replay.studio
      let path = "nested/extra.mbt"
      @fs.mkdir(s.root + "/nested")
      @fs.write_text(s.root + "/nested/moon.pkg", "")
      let broken = "pub fn extra() -> Int { false }\n"
      let fixed = "pub fn extra() -> Int { 56789 }\n"
      let disk = if invalid { fixed } else { broken }
      @fs.write_text(s.root + "/" + path, disk)
      let extra = s.open_document(path)
      s.documents[path] = extra
      s.documents["lib.mbt"] = s.open_document("lib.mbt")
      assert_true(
        extra.buffer
        .buffer()
        .set_text(if invalid { broken } else { fixed }, dirty=true),
      )
      replay.frame()
      replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
      let session = s.language.unwrap()
      let panel = session.problems
      wait_live_navigation(replay, "nested package check", () => !panel.pending)
      if invalid {
        assert_true(
          panel.rows.peek() is [row] &&
          row.path == path &&
          row.item.title.contains("E4014"),
        )
      } else {
        assert_true(panel.rows.peek().is_empty())
        assert_eq(panel.status.peek(), "No reported problems")
      }
      let peer = session.workspace.client.unwrap()
      replay.key(@engine.vk_escape, interps=[
        Selector(@engine.sel_cancel_operation),
      ])
      s.send(PickBuffer(extra.key.to_uint()))
      replay.frame()
      let current = s.language.unwrap()
      assert_true(physical_equal(current.workspace.client.unwrap(), peer))
      assert_eq(current.status.peek(), "MoonBit · checked")
      ignore(replay.focus_editor())
      replay.key(@engine.vk_f8)
      if invalid {
        assert_eq(extra.buffer.buffer().selected_text(), "false")
      } else {
        assert_true(current.assist.diagnostics().is_empty())
        assert_eq(extra.buffer.buffer().selected_text(), "")
      }
      assert_eq(@fs.read_text(s.root + "/" + path), disk)
    })
  }
}
