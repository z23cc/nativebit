///|
async test "Studio checks all 16 unsaved MoonBit buffers and clears sibling errors after correction" {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    !executable.is_empty() &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(project) &&
    !project.is_empty() else {
    return
  }
  let tmp = @fs.tmpdir(prefix="studio workspace scale")
  defer @async.protect_from_cancel(() => remove_live_project(tmp))
  let root = mounted_lsp_project(project, tmp)
  let disk : Map[String, String] = {
    "lib.mbt": "pub fn project_answer() -> Int { 42 }\n",
  }
  let callers = Array::makei(15, i => {
    let path = if i == 0 { "sample.mbt" } else { "caller\{i}.mbt" }
    // RC3 can coalesce identical diagnostics at the same range across files.
    let prefix = "pub fn caller\{i}() -> Int { " + " ".repeat(i * 2)
    disk[path] = prefix + "project_answer() }\n"
    (path, prefix)
  })
  let entries : Array[@filetree.Entry] = []
  for name, text in disk {
    @fs.write_text(root + "/" + name, text)
    entries.push({ name, kind: File, })
  }
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", entries)
  let shell = Shell::new()
  defer shell.stream.dispose()
  let s = studio_for_test(tree, shell, root~)
  defer s.owner.dispose()
  s.language_server = Some(executable)
  s.language_drafts = true
  s.activate("lib.mbt")
  let library = s.documents["lib.mbt"].buffer.buffer()
  assert_true(
    library.set_text("pub fn draft_answer() -> Bool { true }\n", dirty=true),
  )
  for (path, prefix) in callers {
    s.activate(path)
    let editor = s.documents[path].buffer.buffer()
    assert_true(editor.set_text(prefix + "draft_answer() }\n", dirty=true))
  }
  s.activate("sample.mbt")
  let replay = LifecycleReplay::new(s)
  ignore(replay.focus_editor())
  fn open_problems() -> Unit raise {
    replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
    assert_true(replay.node("Project problems").role is ModalDialog)
  }
  open_problems()
  wait_live_navigation(replay, "15 caller diagnostics", () => {
    s.language.unwrap().problems.rows.peek().length() == callers.length()
  })
  let rows = s.language.unwrap().problems.rows.peek()
  for (path, prefix) in callers {
    assert_true(
      rows.any(row => {
        row.path == path &&
        row.issue.start == prefix.length() &&
        row.item.title.contains("E4014")
      }),
      msg=path,
    )
  }
  replay.key(@engine.vk_escape, interps=[Selector(@engine.sel_cancel_operation)])
  s.send(PreviousBuffer)
  replay.frame()
  assert_eq(s.path, "lib.mbt")
  assert_true(
    library.set_text("pub fn draft_answer() -> Int { 43 }\n", dirty=true),
  )
  s.send(NextBuffer)
  replay.frame()
  assert_eq(s.path, "sample.mbt")
  open_problems()
  wait_live_navigation(replay, "corrected workspace check", () => {
    let panel = s.language.unwrap().problems
    !panel.pending && panel.status.peek() == "No reported problems"
  })
  assert_true(s.language.unwrap().problems.rows.peek().is_empty())
  for path, text in disk {
    assert_true(s.documents[path].dirty(), msg=path)
    assert_eq(@fs.read_text(root + "/" + path), text)
  }
}
