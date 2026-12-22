///|
async fn with_recovery_fixture(run : async (Studio, String) -> Unit) -> Unit {
  let state_dir = @fs.tmpdir(prefix="nativebit-studio-recovery")
  defer @fs.remove(state_dir, recursive=true)
  with_save_fixture(studio => run(studio, "\{state_dir}/drafts.json"))
}

///|
fn studio_after_restart(root : String, shell : Shell) -> Studio raise {
  let tree = @filetree.Tree::new()
  complete_listing(tree, "", [
    { name: save_test_path, kind: File, },
    { name: save_test_other, kind: File, },
  ])
  studio_for_test(tree, shell, root~)
}

///|
async fn with_recovery_session(
  studio : Studio,
  path : String,
  run : async (Studio) -> Unit,
) -> Unit {
  studio.enable_recovery(path)
  defer studio.recovery.dispose()
  run(studio)
}

///|
fn assert_recovered_draft(
  studio : Studio,
  path : String,
  text : String,
  conflict~ : Bool = false,
) -> Unit raise {
  guard studio.documents.get(path) is Some(doc) else {
    fail("missing recovered draft \{path}")
  }
  assert_eq(doc.buffer.text(), text)
  assert_true(doc.dirty())
  assert_eq(doc.conflict, conflict)
}

///|
async test "Studio typing schedules recovery and invalidates a pending close" {
  with_recovery_fixture((studio, recovery_path) => {
    with_recovery_session(studio, recovery_path, studio => {
      let replay = LifecycleReplay::new(studio)
      assert_true(replay.focus(replay.node("Code editor")))
      let doc = studio.documents[save_test_path]
      assert_false(doc.dirty())
      assert_eq(studio.recovery.due, 0UL)
      replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
      assert_eq(doc.buffer.text(), "original\nx")
      assert_true(doc.dirty())
      assert_true(studio.recovery.due != 0UL)

      // Model a close pending before the modal mounts. A mounted modal traps typing.
      studio.request_close(save_test_path)
      assert_eq(studio.pending_close, Some(save_test_path))
      replay.key(16U, chars="y", interps=[InsertText(-1, 0, "y")])
      assert_eq(doc.buffer.text(), "original\nxy")
      assert_true(studio.pending_close is None)
    })
  })
}

///|
async test "Studio restarts with two committed drafts and the previous active draft" {
  with_recovery_fixture((studio, recovery_path) => {
    with_recovery_session(studio, recovery_path, studio => {
      let studio = edit_save_draft(studio, "first committed draft\n")
      studio.activate(save_test_other)
      let studio = update(
        studio,
        Edit(
          save_test_other,
          Edit(@engine.TextEditState::new(text="second committed draft\n")),
        ),
      )
      assert_true(studio.flush_recovery())
      let composing = @engine.TextEditState::new(
        text="second committed draft\n",
      ).apply_set_marked_text(-1, 0, 0, 2, "ni", [], multiline=true)
      let studio = update(studio, Edit(save_test_other, Edit(composing)))
      assert_true(studio.documents[save_test_other].buffer.is_composing())
      ignore(studio.flush_recovery())
    })

    let shell = Shell::new()
    defer shell.stream.dispose()
    let reopened = studio_after_restart(studio.root, shell)
    with_recovery_session(reopened, recovery_path, reopened => {
      assert_eq(reopened.recovery.warning, "")
      assert_eq(reopened.path, save_test_other)
      assert_recovered_draft(
        reopened, save_test_path, "first committed draft\n",
      )
      assert_recovered_draft(
        reopened, save_test_other, "second committed draft\n",
      )
      assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
      assert_eq(
        @fs.read_text("\{studio.root}/\{save_test_other}"),
        "unrelated\n",
      )
    })
  })
}

///|
async test "Studio retires checkpoints after saving or explicitly discarding a draft" {
  with_recovery_fixture((studio, recovery_path) => {
    with_recovery_session(studio, recovery_path, studio => {
      let studio = edit_save_draft(studio, "saved after checkpoint\n")
      studio.activate(save_test_other)
      let studio = update(
        studio,
        Edit(
          save_test_other,
          Edit(@engine.TextEditState::new(text="discarded after checkpoint\n")),
        ),
      )
      assert_true(studio.flush_recovery())

      let studio = update(studio, CloseBuffer(save_test_other))
      assert_true(studio.documents.get(save_test_other) is Some(_))
      let studio = update(studio, DiscardAndClose(save_test_other))
      assert_true(studio.documents.get(save_test_other) is None)

      studio.activate(save_test_path)
      let studio = update(studio, Save(save_test_path))
      assert_false(studio.documents[save_test_path].dirty())
      assert_true(studio.flush_recovery())
    })

    let shell = Shell::new()
    defer shell.stream.dispose()
    let reopened = studio_after_restart(studio.root, shell)
    with_recovery_session(reopened, recovery_path, reopened => {
      assert_eq(reopened.recovery.warning, "")
      assert_true(reopened.documents.get(save_test_path) is None)
      assert_true(reopened.documents.get(save_test_other) is None)
      assert_eq(
        @fs.read_text("\{studio.root}/\{save_test_path}"),
        "saved after checkpoint\n",
      )
      assert_eq(
        @fs.read_text("\{studio.root}/\{save_test_other}"),
        "unrelated\n",
      )
    })
  })
}

///|
priv enum RecoveryDiskChange {
  Edited
  Replaced
  Deleted
}

///|
async fn check_recovery_disk_change(change : RecoveryDiskChange) -> Unit {
  with_recovery_fixture((studio, recovery_path) => {
    let disk_path = "\{studio.root}/\{save_test_path}"
    with_recovery_session(studio, recovery_path, studio => {
      let studio = edit_save_draft(studio, "local crash draft\n")
      assert_true(studio.flush_recovery())
    })
    let external = match change {
      Edited => {
        let text = "edited on disk\n"
        @fs.write_text(disk_path, text)
        text
      }
      Replaced => {
        let replacement = "\{studio.root}/replacement.mbt"
        @fs.write_text(replacement, "original\n")
        @fs.rename(replacement, disk_path)
        "original\n"
      }
      Deleted => {
        @fs.remove(disk_path)
        "recreated on disk\n"
      }
    }

    let shell = Shell::new()
    defer shell.stream.dispose()
    let reopened = studio_after_restart(studio.root, shell)
    with_recovery_session(reopened, recovery_path, reopened => {
      assert_eq(reopened.path, save_test_path)
      assert_recovered_draft(
        reopened,
        save_test_path,
        "local crash draft\n",
        conflict=true,
      )
      let reopened = update(reopened, Save(save_test_path))
      assert_recovered_draft(
        reopened,
        save_test_path,
        "local crash draft\n",
        conflict=true,
      )
      if change is Deleted {
        assert_false(@fs.exists(disk_path))
        let reopened = update(reopened, Reload(save_test_path))
        let reopened = update(reopened, ConfirmReload(save_test_path))
        assert_recovered_draft(
          reopened,
          save_test_path,
          "local crash draft\n",
          conflict=true,
        )
        assert_false(@fs.exists(disk_path))
        @fs.write_text(disk_path, external)
      } else {
        assert_eq(@fs.read_text(disk_path), external)
      }
      let reopened = update(reopened, Reload(save_test_path))
      assert_true(reopened.documents[save_test_path].confirm_reload)
      assert_recovered_draft(
        reopened,
        save_test_path,
        "local crash draft\n",
        conflict=true,
      )
      let reopened = update(reopened, ConfirmReload(save_test_path))
      let doc = reopened.documents[save_test_path]
      assert_eq(doc.buffer.text(), external)
      assert_false(doc.dirty())
      assert_false(doc.conflict)
      assert_eq(@fs.read_text(disk_path), external)
    })
  })
}

///|
async test "Studio recovery blocks saving over a file edited on disk" {
  check_recovery_disk_change(Edited)
}

///|
async test "Studio recovery detects an atomic replacement with identical text" {
  check_recovery_disk_change(Replaced)
}

///|
async test "Studio recovery keeps a deleted file's draft until disk reload succeeds" {
  check_recovery_disk_change(Deleted)
}

///|
async test "Studio preserves a malformed recovery payload" {
  with_recovery_fixture((studio, recovery_path) => {
    let malformed = "{"
    {
      let store = @files.DraftStore::open(studio.root, recovery_path)
      defer store.dispose()
      store.save(malformed)
    }

    with_recovery_session(studio, recovery_path, studio => {
      assert_true(studio.recovery.warning != "")
      assert_eq(studio.documents[save_test_path].buffer.text(), "original\n")
      let studio = edit_save_draft(studio, "edit after malformed snapshot\n")
      ignore(studio.flush_recovery())
    })

    let store = @files.DraftStore::open(studio.root, recovery_path)
    defer store.dispose()
    assert_eq(store.load(), Some(malformed))
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
  })
}

///|
async test "Studio leaves recovery ownership with the first session" {
  with_recovery_fixture((studio, recovery_path) => {
    let shell = Shell::new()
    defer shell.stream.dispose()
    with_recovery_session(studio, recovery_path, studio => {
      let studio = edit_save_draft(studio, "first session draft\n")
      assert_true(studio.flush_recovery())

      let secondary = studio_after_restart(studio.root, shell)
      with_recovery_session(secondary, recovery_path, secondary => {
        assert_true(secondary.recovery.warning != "")
        assert_true(secondary.documents.get(save_test_path) is None)
        secondary.activate(save_test_path)
        let secondary = edit_save_draft(secondary, "second session draft\n")
        ignore(secondary.flush_recovery())
      })
    })

    let reopened = studio_after_restart(studio.root, shell)
    with_recovery_session(reopened, recovery_path, reopened => {
      assert_eq(reopened.recovery.warning, "")
      assert_recovered_draft(reopened, save_test_path, "first session draft\n")
      assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    })
  })
}

///|
async fn with_quit_checkpoint(
  run : async (Studio, String, String) -> Unit,
) -> Unit {
  with_recovery_fixture((studio, fixture_path) => {
    let state_dir = fixture_path + ".state"
    let displaced = fixture_path + ".displaced"
    @fs.mkdir(state_dir, permission=0o700)
    with_recovery_session(studio, "\{state_dir}/drafts.json", studio => {
      let studio = edit_save_draft_with_history(studio)
      assert_true(studio.documents[save_test_path].dirty())
      assert_true(studio.flush_recovery())
      @fs.rename(state_dir, displaced)
      run(studio, state_dir, displaced)
    })
  })
}

///|
fn discard_draft_and_quit(studio : Studio) -> Studio raise {
  let studio = update(studio, CloseWindow)
  assert_eq(studio.pending_close, Some(save_test_path))
  update(studio, DiscardAndClose(save_test_path))
}

///|
fn assert_quit_waits_for_recovery(studio : Studio) -> Unit raise {
  assert_true(studio.recovery.exit_warning)
  assert_false(studio.exit_ready)
}

///|
async test "Studio quit waits after a failed discard checkpoint and retries when writes return" {
  with_quit_checkpoint((studio, state_dir, displaced) => {
    let studio = discard_draft_and_quit(studio)
    assert_quit_waits_for_recovery(studio)
    let studio = update(studio, RetryRecovery)
    assert_quit_waits_for_recovery(studio)

    let stale = @fs.read_binary("\{displaced}/drafts.json")
    @fs.rename(displaced, state_dir)
    let studio = update(studio, RetryRecovery)
    assert_false(studio.recovery.exit_warning)
    assert_true(studio.exit_ready)
    let file = "\{state_dir}/drafts.json"
    if @fs.exists(file) {
      let cleared = @fs.read_binary(file)
      assert_true(cleared != stale)
    }
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
  })
}

///|
async test "Studio explicitly leaves the previous checkpoint after a failed quit write" {
  with_quit_checkpoint((studio, state_dir, displaced) => {
    let studio = discard_draft_and_quit(studio)
    assert_quit_waits_for_recovery(studio)
    let stale = @fs.read_binary("\{displaced}/drafts.json")

    let studio = update(studio, LeaveRecovery)
    assert_true(studio.exit_ready)
    @fs.rename(displaced, state_dir)
    assert_eq(@fs.read_binary("\{state_dir}/drafts.json"), stale)
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
  })
}

///|
async test "Studio quit after undo to clean waits when the old checkpoint cannot be retired" {
  with_quit_checkpoint((studio, state_dir, displaced) => {
    let studio = update(studio, Edit(save_test_path, Undo))
    let doc = studio.documents[save_test_path]
    assert_false(doc.dirty())
    assert_eq(doc.buffer.text(), "original\n")

    let studio = update(studio, CloseWindow)
    assert_quit_waits_for_recovery(studio)
    @fs.rename(displaced, state_dir)
    let studio = update(studio, RetryRecovery)
    assert_false(studio.recovery.exit_warning)
    assert_true(studio.exit_ready)
  })
}

///|
async test "Studio checkpoints a composition committed exactly as shown" {
  with_recovery_fixture((studio, path) => {
    with_recovery_session(studio, path, studio => {
      let replay = LifecycleReplay::new(studio)
      assert_true(replay.focus(replay.node("Code editor")))
      let editor = studio.documents[save_test_path].buffer
      replay.key(0U, chars="あ", interps=[
        SetMarkedText(-1, 0, 1, 0, "あ", []),
      ])
      assert_true(editor.is_composing())
      assert_eq(editor.buffer().state().text, "original\nあ")
      assert_eq(editor.text(), "original\n")
      assert_eq(studio.recovery.due, 0UL)
      replay.key(0U, chars="あ", interps=[InsertText(-1, 0, "あ")])
      assert_false(editor.is_composing())
      assert_eq(editor.text(), "original\nあ")
      assert_true(studio.recovery.due != 0UL)
    })
  })
}

///|
async test "Studio checkpoints drafts and drains the shell while hidden without submitting frames" {
  with_recovery_fixture((studio, path) => {
    with_recovery_session(studio, path, studio => {
      let service = @files.Service::new(studio.root)
      defer service.dispose()
      let replay = LifecycleReplay::new(
        studio,
        background=studio.background(service, smoke=false),
      )
      assert_true(replay.focus(replay.node("Code editor")))
      replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
      assert_true(studio.documents[save_test_path].dirty())
      assert_true(studio.recovery.due != 0UL)
      studio.driver.set_occluded(true)
      studio.recovery.due = 1UL
      let hidden_frame = fn() -> Unit raise {
        replay.now += 16_000_000UL
        studio.driver.set_frame_time_ns(replay.now)
        assert_true(
          replay.app.host.flush(replay.shaper) is Frame(Unchanged, None),
        )
      }
      hidden_frame()
      assert_eq(studio.recovery.due, 0UL)
      let saved = studio.recovery.store.unwrap().load().unwrap()
      let checkpoint : Checkpoint = @json.from_json(@json.parse(saved))
      assert_eq(checkpoint.drafts.length(), 1)
      assert_eq(checkpoint.drafts[0].path, save_test_path)
      assert_eq(checkpoint.drafts[0].text, "original\nx")

      // The echo of the command cannot itself satisfy the transcript check.
      studio.send(Submit("printf 'HIDDEN_%s\\n' OK"))
      for _ in 0..<250 {
        hidden_frame()
        if studio.shell.screen.transcript().contains("HIDDEN_OK") {
          return
        }
        @async.sleep(8)
      }
      fail("hidden shell did not report HIDDEN_OK")
    })
  })
}

///|
async test "Studio showing and clearing a recovery warning retains the focused editor" {
  with_save_fixture(studio => {
    let replay = LifecycleReplay::new(studio)
    let editor = replay.focus_editor()
    for warning in ["Recovery unavailable", ""] {
      studio.recovery.warning = warning
      studio.touch()
      replay.frame()
      assert_eq(
        replay.nodes().any(n => n.label == "Recovery unavailable"),
        warning != "",
      )
      replay.assert_editor_focus(editor)
    }
  })
}

///|
async test "Studio writes a due checkpoint via while_hidden after hiding retires a Retry frame" {
  with_recovery_fixture((studio, path) => {
    with_recovery_session(studio, path, studio => {
      let service = @files.Service::new(studio.root)
      defer service.dispose()
      let replay = LifecycleReplay::new(
        studio,
        background=studio.background(service, smoke=false),
      )
      assert_true(replay.focus(replay.node("Code editor")))
      replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
      assert_true(studio.recovery.due != 0UL)
      // The next edit's frame is answered Retry, then the window is hidden:
      // hiding retires the in-flight frame and reopens the write gate, so the
      // normal `while_hidden` background step writes the due checkpoint without
      // submitting a packet.
      let driver = studio.driver
      driver.push_host_key(Window, 16U, 0U, chars="y", interps=[
        InsertText(-1, 0, "y"),
      ])
      replay.now += 16_000_000UL
      driver.set_frame_time_ns(replay.now)
      assert_true(
        replay.app.host.flush(replay.shaper, submit=_ => Retry)
        is Frame(Staged(_), Some(Retry)),
      )
      driver.set_occluded(true)
      assert_false(driver.graph().is_write_gate_closed())
      assert_true(driver.staged_packet() is None)
      studio.recovery.due = 1UL
      replay.now += 16_000_000UL
      driver.set_frame_time_ns(replay.now)
      assert_true(
        replay.app.host.flush(replay.shaper) is Frame(Unchanged, None),
      )
      assert_false(driver.graph().is_write_gate_closed())
      assert_eq(studio.recovery.due, 0UL)
      let saved = studio.recovery.store.unwrap().load().unwrap()
      let checkpoint : Checkpoint = @json.from_json(@json.parse(saved))
      assert_eq(checkpoint.drafts.length(), 1)
      assert_eq(checkpoint.drafts[0].path, save_test_path)
      assert_eq(checkpoint.drafts[0].text, "original\nxy")
      assert_false(studio.checkpoint_unseen)

      // Shown again, the retired frame is freshly staged and accepted.
      driver.set_occluded(false)
      replay.now += 16_000_000UL
      driver.set_frame_time_ns(replay.now)
      assert_true(
        replay.app.host.flush(replay.shaper) is Frame(Staged(_), Some(Accepted)),
      )
      assert_false(driver.graph().is_write_gate_closed())
      assert_eq(studio.documents[save_test_path].buffer.text(), "original\nxy")
    })
  })
}

///|
async test "Studio writes a due checkpoint while a visible window holds a Retry frame" {
  with_recovery_fixture((studio, path) => {
    with_recovery_session(studio, path, studio => {
      let service = @files.Service::new(studio.root)
      defer service.dispose()
      let replay = LifecycleReplay::new(
        studio,
        background=studio.background(service, smoke=false),
      )
      assert_true(replay.focus(replay.node("Code editor")))
      replay.key(7U, chars="x", interps=[InsertText(-1, 0, "x")])
      assert_true(studio.recovery.due != 0UL)
      // The next edit's frame stays visible and in flight under Retry, keeping
      // the write gate shut so background frames cannot flush the checkpoint.
      let driver = studio.driver
      driver.push_host_key(Window, 16U, 0U, chars="y", interps=[
        InsertText(-1, 0, "y"),
      ])
      replay.now += 16_000_000UL
      driver.set_frame_time_ns(replay.now)
      assert_true(
        replay.app.host.flush(replay.shaper, submit=_ => Retry)
        is Frame(Staged(_), Some(Retry)),
      )
      studio.recovery.due = 1UL
      for _ in 0..<3 {
        replay.now += 16_000_000UL
        driver.set_frame_time_ns(replay.now)
        assert_true(
          replay.app.host.flush(replay.shaper, submit=_ => Retry)
          is Frame(HeldForRetry, Some(Retry)),
        )
      }
      assert_true(driver.graph().is_write_gate_closed())
      assert_eq(studio.recovery.due, 1UL)

      // The window's turn writes it anyway while the Retry frame is held.
      studio.checkpoint_held()
      assert_eq(studio.recovery.due, 0UL)
      let saved = studio.recovery.store.unwrap().load().unwrap()
      let checkpoint : Checkpoint = @json.from_json(@json.parse(saved))
      assert_eq(checkpoint.drafts.length(), 1)
      assert_eq(checkpoint.drafts[0].path, save_test_path)
      assert_eq(checkpoint.drafts[0].text, "original\nxy")
      assert_true(studio.checkpoint_unseen)

      // Once the held Retry is accepted, the next writable frame clears checkpoint_unseen.
      replay.now += 16_000_000UL
      driver.set_frame_time_ns(replay.now)
      assert_true(
        replay.app.host.flush(replay.shaper)
        is Frame(HeldForRetry, Some(Accepted)),
      )
      replay.frame()
      assert_false(driver.graph().is_write_gate_closed())
      assert_false(studio.checkpoint_unseen)
      assert_eq(studio.documents[save_test_path].buffer.text(), "original\nxy")
    })
  })
}
