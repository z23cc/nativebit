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
    studio.documents[""] = studio.new_document(
      "original in scratch",
      PlainText,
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
    assert_true(replay.focus(replay.node("Code editor")))
    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(studio.search.open)
    replay.key(@engine.key_code_synthetic_ime, chars="FindMe", interps=[
      InsertText(-1, 0, "FindMe"),
    ])
    finish_project_search(studio)
    studio.send(SearchChanged)
    assert_eq(studio.search.results.map(location => location.path), [
      relative, relative,
    ])
    replay.frame()

    replay.key(@engine.vk_down, interps=[Selector(@engine.sel_move_down)])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(studio.search.open)
    assert_eq(studio.path, relative)
    assert_eq(studio.documents[relative].buffer.selection_range(), (14, 20))
    assert_true(replay.node("Code editor").focused)

    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(studio.search.open)
    replay.key(@engine.vk_escape, interps=[
      Selector(@engine.sel_cancel_operation),
    ])
    assert_false(studio.search.open)
    assert_false(studio.search.active())
    assert_eq(studio.path, relative)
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
    let button = replay.node("Search project    ⇧⌘F")
    assert_true(replay.press(button))
    replay.frame()
    assert_true(studio.search.open)
    replay.key(@engine.key_code_synthetic_ime, chars="FindMe", interps=[
      InsertText(-1, 0, "FindMe"),
    ])
    finish_project_search(studio)
    studio.send(SearchChanged)
    replay.frame()
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_path,
    ])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])

    assert_false(studio.search.open)
    assert_eq(studio.path, save_test_path)
    let doc = studio.documents[save_test_path]
    assert_eq(doc.key, key)
    assert_eq(doc.buffer.text(), "draft FindMe\n")
    assert_eq(doc.buffer.selection_range(), (6, 12))
    assert_true(doc.buffer.can_undo())
    assert_true(replay.node("Code editor").focused)

    let shell = replay.node("Local shell command")
    assert_true(replay.focus(shell))
    replay.frame()
    assert_true(replay.node("Local shell command").focused)
    let shell_text = studio.command.text()
    let shell_pending = studio.shell.pending
    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(studio.search.open)
    finish_project_search(studio)
    studio.send(SearchChanged)
    replay.frame()
    assert_eq(studio.search.results.map(location => location.path), [
      save_test_path,
    ])
    replay.key(@engine.vk_return, chars="\r", interps=[
      Selector(@engine.sel_insert_newline),
    ])
    assert_false(studio.search.open)
    assert_eq(studio.path, save_test_path)
    assert_eq(
      studio.documents[save_test_path].buffer.selection_range(),
      (6, 12),
    )
    assert_true(replay.node("Code editor").focused)
    assert_eq(studio.command.text(), shell_text)
    assert_eq(studio.shell.pending, shell_pending)

    replay.key(6U, modifiers=@engine.mod_meta, chars="z")
    let doc = studio.documents[save_test_path]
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
    for label in ["Code editor", "Local shell command"] {
      assert_true(replay.focus(replay.node(label)))
      replay.frame()
      assert_true(replay.node(label).focused)
      let is_composing = fn() {
        if label == "Code editor" {
          studio.documents[save_test_path].buffer.is_composing()
        } else {
          studio.command.is_composing()
        }
      }
      replay.key(0U, chars="a", interps=[SetMarkedText(-1, 0, 1, 0, "a", [])])
      assert_true(is_composing())
      assert_false(replay.press(replay.node("Search project    ⇧⌘F")))
      assert_false(studio.search.open)
      studio.send(OpenSearch)
      replay.frame()
      assert_false(studio.search.open)
      assert_true(is_composing())

      replay.key(@engine.key_code_synthetic_ime, chars="a", interps=[
        InsertText(-1, 0, "a"),
      ])
      assert_false(is_composing())
      assert_true(replay.press(replay.node("Search project    ⇧⌘F")))
      replay.frame()
      assert_true(studio.search.open)
      studio.send(SearchDismiss)
      replay.frame()
      assert_false(studio.search.open)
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

///|
async test "Studio Shift Cmd F opens project search with nothing focused" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = LifecycleReplay::new(studio)
    assert_false(studio.driver.scene().focused_id().is_present())
    replay.key(3U, modifiers=@engine.mod_meta | @engine.mod_shift, chars="f")
    assert_true(studio.search.open)
  })
}

///|
async fn open_many_results(studio : Studio) -> LifecycleReplay {
  @fs.write_text("\{studio.root}/many.mbt", "needle\n".repeat(150))
  let replay = LifecycleReplay::new(studio)
  studio.send(OpenSearch)
  replay.frame()
  replay.key(@engine.key_code_synthetic_ime, chars="needle", interps=[
    InsertText(-1, 0, "needle"),
  ])
  finish_project_search(studio)
  studio.send(SearchChanged)
  replay.frame()
  assert_eq(studio.search.results.length(), 150)
  assert_eq(studio.search.row, 0)
  replay
}

///|
fn LifecycleReplay::move_to_result(
  self : LifecycleReplay,
  row : Int32,
) -> AxNode raise {
  let search = self.studio.search
  for _ in search.row..<row {
    self.key(@engine.vk_down, interps=[Selector(@engine.sel_move_down)])
  }
  assert_eq(search.row, row)
  self.result_in_view(row)
}

///|
/// The button of result `row`, after checking that its row lies inside the results viewport.
fn LifecycleReplay::result_in_view(
  self : LifecycleReplay,
  row : Int32,
) -> AxNode raise {
  let hit = self.studio.search.results[row].hit
  let label = "many.mbt  ·  \{hit.line}:\{hit.column}  \{hit.preview}"
  let viewport = self.node("Search results").rect
  let nodes = self.nodes()
  // The row and its actionable child share the result label.
  let find = fn(role : @signal.AxRole) -> AxNode raise {
    guard nodes.search_by(n => n.label == label && n.role == role) is Some(i) else {
      fail("missing \{@debug.to_string(role)} for \{label}")
    }
    nodes[i]
  }
  let rect = find(Row).rect
  assert_true(rect.w > 0 && rect.h > 0)
  assert_true(
    rect.x >= viewport.x && rect.x + rect.w <= viewport.x + viewport.w,
  )
  assert_true(rect.y >= viewport.y)
  assert_true(rect.y + rect.h <= viewport.y + viewport.h)
  find(Button)
}

///|
async test "Studio search reveals distant selections and preserves manual scroll on terminal updates" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = open_many_results(studio)
    let scene = studio.driver.scene()
    let list = scene.find_unique_by_key(
      @widgets.part_key(0x5345415243480000UL, studio.search.generation),
    )
    replay.move_to_result(30) |> ignore
    let selected = scene.scroll_offset_d(list).unwrap()
    assert_true(selected.1 > 0)
    assert_true(scene.apply_scroll_request(list, 0, 56 * 80))
    replay.frame()
    let manual = scene.scroll_offset_d(list).unwrap()
    assert_eq(manual.1, 56 * 80)
    assert_true(
      manual.1 > selected.1 + replay.node("Search results").rect.h.to_double(),
    )
    studio.send(TerminalChanged)
    replay.frame()
    assert_eq(studio.search.row, 30)
    assert_eq(scene.scroll_offset_d(list), Some(manual))

    let item = replay.move_to_result(31)
    assert_true(replay.press(item))
    replay.frame()
    assert_false(studio.search.open)
    assert_eq(studio.path, "many.mbt")
    assert_eq(
      studio.documents[studio.path].buffer.selection_range(),
      (31 * 7, 31 * 7 + 6),
    )
  })
}

///|
async test "Studio search keeps row nine visible after shrinking the window" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = open_many_results(studio)
    assert_eq(studio.height, 780)
    let initial = replay.node("Search results").rect
    studio.height = 420
    studio.touch()
    replay.frame()
    let resized = replay.node("Search results").rect
    assert_true(resized.h < initial.h)
    assert_true(resized.y >= 0 && resized.y + resized.h <= 420)
    replay.move_to_result(9) |> ignore
  })
}

///|
async test "Studio search keeps a selected row visible when the window shrinks after it" {
  with_save_fixture(studio => {
    defer studio.search.stop()
    let replay = open_many_results(studio)
    replay.move_to_result(9) |> ignore
    studio.height = 420
    studio.touch()
    replay.frame()
    assert_eq(studio.search.row, 9)
    replay.result_in_view(9) |> ignore
  })
}
