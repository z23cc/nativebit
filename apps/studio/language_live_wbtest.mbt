///|
async fn pump_live_language(
  session : LanguageSession,
  phase : String,
  ready : () -> Bool,
  timeout_ms~ : Int64 = 15_000L,
) -> Unit {
  let deadline = @async.now() + timeout_ms
  while session.active() && @async.now() < deadline {
    session.pump()
    guard !session.inbox.offline else {
      fail(session.status.peek() + " during " + phase)
    }
    if ready() {
      return
    }
    @async.sleep(10)
  }
  fail("moon-lsp did not finish " + phase)
}

///|
/// Opt in with a prepared module containing sample.mbt and a separate lib.mbt
/// that defines pub fn project_answer() -> Int { 42 }.
async test "Studio live moon-lsp diagnoses drafts and completes a sibling symbol" {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    !executable.is_empty() &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(root) &&
    !root.is_empty() else {
    return
  }
  assert_true(executable.has_prefix("/"))
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  defer scope.dispose()
  let driver = @signal.SceneDriver::new(graph)
  let prefix = "pub fn sample() -> Int { "
  let editor = @widgets.CodeEditor::new(
    driver,
    scope,
    prefix + "\"wrong\" }\n",
    language=MoonBit,
  )
  let session = LanguageSession::new(
    scope, editor, executable, root, "sample.mbt",
  )
  defer session.close()
  let assist = session.assist
  fn has_type_error(actual : String) -> Bool {
    assist
    .diagnostics()
    .any(issue => {
      issue.severity is Error &&
      issue.message.contains("Int") &&
      issue.message.contains(actual)
    })
  }
  pump_live_language(session, "unsaved type error", () => {
    has_type_error("String")
  })
  let partial = prefix + "project_ans"
  fn request_answer() -> Unit raise {
    assert_true(editor.buffer().set_text(partial + "() }\n", dirty=true))
    let at = partial.length()
    ignore(editor.set_selections([(at, at)]))
    assert_eq(editor.selection_range(), (at, at))
    session.pump()
    ignore(assist.complete())
    session.pump()
  }
  request_answer()
  pump_live_language(session, "pending completion", () => {
    session.sent is Some(_)
  })
  assert_true(session.deadline > @host.host_now_ns() + 30_000_000_000UL)
  assert_true(editor.buffer().set_text(prefix + "true }\n", dirty=true))
  pump_live_language(session, "edit during completion", () => {
    has_type_error("Bool")
  })
  assert_true(assist.completions().is_empty())
  assert_eq(editor.text(), prefix + "true }\n")
  request_answer()
  pump_live_language(
    session,
    "cross-file completion",
    () => assist.completions().contains("project_answer"),
    timeout_ms=60_000L,
  )
  assert_true(session.completion_ready)
  assert_true(assist.cancel_completion())
  ignore(assist.complete())
  session.pump()
  assert_true(session.deadline <= @host.host_now_ns() + 10_000_000_000UL)
  pump_live_language(session, "warm completion", () => {
    assist.completions().contains("project_answer")
  })
  for _ in 0..<assist.completions().length() {
    if assist.completions()[assist.completion_index()] == "project_answer" {
      break
    }
    assert_true(assist.next_completion())
  }
  assert_true(assist.accept_completion())
  assert_eq(editor.text(), prefix + "project_answer() }\n")
  // Edits hide old diagnostics immediately. Keep pumping for the server's update.
  pump_live_language(session, "corrected draft", () => !session.active())
  assert_true(assist.diagnostics().is_empty())
}

///|
async test "Studio mounted field routes Ctrl+Space to project and returns to editing" {
  guard @env.get_env_var("NATIVEBIT_TEST_MOON_LSP") is Some(executable) &&
    @env.get_env_var("NATIVEBIT_TEST_LSP_ROOT") is Some(root) else {
    return
  }
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [{ name: "sample.mbt", kind: File, }])
  let shell = Shell::new()
  defer shell.stream.dispose()
  let studio = studio_for_test(tree, shell, root~)
  defer studio.owner.dispose()
  studio.language_server = Some(executable)
  studio.activate("sample.mbt")
  let prefix = "pub fn sample() -> Int { "
  let (replay, editor) = replay_editor_tools(
    studio,
    prefix + "project_ans() }\n",
    prefix.length(),
    "project_ans",
  )
  replay.key(@engine.vk_right, interps=[Selector(@engine.sel_move_right)])
  replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
  let deadline = @async.now() + 60_000L
  while !replay.nodes().any(node => node.label == "Completions") &&
        @async.now() < deadline {
    @async.sleep(15)
    replay.frame()
  }
  assert_true(replay.node("project_answer").role is ListOption(_, true))
  replay.key(@engine.vk_return, chars="\r", interps=[
    Selector(@engine.sel_insert_newline),
  ])
  replay.assert_editor_focus(editor)
  assert_eq(
    studio.documents[studio.path].buffer.text(),
    prefix + "project_answer() }\n",
  )
}

///|
async test "Studio missing language server keeps Ctrl+Space working and goes idle" {
  with_save_fixture(studio => {
    studio.language_server = Some(studio.root + "/missing")
    let (replay, _) = replay_editor_tools(studio, "ret", 0, "ret")
    replay.key(@engine.vk_right, interps=[Selector(@engine.sel_move_right)])
    replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
    assert_true(replay.node("return").role is ListOption(_, true))
    replay.key(@engine.vk_escape)
    replay.frame()
    assert_false(studio.driver.needs_frame())
  })
}
