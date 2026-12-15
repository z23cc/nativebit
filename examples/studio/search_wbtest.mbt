///|
async fn finish_project_search(studio : Studio) -> Unit {
  studio.search.due = 1UL
  for _ in 0..<250 {
    ignore(studio.pump_search())
    if !studio.search.active() {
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
