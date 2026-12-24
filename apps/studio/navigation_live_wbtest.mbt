///|
async fn with_live_navigation(
  run : async (LifecycleReplay, Int32) -> Unit,
  saved~ : Bool = false,
) -> Unit {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    !executable.is_empty() &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(project) &&
    !project.is_empty() else {
    return
  }
  let tmp = @fs.tmpdir(prefix="studio navigation")
  defer @async.protect_from_cancel(() => remove_live_project(tmp))
  let root = mounted_lsp_project(project, tmp)
  let prefix = "pub fn sample() -> Int { project_"
  let draft = prefix + "answer() }\n"
  if saved {
    @fs.write_text(root + "/sample.mbt", draft)
    @fs.write_text(
      root + "/other.mbt",
      "pub fn other() -> Int { project_answer() }\n",
    )
  }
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
  let original = source.buffer.text()
  let library = @fs.read_text(root + "/lib.mbt")
  let caret = prefix.length()
  if !saved {
    assert_true(source.buffer.buffer().set_text(draft, dirty=true))
  }
  ignore(source.buffer.set_selections([(caret, caret)]))
  let replay = LifecycleReplay::new(studio)
  ignore(replay.focus_editor())
  assert_eq(source.buffer.selection_range(), (caret, caret))
  assert_eq(source.dirty(), !saved)
  run(replay, caret)
  assert_eq(studio.documents["sample.mbt"].buffer.text(), draft)
  assert_eq(studio.documents["sample.mbt"].dirty(), !saved)
  assert_eq(@fs.read_text(root + "/sample.mbt"), original)
  assert_eq(@fs.read_text(root + "/lib.mbt"), library)
}

///|
async fn wait_live_navigation(
  replay : LifecycleReplay,
  expected : String,
  timeout_ms~ : Int64 = 60_000L,
  ready : async () -> Bool,
) -> Unit {
  let deadline = @async.now() + timeout_ms
  while !ready() {
    guard @async.now() < deadline else {
      let status = match replay.studio.language {
        Some(session) => session.status.peek()
        None => "none"
      }
      fail("Timed out waiting for \{expected}, language service: \{status}")
    }
    @async.sleep(15)
    replay.frame()
  }
}

///|
async test "Studio F12 jumps from a draft and history restores the caret and definition" {
  with_live_navigation((replay, caret) => {
    let studio = replay.studio
    let draft = studio.documents["sample.mbt"].buffer.text()
    fn assert_definition() -> Unit raise {
      assert_eq(studio.path, "lib.mbt")
      let target = studio.documents[studio.path]
      assert_false(target.dirty())
      assert_eq(target.buffer.buffer().selected_text(), "project_answer")
      assert_true(replay.node("Code editor").focused)
    }
    replay.key(@engine.vk_f12)
    wait_live_navigation(replay, "lib.mbt", () => studio.path == "lib.mbt")
    assert_definition()
    replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
    assert_eq(studio.path, "sample.mbt")
    let source = studio.documents[studio.path]
    assert_eq(source.buffer.text(), draft)
    assert_eq(source.buffer.selection_range(), (caret, caret))
    assert_true(replay.node("Code editor").focused)
    replay.key(27U, modifiers=@engine.mod_ctrl | @engine.mod_shift, chars="_")
    assert_definition()
  })
}

///|
async test "Studio Shift+F12 exposes the sibling signature without moving editor focus" {
  with_live_navigation((replay, caret) => {
    let editor = replay.node("Code editor")
    replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
    let signature = "fn project_answer() -> Int"
    wait_live_navigation(replay, signature, () => {
      replay.nodes().any(node => node.label.contains(signature))
    })
    replay.assert_editor_focus(editor)
    assert_eq(replay.studio.path, "sample.mbt")
    assert_eq(
      replay.studio.documents["sample.mbt"].buffer.selection_range(),
      (caret, caret),
    )
  })
}

///|
async test "Studio F12 refuses a dirty target even when the definition range still matches" {
  with_live_navigation((replay, caret) => {
    let studio = replay.studio
    studio.send(Files(Activate(0), Some("lib.mbt")))
    replay.frame()
    assert_eq(studio.path, "lib.mbt")
    let target = studio.documents[studio.path]
    let draft = target.buffer.text() + "// unsaved\n"
    assert_true(target.buffer.buffer().set_text(draft, dirty=true))
    replay.frame()
    assert_true(target.dirty())
    studio.send(Files(Activate(0), Some("sample.mbt")))
    replay.frame()
    let editor = replay.focus_editor()
    assert_eq(studio.path, "sample.mbt")
    let source = studio.documents[studio.path]
    assert_eq(source.buffer.selection_range(), (caret, caret))
    replay.key(@engine.vk_f12)
    let message = "Save the target before jumping"
    wait_live_navigation(replay, message, () => {
      replay.nodes().any(node => node.label == message)
    })
    assert_eq(studio.path, "sample.mbt")
    assert_eq(source.buffer.selection_range(), (caret, caret))
    replay.assert_editor_focus(editor)
    assert_eq(studio.documents["lib.mbt"].buffer.text(), draft)
  })
}

///|
async test "Back skips a changed draft instead of applying an obsolete offset" {
  with_live_navigation((replay, _) => {
    let studio = replay.studio
    replay.key(@engine.vk_f12)
    wait_live_navigation(replay, "lib.mbt", () => studio.path == "lib.mbt")
    let source = studio.documents["sample.mbt"].buffer
    let saved = source.text()
    assert_true(source.buffer().set_text("// moved\n" + saved, dirty=true))
    let selection = source.selection_range()
    replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
    assert_eq(studio.path, "lib.mbt")
    assert_eq(source.selection_range(), selection)
    assert_true(studio.back.is_empty())
    assert_true(studio.forward.is_empty())
    assert_true(source.buffer().set_text(saved, dirty=true))
  })
}

///|
async test "F12 never selects a different symbol after the indexed sibling moved" {
  with_live_navigation((replay, caret) => {
    let studio = replay.studio
    replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
    wait_live_navigation(replay, "indexed signature", () => {
      replay.nodes().any(n => n.label.contains("fn project_answer"))
    })
    let path = studio.root + "/lib.mbt"
    let before = @fs.read_text(path)
    @fs.write_text(path, "pub fn another_symbol() -> Int { 43 }\n" + before)
    replay.key(@engine.vk_f12)
    wait_live_navigation(replay, "fresh definition or stale target notice", () => {
      studio.path == "lib.mbt" ||
      replay
      .nodes()
      .any(n => n.label == "Definition changed · check the target")
    })
    if studio.path == "lib.mbt" {
      assert_eq(
        studio.documents[studio.path].buffer.buffer().selected_text(),
        "project_answer",
      )
    } else {
      assert_eq(studio.path, "sample.mbt")
      assert_eq(
        studio.documents[studio.path].buffer.selection_range(),
        (caret, caret),
      )
      assert_true(studio.documents.get("lib.mbt") is None)
      assert_true(studio.back.is_empty() && studio.forward.is_empty())
    }
    @fs.write_text(path, before)
  })
}

///|
async fn open_live_references(replay : LifecycleReplay) -> Unit {
  replay.key(@engine.vk_f12, modifiers=@engine.mod_ctrl)
  wait_live_navigation(replay, "project references", () => {
    replay
    .nodes()
    .any(n => n.label == "Project references" && n.role is ModalDialog) ||
    replay.nodes().any(n => n.label == "No references in this project")
  })
  assert_true(replay.node("Project references").role is ModalDialog)
  assert_true(replay.node("Filter by file or line").focused)
}

///|
async test "Studio references include declarations, filter callers and preserve navigation history" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      let editor = replay.node("Code editor")
      open_live_references(replay)
      assert_false(s.can_search())
      assert_true(replay.node("lib.mbt:1:8").role is ListOption(_, true))
      assert_true(replay.node("other.mbt:1:25").role is ListOption(_, false))
      assert_true(replay.node("sample.mbt:1:26").role is ListOption(_, false))
      replay.key(@engine.vk_escape, interps=[
        Selector(@engine.sel_cancel_operation),
      ])
      replay.assert_editor_focus(editor)
      assert_true(s.can_search())
      assert_true(s.back.is_empty())
      open_live_references(replay)
      replay.key(@engine.key_code_synthetic_ime, chars="other", interps=[
        InsertText(-1, 0, "other"),
      ])
      assert_true(replay.node("other.mbt:1:25").role is ListOption(_, true))
      replay.key(@engine.vk_return, chars="\r", interps=[
        Selector(@engine.sel_insert_newline),
      ])
      assert_eq(s.path, "other.mbt")
      assert_true(replay.node("Code editor").focused)
      assert_eq(
        s.documents[s.path].buffer.buffer().selected_text(),
        "project_answer",
      )
      replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
      assert_eq(s.path, "sample.mbt")
      assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
      assert_eq(
        @fs.read_text(s.root + "/other.mbt"),
        "pub fn other() -> Int { project_answer() }\n",
      )
    },
    saved=true,
  )
}

///|
async test "Studio references never use disk positions for a dirty origin" {
  with_live_navigation((replay, caret) => {
    let s = replay.studio
    replay.key(@engine.vk_f12, modifiers=@engine.mod_ctrl)
    assert_true(
      replay
      .nodes()
      .any(n => n.label == "Save or reload this file before finding references"),
    )
    assert_true(s.language.unwrap().query is None)
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
  })
}

///|
async test "Studio rechecks a reference destination at activation" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      open_live_references(replay)
      let path = s.root + "/lib.mbt"
      let old = @fs.read_text(path)
      @fs.write_text(path, "pub fn another_symbol() -> Int { 43 }\n" + old)
      replay.key(@engine.vk_return)
      assert_eq(s.path, "sample.mbt")
      assert_true(s.back.is_empty())
      assert_true(s.documents.get("lib.mbt") is None)
      assert_true(
        replay.nodes().any(n => n.label == "Reference changed · search again"),
      )
      assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
      @fs.write_text(path, old)
    },
    saved=true,
  )
}

///|
async test "Reference selection refuses an origin edited externally with results open" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      open_live_references(replay)
      let path = s.root + "/sample.mbt"
      let saved = @fs.read_text(path)
      @fs.write_text(path, "// changed\n" + saved)
      replay.key(@engine.vk_return)
      assert_true(
        replay.nodes().any(n => n.label == "Source changed · search again"),
      )
      assert_eq(s.path, "sample.mbt")
      assert_true(s.back.is_empty())
      assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
      assert_eq(@fs.read_text(path), "// changed\n" + saved)
      @fs.write_text(path, saved)
    },
    saved=true,
  )
}

///|
async fn find_live_project_answer(replay : LifecycleReplay) -> Unit {
  replay.key(17U, modifiers=@engine.mod_meta, chars="t")
  assert_true(replay.node("Project symbols").role is ModalDialog)
  assert_true(replay.node("Search symbols").focused)
  let query = "project_answer"
  replay.key(@engine.key_code_synthetic_ime, chars=query, interps=[
    InsertText(-1, 0, query),
  ])
  let label = "pub fn project_answer · lib.mbt:1"
  wait_live_navigation(replay, label, () => {
    replay.nodes().any(n => n.label == label && n.role is ListOption(_, true))
  })
}

///|
async test "Studio Cmd+T jumps to the symbol name and Back restores the draft caret" {
  with_live_navigation((replay, caret) => {
    let s = replay.studio
    find_live_project_answer(replay)
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(s.path, "lib.mbt")
    assert_eq(
      s.documents[s.path].buffer.buffer().selected_text(),
      "project_answer",
    )
    assert_true(replay.node("Code editor").focused)
    replay.key(27U, modifiers=@engine.mod_ctrl, chars="-")
    assert_eq(s.path, "sample.mbt")
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
    assert_true(replay.node("Code editor").focused)
  })
}

///|
async test "Escape from project symbols restores editor focus without navigating" {
  with_live_navigation((replay, caret) => {
    let s = replay.studio
    let editor = replay.node("Code editor")
    find_live_project_answer(replay)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    replay.assert_editor_focus(editor)
    assert_eq(s.path, "sample.mbt")
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
    assert_true(s.back.is_empty() && s.forward.is_empty())
  })
}

///|
async test "Studio refuses a project symbol replaced after search results appeared" {
  with_live_navigation((replay, caret) => {
    let s = replay.studio
    find_live_project_answer(replay)
    let path = s.root + "/lib.mbt"
    let old = @fs.read_text(path)
    @fs.write_text(path, "pub fn another_symbol() -> Int { 43 }\n")
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_true(
      replay.nodes().any(n => n.label == "Symbol changed · search again"),
    )
    assert_eq(s.path, "sample.mbt")
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
    assert_true(s.documents.get("lib.mbt") is None)
    assert_true(s.back.is_empty() && s.forward.is_empty())
    @fs.write_text(path, old)
  })
}

///|
fn assert_live_rename_unchanged(s : Studio, caret : Int32) -> Unit raise {
  assert_eq(s.path, "sample.mbt")
  assert_eq(s.documents.length(), 1)
  let source = s.documents[s.path]
  assert_eq(
    source.buffer.text(),
    "pub fn sample() -> Int { project_answer() }\n",
  )
  assert_eq(source.buffer.selection_range(), (caret, caret))
  assert_false(source.dirty())
  assert_false(source.buffer.can_undo())
}

///|
async fn preview_live_rename(replay : LifecycleReplay, caret : Int32) -> AxNode {
  replay.key(@engine.vk_f2)
  assert_true(replay.node("Rename symbol").role is ModalDialog)
  let input = replay.node("New name")
  assert_true(input.focused)
  assert_eq(input.value, "")
  let name = "renamed_answer"
  replay.key(@engine.key_code_synthetic_ime, chars=name, interps=[
    InsertText(-1, 0, name),
  ])
  let apply = "Apply to buffers"
  assert_false(replay.nodes().any(n => n.label == apply))
  replay.key(@engine.vk_return, chars="\r", interps=[
    Selector(@engine.sel_insert_newline),
  ])
  // Two fresh servers answer in turn, and Studio gives each up to 55 seconds.
  let phase = replay.studio.language.unwrap().rename.phase
  wait_live_navigation(replay, "rename", timeout_ms=120_000L, () => {
    !(phase.peek() is Pending(_))
  })
  if phase.peek() is Prompt(reason) {
    fail("Studio ended the rename: " + reason)
  }
  replay.frame()
  assert_live_rename_unchanged(replay.studio, caret)
  assert_true(replay.node(apply).role is Button)
  replay.node(apply)
}

///|
async test "Studio F2 previews before applying three drafts with independent editor undo" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      let editor = replay.node("Code editor")
      let files = ["sample.mbt", "lib.mbt", "other.mbt"]
      let saved : Map[String, String] = Map([])
      for path in files {
        saved[path] = @fs.read_text(s.root + "/" + path)
      }
      ignore(preview_live_rename(replay, caret))
      replay.key(@engine.vk_escape, interps=[
        Selector(@engine.sel_cancel_operation),
      ])
      replay.assert_editor_focus(editor)
      assert_live_rename_unchanged(s, caret)
      let apply = preview_live_rename(replay, caret)
      for path in files {
        assert_eq(@fs.read_text(s.root + "/" + path), saved[path])
      }
      assert_true(replay.press(apply))
      replay.frame()
      assert_eq(s.documents.length(), 3)
      for path in files {
        let doc = s.documents[path]
        assert_eq(
          doc.buffer.text(),
          saved[path].replace(old="project_answer", new="renamed_answer"),
        )
        assert_true(doc.dirty())
        assert_true(doc.buffer.can_undo())
        assert_eq(@fs.read_text(s.root + "/" + path), saved[path])
      }
      for path in files {
        let doc = s.documents[path]
        s.send(PickBuffer(doc.key.to_uint()))
        replay.frame()
        assert_eq(s.path, path)
        assert_true(replay.node("Code editor").focused)
        assert_true(doc.dirty())
        replay.key(6U, modifiers=@engine.mod_meta, chars="z")
        assert_eq(doc.buffer.text(), saved[path])
        assert_false(doc.dirty())
      }
    },
    saved=true,
  )
}

///|
async test "Studio F2 aborts the whole rename when an unopened caller changes after preview" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      let apply = preview_live_rename(replay, caret)
      let path = s.root + "/other.mbt"
      let changed = @fs.read_text(path) + "// external edit\n"
      @fs.write_text(path, changed)
      assert_true(replay.press(apply))
      replay.frame()
      assert_live_rename_unchanged(s, caret)
      assert_eq(@fs.read_text(path), changed)
    },
    saved=true,
  )
}

///|
async test "Studio F2 refuses a dirty origin before opening rename" {
  with_live_navigation((replay, caret) => {
    let s = replay.studio
    let editor = replay.node("Code editor")
    replay.key(@engine.vk_f2)
    assert_false(replay.nodes().any(n => n.label == "Rename symbol"))
    replay.assert_editor_focus(editor)
    assert_true(s.language.unwrap().query is None)
    assert_eq(s.documents.length(), 1)
    assert_eq(s.documents[s.path].buffer.selection_range(), (caret, caret))
  })
}

///|
async test "Studio F2 rejects a stale reply even when the old range still spells the symbol" {
  with_live_navigation(
    (replay, caret) => {
      let s = replay.studio
      let session = s.language.unwrap()
      replay.key(@engine.vk_f2)
      let name = "good_name"
      replay.key(@engine.key_code_synthetic_ime, chars=name, interps=[
        InsertText(-1, 0, name),
      ])
      replay.key(@engine.vk_return, chars="\r", interps=[
        Selector(@engine.sel_insert_newline),
      ])
      wait_live_navigation(replay, "rename request", () => {
        (session.query is Some(q) && q.id is Some(_)) ||
        !(session.rename.phase.peek() is Pending(_))
      })
      assert_true(session.rename.phase.peek() is Pending(_))
      // A replay frame would poll the reply before the external edit.
      let client = session.workspace.client.unwrap()
      let deadline = @async.now() + 12_000L
      while !client.ready() && @async.now() < deadline {
        @async.sleep(50)
      }
      assert_true(client.ready())
      let path = s.root + "/other.mbt"
      let changed = "// previously called    project_answer()\n" +
        @fs.read_text(path)
      @fs.write_text(path, changed)
      wait_live_navigation(replay, "rename response", () => {
        !(session.rename.phase.peek() is Pending(_))
      })
      assert_true(session.rename.phase.peek() is Prompt(_))
      assert_false(replay.nodes().any(n => n.label == "Apply to buffers"))
      assert_live_rename_unchanged(s, caret)
      assert_eq(@fs.read_text(path), changed)
    },
    saved=true,
  )
}
