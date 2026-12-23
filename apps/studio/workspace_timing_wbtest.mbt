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
/// The hover response follows the peer's snapshot of all text sent since launch.
async fn workspace_snapshot(
  replay : LifecycleReplay,
  expected : Json,
) -> String {
  replay.key(@engine.vk_f12, modifiers=@engine.mod_shift)
  wait_language(replay, () => replay.nodes().any(n => n.label == "fn newer()"))
  let body = @fs.read_text(replay.studio.root + "/snapshot")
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
    let client = studio.language.unwrap().client.unwrap()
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
    let client = studio.language.unwrap().client.unwrap()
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
