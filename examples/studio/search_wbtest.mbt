///|
/// Async fixtures share the process-wide four-worker budget.
let search_slots : @async.Semaphore = @async.Semaphore(2)

///|
async fn finish_project_search(studio : Studio) -> Unit {
  search_slots.acquire()
  defer search_slots.release()
  studio.search.due = 1UL
  for _ in 0..<250 {
    ignore(studio.pump_search())
    if !studio.search.active() {
      assert_false(studio.search.status.contains("unavailable"))
      return
    }
    @async.sleep(8)
  }
  fail("timed out waiting for Studio project search")
}

///|
fn set_project_query(studio : Studio, text : String) -> Studio {
  update(studio, SearchEdit(@engine.TextEditState::new(text~)))
}

///|
async test "Studio search uses case-sensitive text from every open draft and excludes scratch" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    studio.documents[""] = Document::new(
      studio.allocate_key(),
      @editor.State::new("original in scratch"),
      None,
    )
    let studio = update(studio, Edit(save_test_path, SetQuery("original")))
    let studio = update(studio, Edit(save_test_path, SetReplacement("changed")))
    let studio = update(studio, Edit(save_test_path, ReplaceAll))
    let studio = update(
      studio,
      Edit(
        save_test_other,
        Edit(@engine.TextEditState::new(text="original Original\n")),
      ),
    )
    assert_eq(studio.path, save_test_path)
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_other].dirty())

    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "original")
    finish_project_search(studio)
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_other,
    ])
    assert_eq(studio.search.results[0].hit.start, 0)

    let studio = update(studio, SearchDismiss)
    let studio = update(studio, Edit(save_test_path, Undo))
    assert_false(studio.documents[save_test_path].dirty())
    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "original")
    finish_project_search(studio)
    let paths = studio.search.results.map(location => location.path)
    paths.sort()
    assert_eq(paths, [save_test_path, save_test_other])
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_other}"), "unrelated\n")
  })
}

///|
async test "Studio ignores search picks from an old query and cancels pending search on dismissal" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "unrelated")
    finish_project_search(studio)
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_other,
    ])
    let old_generation = studio.search.generation

    let studio = set_project_query(studio, "original")
    finish_project_search(studio)
    assert_true(studio.search.generation != old_generation)
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_path,
    ])
    let studio = update(studio, SearchPick(old_generation, 0))
    assert_true(studio.search.open)
    assert_eq(studio.path, save_test_path)

    let studio = set_project_query(studio, "unrelated")
    assert_true(studio.search.active())
    let studio = update(studio, SearchDismiss)
    assert_false(studio.search.open)
    assert_false(studio.search.active())
    ignore(studio.pump_search())
    assert_false(studio.search.open)
    assert_false(studio.search.active())
  })
}

///|
async test "Studio refuses to jump to a disk result that changed after search" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let relative = "unopened.mbt"
    let path = "\{studio.root}/\{relative}"
    @fs.write_text(path, "xx old-hit stuff\n")
    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "old-hit")
    finish_project_search(studio)
    assert_eq(studio.search.results.map(location => location.path), [relative])
    assert_true(studio.documents.get(relative) is None)
    @fs.write_text(path, "xx new-hit stuff\n")

    let studio = update(studio, SearchPick(studio.search.generation, 0))
    assert_eq(studio.path, save_test_path)
    assert_true(studio.documents.get(relative) is None)
    assert_true(studio.search.notice != "")
    assert_eq(@fs.read_text(path), "xx new-hit stuff\n")
  })
}

///|
async test "Studio project search opens a nested result with the keyboard and focuses its selection" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let relative = "nested/result.mbt"
    @fs.mkdir("\{studio.root}/nested")
    @fs.write_text("\{studio.root}/\{relative}", "seed\nFindMe\n  FindMe\n")
    assert_true(studio.documents.get(relative) is None)

    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    assert_true(
      runtime.apply_ax_action(Focus(replay.node("Code editor").packed_id)),
    )
    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(runtime.state().search.open)
    replay.key(@engine.key_code_synthetic_ime, chars="FindMe", interps=[
      InsertText(-1, 0, "FindMe"),
    ])
    finish_project_search(runtime.state())
    runtime.dispatch_msg(SearchChanged)
    assert_eq(runtime.state().search.results.map(location => location.path), [
      relative, relative,
    ])
    replay.frame([])

    replay.key(@engine.vk_down, interps=[Selector(@engine.sel_move_down)])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(runtime.state().search.open)
    assert_eq(runtime.state().path, relative)
    assert_eq(
      runtime.state().documents[relative].buffer.selection_range(),
      (14, 20),
    )
    assert_true(replay.node("Code editor").focused)

    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(runtime.state().search.open)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(runtime.state().search.open)
    assert_false(runtime.state().search.active())
    assert_eq(runtime.state().path, relative)
    assert_true(replay.node("Code editor").focused)
  })
}

///|
async test "Studio Files search reveals a hit in the active draft without replacing its undo history" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let studio = update(studio, Edit(save_test_path, SetQuery("original")))
    let studio = update(
      studio,
      Edit(save_test_path, SetReplacement("draft FindMe")),
    )
    let studio = update(studio, Edit(save_test_path, ReplaceAll))
    let key = studio.documents[save_test_path].key
    assert_true(studio.documents[save_test_path].dirty())
    assert_true(studio.documents[save_test_path].buffer.can_undo())

    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    let button = replay.node("Search project    ⇧⌘F")
    assert_true(runtime.apply_ax_action(Press(button.packed_id)))
    replay.frame([])
    assert_true(runtime.state().search.open)
    replay.key(@engine.key_code_synthetic_ime, chars="FindMe", interps=[
      InsertText(-1, 0, "FindMe"),
    ])
    finish_project_search(runtime.state())
    runtime.dispatch_msg(SearchChanged)
    replay.frame([])
    assert_eq(runtime.state().search.results.map(location => location.path), [
      save_test_path,
    ])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])

    assert_false(runtime.state().search.open)
    assert_eq(runtime.state().path, save_test_path)
    let doc = runtime.state().documents[save_test_path]
    assert_eq(doc.key, key)
    assert_eq(doc.buffer.text(), "draft FindMe\n")
    assert_eq(doc.buffer.selection_range(), (6, 12))
    assert_true(doc.buffer.can_undo())
    assert_true(replay.node("Code editor").focused)

    let shell = replay.node("Local shell command")
    assert_true(runtime.apply_ax_action(Focus(shell.packed_id)))
    replay.frame([])
    assert_true(replay.node("Local shell command").focused)
    let shell_text = runtime.state().command.edit.committed_text()
    let shell_pending = runtime.state().shell.pending
    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(runtime.state().search.open)
    finish_project_search(runtime.state())
    runtime.dispatch_msg(SearchChanged)
    replay.frame([])
    assert_eq(runtime.state().search.results.map(location => location.path), [
      save_test_path,
    ])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(runtime.state().search.open)
    assert_eq(runtime.state().path, save_test_path)
    assert_eq(
      runtime.state().documents[save_test_path].buffer.selection_range(),
      (6, 12),
    )
    assert_true(replay.node("Code editor").focused)
    assert_eq(runtime.state().command.edit.committed_text(), shell_text)
    assert_eq(runtime.state().shell.pending, shell_pending)

    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    let doc = runtime.state().documents[save_test_path]
    assert_eq(doc.buffer.text(), "original\n")
    assert_false(doc.dirty())
    assert_eq(@fs.read_text("\{studio.root}/\{save_test_path}"), "original\n")
  })
}

///|
async test "Studio project search caps the combined buffer and disk results at 200 hits" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let studio = edit_save_draft(studio, "needle\n")
    let relative = "many.mbt"
    @fs.write_text("\{studio.root}/\{relative}", "needle\n".repeat(220))
    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "needle")
    finish_project_search(studio)

    let results = studio.search.results
    assert_eq(results.length(), 200)
    assert_eq(results[0].path, save_test_path)
    assert_eq(results[199].path, relative)
    assert_eq(results[199].hit.start, 198 * 7)
    assert_true(studio.search.status.contains("Result limit reached"))
    assert_false(studio.search.active())
  })
}

///|
async test "Studio blocks the project search button and action during editor and shell composition" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = LifecycleReplay::new(studio)
    let runtime = replay.runtime
    for label in ["Code editor", "Local shell command"] {
      assert_true(runtime.apply_ax_action(Focus(replay.node(label).packed_id)))
      replay.frame([])
      assert_true(replay.node(label).focused)
      let is_composing = fn() {
        if label == "Code editor" {
          runtime.state().documents[save_test_path].buffer.is_composing()
        } else {
          runtime.state().command.edit.has_marked()
        }
      }
      replay.key(0U, chars="a", interps=[SetMarkedText(-1, 0, 1, 0, "a", [])])
      assert_true(is_composing())
      assert_false(
        runtime.apply_ax_action(
          Press(replay.node("Search project    ⇧⌘F").packed_id),
        ),
      )
      assert_false(runtime.state().search.open)
      runtime.dispatch_msg(OpenSearch)
      replay.frame([])
      assert_false(runtime.state().search.open)
      assert_true(is_composing())

      replay.key(@engine.key_code_synthetic_ime, chars="a", interps=[
        InsertText(-1, 0, "a"),
      ])
      assert_false(is_composing())
      assert_true(
        runtime.apply_ax_action(
          Press(replay.node("Search project    ⇧⌘F").packed_id),
        ),
      )
      replay.frame([])
      assert_true(runtime.state().search.open)
      runtime.dispatch_msg(SearchDismiss)
      replay.frame([])
      assert_false(runtime.state().search.open)
    }
  })
}

///|
async test "Studio search shadows a case-renamed file while keeping distinct files with identical bytes" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let studio = edit_save_draft(studio, "replacement draft\n")
    assert_true(studio.documents[save_test_path].dirty())
    let intermediate = "\{studio.root}/rename-intermediate.mbt"
    let renamed = "\{studio.root}/Draft.mbt"
    @fs.rename("\{studio.root}/\{save_test_path}", intermediate)
    @fs.rename(intermediate, renamed)
    assert_eq(@fs.read_text(renamed), "original\n")

    let studio = update(studio, OpenSearch)
    let studio = set_project_query(studio, "original")
    finish_project_search(studio)
    assert_true(studio.search.results.is_empty())

    let studio = set_project_query(studio, "replacement draft")
    finish_project_search(studio)
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_path,
    ])

    let duplicate = "duplicate.mbt"
    @fs.write_text("\{studio.root}/\{duplicate}", "original\n")
    let studio = set_project_query(studio, "original")
    finish_project_search(studio)
    assert_eq(studio.search.results.map(location => location.path), [duplicate])
    assert_eq(
      studio.documents[save_test_path].buffer.text(),
      "replacement draft\n",
    )
    assert_eq(@fs.read_text(renamed), "original\n")
  })
}
