///|
async fn with_language_peer(
  mode : String,
  run : async (LifecycleReplay) -> Unit,
) -> Unit {
  with_save_fixture(native_toolbar=true, studio => {
    defer studio.owner.dispose()
    let exe = studio.root + "/server.py"
    @fs.write_text(
      exe,
      @fs.read_text("studio/language_fixture.py"),
      permission=0o700,
    )
    @fs.write_text(studio.root + "/mode", mode)
    studio.language_server = Some(exe)
    let (replay, _) = replay_editor_tools(
      studio, "project_ans", 0, "project_ans",
    )
    replay.key(@engine.vk_right, interps=[Selector(@engine.sel_move_right)])
    run(replay)
  })
}

///|
async fn wait_language(
  replay : LifecycleReplay,
  ready : async () -> Bool,
) -> Unit {
  // Keep the cold process handshake within Studio's startup budget. The
  // interaction deadline starts after initialize, even for a queued shortcut.
  let session = replay.studio.language.unwrap()
  let startup = @async.now() + 10_000L
  while !session.workspace.initialized && !session.inbox.offline {
    if ready() {
      return
    }
    guard @async.now() < startup else {
      fail("Language peer initialization timed out: " + session.status.peek())
    }
    @async.sleep(10)
    replay.frame()
  }
  let deadline = @async.now() + 5000L
  while !ready() {
    guard @async.now() < deadline else {
      fail("Language peer interaction timed out: " + session.status.peek())
    }
    @async.sleep(10)
    replay.frame()
  }
}

///|
async fn request_delayed(replay : LifecycleReplay) -> Unit {
  replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
  wait_language(replay, () => @fs.exists(replay.studio.root + "/sent"))
}

///|
async test "Find autofocus revokes a delayed completion before Return" {
  with_language_peer("find", replay => {
    request_delayed(replay)
    replay.key(3U, modifiers=@engine.mod_meta, chars="f")
    assert_true(replay.nodes().any(n => n.label == "Find" && n.focused))
    @fs.write_text(replay.studio.root + "/release", "")
    wait_language(replay, () => @fs.exists(replay.studio.root + "/responded"))
    replay.frame()
    assert_true(replay.nodes().any(n => n.label == "Find" && n.focused))
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_eq(
      replay.studio.documents[save_test_path].buffer.text(),
      "project_ans",
    )
  })
}

///|
async test "Retry supersedes a silent request immediately with or without Escape" {
  for cancel in [false, true] {
    with_language_peer("stall", replay => {
      request_delayed(replay)
      if cancel {
        replay.key(@engine.vk_escape)
        assert_false(replay.studio.driver.needs_frame())
      }
      replay.key(@engine.vk_space, modifiers=@engine.mod_ctrl, chars=" ")
      wait_language(replay, () => {
        replay.nodes().any(n => n.label == "project_answer")
      })
      assert_true(replay.node("project_answer").role is ListOption(_, true))
    })
  }
}

///|
async test "An idle editor detects peer exit without any user input" {
  with_language_peer("exit", replay => {
    wait_language(replay, () => {
      replay.nodes().any(n => n.label == "MoonBit · checked")
    })
    assert_false(replay.studio.driver.needs_frame())
    @fs.write_text(replay.studio.root + "/release", "")
    wait_language(replay, () => {
      replay.studio.driver.needs_frame() ||
      replay.nodes().any(n => n.label.contains("local only"))
    })
    replay.frame()
    assert_true(replay.nodes().any(n => n.label.contains("local only")))
    assert_false(replay.studio.driver.needs_frame())
  })
}
