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
  { ..studio_for_test(tree, shell), root, }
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
