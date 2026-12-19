///|
fn assert_committed_view(actual : State, committed : State) -> Unit raise {
  assert_true(actual.page == committed.page)
  assert_eq(actual.rows, committed.rows)
  assert_eq(actual.query, committed.query)
  assert_eq(actual.grid.selected_key, committed.grid.selected_key)
}

///|
fn Rig::finish_search(self : Rig, committed : State) -> Int32 raise {
  for frames in 0..<40 {
    let state = self.s()
    if state.search is None {
      return frames
    }
    assert_committed_view(state, committed)
    assert_true(self.driver().needs_frame())
    self.tick()
  }
  fail("Explorer search did not finish within 40 frames")
}

///|
// Elm: Runtime replaces pending search and commits the 100006-line scan only once
test "Runtime replaces pending search and commits the 100006-line scan only once" {
  let replay = rig(initial=initial_state())
  replay.click(replay.visible_row(0))
  replay.key(@engine.vk_end)
  let _ = replay.visible_row(99_999)
  let before = replay.s()
  let before = { ..before, rows: before.rows.copy(), }
  assert_eq(before.docs.map(doc => doc.lines.length()), [100_000, 3, 3])

  replay.search("INFO", settle=false)
  assert_true(replay.s().search is Some(_))
  assert_committed_view(replay.s(), before)
  replay.tick()
  assert_true(replay.s().search is Some(_))
  assert_committed_view(replay.s(), before)
  let _ = replay.visible_row(99_999)

  replay.edit_search("Snapshot saved", settle=false)
  replay.key(
    @engine.vk_return,
    interps=[Selector(@engine.sel_insert_newline)],
    settle=false,
  )
  assert_true(replay.s().search is Some(job) && job.query == "Snapshot saved")
  let frames = replay.finish_search(before)
  assert_true(frames >= 24, msg="search scanned more than 4096 rows per frame")
  let done = replay.s()
  assert_true(done.page is Matches)
  assert_eq(done.query, "Snapshot saved")
  assert_eq(done.rows, Array::makei(16_667, i => 3 + 6 * i))
  assert_eq(done.grid.selected_key, Some(4UL))
  replay.tick(settle=true)
  let _ = replay.node(StaticText, "16667 matches")
  let first = replay.visible_row(0, at_top=true)
  assert_eq(
    first.label,
    "Selected · session.log · 4 · INFO    Snapshot saved",
  )
  replay.tick()
  assert_true(replay.s().search is None)
  assert_committed_view(replay.s(), done)
  assert_false(replay.driver().needs_frame())
}

///|
// Elm: Runtime Cancel search and Escape keep the last committed results
test "Runtime Cancel search and Escape keep the last committed results" {
  let replay = rig(initial=initial_state())
  let before = replay.s()
  replay.search("Cache expired", settle=false)
  let _ = replay.finish_search(before)
  replay.tick(settle=true)
  let committed = replay.s()
  let committed = { ..committed, rows: committed.rows.copy(), }
  assert_eq(committed.rows, [stride + 1])

  for escape in [false, true] {
    replay.search("INFO", settle=false)
    let cancel = replay.node(Button, "Cancel search")
    assert_true(replay.s().search is Some(_))
    assert_committed_view(replay.s(), committed)
    let _ = replay.node(StaticText, "1 match")
    if escape {
      replay.key(@engine.vk_escape)
    } else {
      replay.click(cancel)
    }
    assert_true(replay.s().search is None)
    assert_committed_view(replay.s(), committed)
    let _ = replay.node(Button, "Search")
  }
}

///|
// Elm: Runtime Clear, import Begin and page navigation abandon pending search
test "Runtime Clear, import Begin and page navigation abandon pending search" {
  let replay = rig(initial=initial_state())
  replay.search("INFO", settle=false)
  assert_true(replay.s().search is Some(_))
  replay.click(replay.node(Button, "Clear"))
  assert_true(replay.s().search is None)
  assert_true(replay.s().page is File)
  assert_eq(replay.s().query, "")
  assert_eq(replay.node(TextField, "Search files").value, "")

  replay.search("INFO", settle=false)
  assert_true(replay.s().search is Some(_))
  replay.send(begin_import(1, 2))
  replay.tick(settle=true)
  let importing = replay.s()
  assert_true(importing.search is None)
  assert_true(importing.batch is Some(_))
  assert_true(importing.page is File)
  assert_eq(importing.rows.length(), 100_000)
  assert_eq(importing.query, "")
  replay.send(import_error(1, "Cancelled"))
  replay.tick(settle=true)

  replay.search("INFO", settle=false)
  assert_true(replay.s().search is Some(_))
  replay.click(replay.node(Tab(false), "Settings"))
  assert_true(replay.s().search is None)
  assert_true(replay.s().page is Settings)
  assert_true(replay.s().rows.is_empty())
  assert_eq(replay.s().query, "")
}

///|
// Elm: Runtime matches Unicode across the UTF-16 frame budget and finishes short searches in one step
test "Runtime matches Unicode across the UTF-16 frame budget and finishes short searches in one step" {
  // The first slice ends between the surrogate halves of the matching rocket.
  let long = "🚀".repeat(65_535) + "x🚀段 tail"
  let replay = rig(
    initial=with_files(initial_state(), [
      ("unicode.log", long + "\n🛸段\n🚀段\n🚀單"),
    ]),
  )
  let before = replay.s()
  replay.search("🚀段", settle=false)
  assert_true(replay.s().search is Some(_))
  let _ = replay.finish_search(before)
  assert_eq(replay.s().query, "🚀段")
  assert_eq(replay.s().rows, [0, 2])
  replay.tick(settle=true)

  replay.send(begin_import(1, 1))
  replay.send(import_file(1, "short.log", "alpha\n段🚀\nbeta"))
  replay.tick(settle=true)
  replay.search("段🚀", settle=false)
  let done = replay.s()
  assert_true(done.search is None)
  assert_true(done.page is Matches)
  assert_eq(done.rows, [1])
  assert_eq(done.query, "段🚀")
}

///|
// Elm: Explorer KMP agrees with String.contains per line across adjacent files
test "Explorer KMP agrees with String.contains per line across adjacent files" {
  let initial = with_files(initial_state(), [
    ("first.log", "abababac\nabab\nac\nababac ababac\nabab"),
    ("second.log", "ac\nzzababac"),
  ])
  let query = "ababac"
  let expected = []
  for file, doc in initial.docs {
    for row, line in doc.lines {
      if line.contains(query) {
        expected.push(file * stride + row)
      }
    }
  }
  let done = advance_search(start_search(initial, query))
  assert_true(done.search is None)
  assert_eq(done.rows, expected)
}
