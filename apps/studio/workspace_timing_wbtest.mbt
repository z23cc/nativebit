///|
async fn with_workspace_peer(
  run : async (LifecycleReplay) -> Unit,
  drafts~ : Bool = true,
  composing~ : Bool = false,
) -> Unit {
  with_save_fixture(native_toolbar=true, studio => {
    defer studio.owner.dispose()
    let exe = studio.root + "/server.py"
    @fs.write_text(
      exe,
      @fs.read_text("studio/language_fixture.py"),
      permission=0o700,
    )
    @fs.write_text(studio.root + "/mode", "workspace")
    studio.language_server = Some(exe)
    assert_false(studio.language_drafts)
    if drafts {
      studio.language_drafts = true
    }
    let sibling = @engine.TextEditState::new(text="sibling_draft")
    studio.send(
      Edit(
        save_test_other,
        Edit(
          if composing {
            sibling.apply_set_marked_text(-1, 0, 0, 2, "ni", [], multiline=true)
          } else {
            sibling
          },
        ),
      ),
    )
    @fs.write_text(studio.root + "/notes.txt", "notes")
    studio.documents["notes.txt"] = studio.open_document("notes.txt")
    studio.send(
      Edit("notes.txt", Edit(@engine.TextEditState::new(text="private"))),
    )
    let (replay, _) = replay_editor_tools(
      studio, "project_ans", 0, "project_ans",
    )
    replay.key(@engine.vk_right, interps=[Selector(@engine.sel_move_right)])
    run(replay)
  })
}

///|
/// Return the observed documents in the hover response, tying them to this request.
async fn workspace_snapshot(
  replay : LifecycleReplay,
  expected : Json,
) -> String {
  let session = replay.studio.language.unwrap()
  replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
  wait_language(replay, () => session.query is None)
  guard session.message() is Some(body) else { fail(session.status.peek()) }
  assert_true(replay.nodes().any(n => n.label == body), msg=body)
  guard @json.parse(body[:]) is [String(pid), String(path), documents] else {
    fail(body)
  }
  assert_eq(path, replay.studio.path)
  assert_eq(documents, expected)
  pid
}

///|
async test "Only opted-in peers receive committed MoonBit sibling drafts" {
  for drafts in [false, true] {
    with_workspace_peer(drafts~, composing=true, replay => {
      let other = replay.studio.documents[save_test_other].buffer
      assert_true(other.is_composing())
      assert_eq(other.text(), "sibling_draft")
      let expected : Json = if drafts {
        [["draft.mbt", "project_ans"], ["other.mbt", "sibling_draft"]]
      } else {
        [["draft.mbt", "project_ans"]]
      }
      ignore(workspace_snapshot(replay, expected))
      assert_true(other.is_composing())
    })
  }
}

///|
async test "Switching existing MoonBit drafts reuses the peer until window disposal" {
  with_workspace_peer(replay => {
    let studio = replay.studio
    let expected : Json = [
      ["draft.mbt", "project_ans"],
      ["other.mbt", "sibling_draft"],
    ]
    let pid = workspace_snapshot(replay, expected)
    for path in [save_test_other, save_test_path] {
      studio.send(PickBuffer(studio.documents[path].key.to_uint()))
      replay.frame()
      assert_eq(studio.path, path)
      ignore(replay.focus_editor())
      assert_eq(workspace_snapshot(replay, expected), pid)
    }
    let client = studio.language.unwrap().workspace.client.unwrap()
    assert_true(client.alive())
    studio.owner.dispose()
    assert_false(client.alive())
  })
}

///|
async test "Editing a sibling retires the peer before a queued definition can move the caret" {
  with_workspace_peer(replay => {
    let studio = replay.studio
    let source = studio.documents[save_test_path].buffer
    let pid = workspace_snapshot(replay, [
      ["draft.mbt", "project_ans"],
      ["other.mbt", "sibling_draft"],
    ])
    let client = studio.language.unwrap().workspace.client.unwrap()
    replay.key(@engine.vk_f12)
    wait_language(replay, () => @fs.exists(studio.root + "/sent"))
    @fs.write_text(studio.root + "/release", "")
    // Pumping a frame here would consume the old answer before the edit.
    let deadline = @async.now() + 5000L
    while !client.ready() && @async.now() < deadline {
      @async.sleep(10)
    }
    assert_true(client.ready())
    studio.send(
      Edit(save_test_other, Edit(@engine.TextEditState::new(text="changed"))),
    )
    wait_language(replay, () => {
      !client.alive() &&
      replay.nodes().any(n => n.label == "MoonBit · checked")
    })
    let next = workspace_snapshot(replay, [
      ["draft.mbt", "project_ans"],
      ["other.mbt", "changed"],
    ])
    assert_true(pid != next)
    assert_eq(studio.path, save_test_path)
    assert_eq(source.selection_range(), (11, 11))
    assert_true(studio.back.is_empty())
  })
}

///|
async test "Unversioned diagnostics with identical ranges stay distinct by URI" {
  with_workspace_peer(replay => {
    let s = replay.studio
    s.documents["notes.txt"].text.close()
    s.documents.remove("notes.txt")
    for i in 0..<14 {
      let path = "peer\{i}.mbt"
      @fs.write_text(s.root + "/" + path, "x\r\n")
      s.documents[path] = s.open_document(path)
    }
    @fs.write_text(s.root + "/same-range", "")
    replay.key(46U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="m")
    let panel = s.language.unwrap().problems
    wait_language(replay, () => {
      !panel.pending && panel.rows.peek().length() == 15
    })
    for path, _ in s.documents {
      if path != save_test_path {
        assert_true(
          panel.rows
          .peek()
          .any(row => {
            row.path == path && row.issue.start == 0 && row.issue.end == 1
          }),
        )
      }
    }
  })
}

///|
async test "Detached recovery and scratch are excluded, reopening the same text replaces the peer" {
  with_workspace_peer(replay => {
    let s = replay.studio
    s.documents["recovery.mbt"] = s.new_document(
      "detached",
      MoonBit,
      None,
      detached="old",
    )
    s.documents[""] = s.scratch()
    let expected : Json = [
      ["draft.mbt", "project_ans"],
      ["other.mbt", "sibling_draft"],
    ]
    let pid = workspace_snapshot(replay, expected)
    let old = s.documents[save_test_other]
    let next = s.open_document(save_test_other)
    ignore(next.buffer.buffer().set_text(old.buffer.text(), dirty=true))
    s.documents[save_test_other] = next
    old.text.close()
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_true(workspace_snapshot(replay, expected) != pid)
  })
}

///|
async test "A lookup retries a disconnected workspace without remounting the editor" {
  with_workspace_peer(replay => {
    let session = replay.studio.language.unwrap()
    let expected : Json = [
      ["draft.mbt", "project_ans"],
      ["other.mbt", "sibling_draft"],
    ]
    let pid = workspace_snapshot(replay, expected)
    session.workspace.client.unwrap().close()
    replay.frame()
    wait_language(replay, () => session.inbox.offline)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_true(workspace_snapshot(replay, expected) != pid)
    assert_false(session.inbox.offline)
  })
}

///|
async test "Late diagnostics during IME cancellation publish once composition ends" {
  for drafts in [false, true] {
    with_workspace_peer(drafts~, replay => {
      let studio = replay.studio
      let session = studio.language.unwrap()
      let editor = studio.documents[save_test_path].buffer
      replay.key(@engine.vk_f12)
      wait_language(replay, () => @fs.exists(studio.root + "/sent"))
      replay.key(0U, chars="a", interps=[SetMarkedText(-1, 0, 1, 0, "a", [])])
      assert_true(editor.is_composing())
      @fs.write_text(studio.root + "/release", "")
      // The peer can still have a message in the pipe when the batch arrives.
      wait_language(replay, () => {
        session.workspace.diagnostics.get(save_test_path) is Some([_]) &&
        !session.active()
      })
      assert_true(editor.is_composing())
      replay.key(@engine.key_code_synthetic_ime, interps=[InsertText(-1, 0, "")])
      assert_false(editor.is_composing())
      assert_eq(editor.text(), "project_ans")
      wait_language(replay, () => session.assist.diagnostics().length() == 1)
      replay.key(@engine.vk_f8)
      assert_eq(editor.selection_range(), (0, 11))
    })
  }
}
