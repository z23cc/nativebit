///|
fn p64_sort_matches() -> State raise {
  let prefix = "hit " + "共同🚀".repeat(32)
  let long_prefix = prefix + "x".repeat(140_000)
  let suffixes = ["猫", "😀", "\u{e000}", "é", ""]
  let files = ["z.log", "same.log", "same.log", "文.log"]
  let files = Array::makei(files.length(), doc => {
    let lines = Array::makei(5_000, line => {
      prefix + suffixes[(line * 3 + (doc + 1) / 2) % suffixes.length()]
    })
    if doc == 1 || doc == 2 {
      lines[0] = long_prefix + suffixes[doc]
    }
    (files[doc], lines.join("\n"))
  })
  let initial = with_files(initial_state(), files)
  let initial = { ..initial, input: @base.TextInputModel::new(text="hit"), }
  let mut state = update(initial, Search)
  while frame_task(state) is Some(msg) {
    state = update(state, msg)
  }
  assert_true(state.page is Matches)
  assert_eq(state.rows.length(), 20_000)
  state
}

///|
fn p64_assert_committed_order(actual : State, committed : State) -> Unit raise {
  assert_eq(actual.grid.sort, committed.grid.sort)
  assert_eq(actual.rows, committed.rows)
}

///|
fn p64_assert_sorted(
  actual : State,
  committed : State,
  order : @base.DataGridSort,
) -> Unit raise {
  let expected = committed.rows.copy()
  expected.sort_by((a, b) => compare_rows(committed, order, a, b))
  assert_eq(actual.grid.sort, Some(order))
  assert_eq(actual.rows, expected)
  assert_true(actual.sort is None)
  assert_true(frame_task(actual) is None)
}

///|
fn p64_finish_sort(pending : State, committed : State) -> State raise {
  let mut state = pending
  let mut steps = 0
  while frame_task(state) is Some(msg) {
    assert_true(state.sort is Some(_))
    p64_assert_committed_order(state, committed)
    state = update(state, msg)
    steps += 1
    guard steps < 4096 else { fail("Explorer sort did not terminate") }
  }
  state
}

///|
fn p64_start_text_sort(state : State, committed : State) -> State raise {
  let pending = update(state, Table(ToggleSort(3UL)))
  assert_true(pending.sort is Some(_))
  p64_assert_committed_order(pending, committed)
  let pending = update(pending, frame_task(pending).unwrap())
  assert_true(pending.sort is Some(_))
  p64_assert_committed_order(pending, committed)
  pending
}

///|
test "large text sort can restart, reverse while pending, and keep the latest selection" {
  let start = p64_sort_matches()
  let committed = { ..start, rows: start.rows.copy(), }
  let pending = p64_start_text_sort(start, committed)
  let cancelled = update(pending, CancelSort)
  assert_true(cancelled.sort is None)
  assert_true(frame_task(cancelled) is None)
  p64_assert_committed_order(cancelled, committed)

  let restarted = p64_start_text_sort(cancelled, committed)
  let reversed = update(restarted, Table(ToggleSort(3UL)))
  assert_true(reversed.sort is Some(_))
  p64_assert_committed_order(reversed, committed)
  let selected_key = row_key(committed, 10_001)
  let reversed = update(reversed, Table(Activate(10_001)))
  assert_eq(reversed.grid.selected_key, Some(selected_key))
  let sorted = p64_finish_sort(reversed, committed)
  p64_assert_sorted(sorted, committed, { column: 3UL, dir: Descending, })
  assert_eq(sorted.grid.selected_key, Some(selected_key))
  assert_eq(sorted.grid.active_key, Some(selected_key))
  assert_eq(row_key(sorted, sorted.cursor), selected_key)

  let committed = { ..sorted, rows: sorted.rows.copy(), }
  let pending = update(sorted, Table(ToggleSort(3UL)))
  assert_true(pending.sort is Some(_))
  p64_assert_committed_order(pending, committed)
  let cancelled = update(pending, CancelSort)
  p64_assert_committed_order(cancelled, committed)
  assert_eq(cancelled.grid.selected_key, Some(selected_key))
  assert_true(cancelled.sort is None)
  assert_true(frame_task(cancelled) is None)
}

///|
test "line and file sorts each replace an in-progress text sort" {
  let initial = p64_sort_matches()
  let committed = { ..initial, rows: initial.rows.copy(), }
  let pending = p64_start_text_sort(initial, committed)
  let text_sorted = p64_finish_sort(pending, committed)
  p64_assert_sorted(text_sorted, committed, { column: 3UL, dir: Ascending, })
  // Equal line numbers and filenames now occur out of row-ID order.
  let committed = { ..text_sorted, rows: text_sorted.rows.copy(), }
  for column in [1UL, 2UL] {
    let pending = p64_start_text_sort(text_sorted, committed)
    let replaced = update(pending, Table(ToggleSort(column)))
    assert_true(replaced.sort is Some(_))
    let sorted = p64_finish_sort(replaced, committed)
    p64_assert_sorted(sorted, committed, { column, dir: Ascending, })
  }
}

///|
test "search, import, Clear, file changes, and Settings abandon a pending sort" {
  let start = p64_sort_matches()
  let start = { ..start, input: @base.TextInputModel::new(text="猫"), }
  let committed = { ..start, rows: start.rows.copy(), }
  let transitions : Array[(String, Msg)] = [
    ("Search", Search),
    ("Begin", begin_import(1, 1)),
    ("Clear", Clear),
    ("Next file", NextFile),
    ("File tree", Tree(Click(file_key(1)))),
    ("Settings", Navigate(Settings)),
  ]
  for transition in transitions {
    let (name, msg) = transition
    let pending = update(start, Table(ToggleSort(3UL)))
    assert_true(pending.sort is Some(_))
    let cancelled = update(pending, msg)
    assert_true(cancelled.sort is None, msg=name)
    let expected = update(committed, msg)
    assert_true(cancelled.page == expected.page, msg=name)
    assert_eq(cancelled.current, expected.current, msg=name)
    p64_assert_committed_order(cancelled, expected)
    if msg is Search {
      assert_true(frame_task(cancelled) is Some(AdvanceSearch))
    } else {
      assert_true(frame_task(cancelled) is None, msg=name)
    }
  }
}

///|
test "a small table can commit text sort immediately" {
  let start = with_files(initial_state(), [("small.log", "zebra\nalpha\nalpha")])
  let committed = { ..start, rows: start.rows.copy(), }
  let sorted = update(start, Table(ToggleSort(3UL)))
  p64_assert_sorted(sorted, committed, { column: 3UL, dir: Ascending, })
  assert_eq(sorted.rows, [1, 2, 0])
  assert_eq(sorted.grid.selected_key, Some(1UL))
  assert_eq(sorted.cursor, 2)
}

///|
fn p64_run_sort_frames(
  replay : ExplorerReplay,
  committed : State,
) -> Unit raise {
  let mut steps = 0
  while replay.rt.needs_tick() {
    let state = replay.rt.state()
    if state.sort is Some(_) {
      p64_assert_committed_order(state, committed)
    }
    replay.step([])
    steps += 1
    guard steps < 4096 else { fail("Runtime did not return to idle") }
  }
}

///|
test "Runtime cancels large sort with the button and Esc, then reveals the selected row on commit" {
  let content = "zebra\nyak\n" + "alpha\n".repeat(19_997) + "alpha"
  let replay = explorer_replay(
    with_files(initial_state(), [("large.log", content)]),
  )
  let start = replay.rt.state()
  let committed = { ..start, rows: start.rows.copy(), }
  for escape in [false, true] {
    replay.click(replay.node(Button, "Text"), settle=false)
    let pending = replay.rt.state()
    assert_true(pending.sort is Some(_))
    assert_true(replay.rt.needs_tick())
    p64_assert_committed_order(pending, committed)
    let cancel = replay.node(Button, "Cancel sort")
    if escape {
      replay.key(@engine.vk_escape, settle=false)
    } else {
      replay.click(cancel, settle=false)
    }
    let cancelled = replay.rt.state()
    assert_true(cancelled.sort is None)
    assert_true(frame_task(cancelled) is None)
    p64_assert_committed_order(cancelled, committed)
    p64_run_sort_frames(replay, committed)
    assert_false(replay.rt.needs_tick())
    assert_false(
      replay
      .nodes()
      .iter()
      .any(node => node.role == Button && node.label == "Cancel sort"),
    )
  }

  replay.click(replay.node(Button, "Text"), settle=false)
  assert_true(replay.rt.state().sort is Some(_))
  replay.click(replay.visible_row(1), settle=false)
  assert_eq(replay.rt.state().grid.selected_key, Some(2UL))
  p64_run_sort_frames(replay, committed)
  let sorted = replay.rt.state()
  p64_assert_sorted(sorted, committed, { column: 3UL, dir: Ascending, })
  assert_eq(sorted.grid.selected_key, Some(2UL))
  assert_eq(sorted.grid.active_key, Some(2UL))
  assert_eq(row_key(sorted, sorted.cursor), 2UL)
  assert_eq(sorted.cursor, 19_998)
  let selected = replay.visible_row(sorted.cursor)
  assert_eq(selected.label, "Selected · large.log · 2 · yak")
  let _ = replay.node(Button, "Text, sorted ascending")
  assert_false(replay.rt.needs_tick())
}

///|
test "Runtime Escape cancels a Text sort started in the same input batch" {
  let replay = explorer_replay(initial_state())
  let before = replay.rt.state()
  let committed = { ..before, rows: before.rows.copy(), }
  let { x, y, w, h, } = replay.node(Button, "Text").rect
  assert_true(w > 0.0 && h > 0.0)
  let px = x + w / 2.0
  let py = y + h / 2.0
  let now = replay.now
  let session = replay.rt.ime_session_id()
  let seq = now / 16_000_000UL
  replay.step([
    Pointer(1U, now, seq.to_uint(), Down, Primary, 0U, px, py),
    Pointer(1U, now + 1UL, seq.to_uint(), Up, Primary, 0U, px, py),
    Key(
      1U,
      now + 2UL,
      @engine.vk_escape,
      0U,
      Down,
      false,
      false,
      session,
      seq + 1UL,
      "",
      [],
    ),
    Key(
      1U,
      now + 3UL,
      @engine.vk_escape,
      0U,
      Up,
      false,
      false,
      session,
      0UL,
      "",
      [],
    ),
  ])

  let cancelled = replay.rt.state()
  assert_true(
    cancelled.sort is None,
    msg="same-frame Escape left a sort pending",
  )
  assert_true(frame_task(cancelled) is None)
  p64_assert_committed_order(cancelled, committed)
  replay.frame([])
  assert_false(replay.rt.needs_tick())
  p64_assert_committed_order(replay.rt.state(), committed)
}

///|
test "Runtime keeps sorting when File is clicked again or F3 reopens Matches" {
  let content = "hit zebra\nhit yak\n" +
    "hit alpha\n".repeat(19_997) +
    "hit alpha"
  let initial = with_files(initial_state(), [("large.log", content)])
  for matches in [false, true] {
    let replay = explorer_replay(initial)
    if matches {
      replay.search("hit", settle=false)
      let _ = replay.finish_search(initial)
      replay.frame([])
      let _ = replay.node(Tab(true), "Matches")
    }
    let before = replay.rt.state()
    assert_eq(before.rows.length(), 20_000)
    let committed = { ..before, rows: before.rows.copy(), }
    let order : @base.DataGridSort = { column: 3UL, dir: Ascending, }

    replay.click(replay.node(Button, "Text"), settle=false)
    assert_true(replay.rt.state().sort is Some(_))
    p64_assert_committed_order(replay.rt.state(), committed)
    let action = if matches {
      replay.key(@engine.vk_f3, settle=false)
      "F3 on Matches"
    } else {
      replay.click(replay.node(Tab(true), "File"), settle=false)
      "another click on File"
    }

    let after = replay.rt.state()
    assert_true(after.page == committed.page, msg=action)
    assert_true(
      after.sort is Some(_) || after.grid.sort == Some(order),
      msg="\{action} dropped the Text sort",
    )
    p64_run_sort_frames(replay, committed)
    p64_assert_sorted(replay.rt.state(), committed, order)
    let _ = replay.node(Button, "Text, sorted ascending")
    assert_false(replay.rt.needs_tick())
  }
}
