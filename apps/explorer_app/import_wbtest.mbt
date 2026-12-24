///|
// Elm: import batches replace all files together and ignore superseded tickets
test "import batches replace all files together and ignore superseded tickets" {
  let original = with_files(initial_state(), [("old.log", "keep me")])
  let first = update(original, begin_import(1, 2))
  let first = update(first, import_file(1, "stale.log", "discard me"))
  assert_eq(first.docs.map(doc => doc.name), ["old.log"])
  assert_eq(source(first, first.rows[0]), "keep me")
  assert_true(first.batch is Some(batch) && batch.docs.length() == 1)

  let second = update(first, begin_import(2, 2))
  let second = update(second, begin_import(1, 1))
  let second = update(second, import_file(1, "late.log", "discard me"))
  let second = update(second, import_error(1, "late failure"))
  assert_eq(second.notice, "")
  assert_true(second.batch is Some(batch) && batch.docs.is_empty())
  let partial = update(second, import_file(2, "new.log", "replacement"))
  assert_eq(partial.docs.map(doc => doc.name), ["old.log"])
  assert_eq(source(partial, partial.rows[0]), "keep me")
  let complete = update(partial, import_file(2, "other.log", "second"))
  assert_eq(complete.docs.map(doc => doc.name), ["new.log", "other.log"])
  assert_eq(source(complete, complete.rows[0]), "replacement")
  assert_true(complete.batch is None)
  let late = update(complete, import_error(2, "late failure"))
  let late = update(late, import_file(2, "late.log", "discard me"))
  assert_eq(late.docs.map(doc => doc.name), ["new.log", "other.log"])
  assert_eq(late.notice, "")
}

///|
// Elm: a cancelled or failed import retains the current file and drops partial files
test "a cancelled or failed import retains the current file and drops partial files" {
  let original = with_files(initial_state(), [
    ("old.log", "previous"),
    ("current.log", "line one\nline two"),
  ])
  let original = update(original, NextFile)
  let original = update(original, Table(Activate(1)))
  let mut state = original
  for i, reason in ["Cancelled", "Read failed"] {
    let ticket = i + 1
    state = update(state, begin_import(ticket, 2))
    state = update(state, import_file(ticket, "partial.log", "discard me"))
    state = update(state, import_error(ticket, reason))
    state = update(state, import_file(ticket, "late.log", "discard me too"))
    assert_true(state.batch is None)
    assert_eq(state.notice, reason)
    assert_eq(state.docs.map(doc => doc.name), ["old.log", "current.log"])
    assert_eq(state.current, original.current)
    assert_eq(state.grid.selected_key, original.grid.selected_key)
    assert_eq(source(state, state.rows[state.cursor]), "line two")
  }
  let recovered = update(state, begin_import(3, 1))
  let recovered = update(recovered, import_file(3, "valid.log", "fresh"))
  assert_eq(recovered.docs.map(doc => doc.name), ["valid.log"])
  assert_eq(recovered.current, 0)
  assert_eq(recovered.notice, "")
}

///|
// Elm: import accepts 120000 lines and rejects an oversized file atomically
test "import accepts 120000 lines and rejects an oversized file atomically" {
  let original = initial_state()
  let boundary = "line\n".repeat(119_999) + "last"
  let accepted = update(original, begin_import(1, 1))
  let accepted = update(accepted, import_file(1, "limit.log", boundary))
  let accepted = drain_p64_import(accepted)
  assert_eq(accepted.rows.length(), 120_000)
  assert_eq(source(accepted, accepted.rows[119_999]), "last")
  let rejected = update(accepted, begin_import(2, 2))
  let rejected = update(rejected, import_file(2, "partial.log", "discard me"))
  let rejected = update(
    rejected,
    import_file(2, "oversize.log", boundary + "\n"),
  )
  let rejected = drain_p64_import(rejected)
  assert_true(rejected.batch is None)
  assert_eq(rejected.notice, "Too many lines")
  assert_eq(rejected.docs.map(doc => doc.name), ["limit.log"])
  assert_eq(rejected.rows.length(), 120_000)
}

///|
fn p64_import_original() -> State {
  let s = with_files(initial_state(), [
    ("old.log", "first file"),
    ("current.log", "keep first\nkeep selected"),
  ])
  update(update(s, NextFile), Table(Activate(1)))
}

///|
fn assert_p64_import_view(s : State, original : State) -> Unit raise {
  assert_committed_view(s, original)
  assert_eq(s.current, original.current)
  assert_eq(s.cursor, original.cursor)
  assert_eq(s.table_generation, original.table_generation)
  assert_eq(s.docs.map(doc => doc.name), ["old.log", "current.log"])
  assert_eq(source(s, s.rows[s.cursor]), "keep selected")
}

///|
fn drain_p64_import(s : State, original~ : State? = None) -> State raise {
  let mut state = s
  for _ in 0..<256 {
    if state.batch is Some(_) && original is Some(old) {
      assert_p64_import_view(state, old)
    }
    guard frame_task(state) is Some(msg) else { return state }
    assert_true(state.batch is Some(_))
    state = update(state, msg)
  }
  fail("Explorer import did not settle")
}

///|
// Elm: large import keeps the old table while splitting UTF-16 and CRLF across slices
test "large import keeps the old table while splitting UTF-16 and CRLF across slices" {
  let original = p64_import_original()
  // The first 65536-unit slice ends inside a rocket and the second ends at CR.
  let line = "x" + "🚀".repeat(65_535)
  let text = line + "\r\n\r\n段🚀\n"
  let waiting = update(original, begin_import(1, 1))
  assert_true(waiting.batch is Some(_))
  assert_true(frame_task(waiting) is None)
  let queued = update(waiting, import_file(1, "unicode.log", text))
  assert_true(queued.batch is Some(batch) && batch.docs.is_empty())
  assert_p64_import_view(queued, original)
  let partial = update(queued, frame_task(queued).unwrap())
  assert_true(partial.batch is Some(batch) && batch.docs.is_empty())
  assert_p64_import_view(partial, original)

  let done = drain_p64_import(partial, original=Some(original))
  assert_true(done.batch is None)
  assert_true(frame_task(done) is None)
  assert_eq(done.docs.map(doc => doc.name), ["unicode.log"])
  assert_eq(done.docs[0].lines, [line, "", "段🚀", ""])
  assert_eq(done.rows.length(), 4)

  let startup = with_files(original, [("unicode.log", text)])
  assert_true(startup.batch is None)
  assert_true(frame_task(startup) is None)
  assert_eq(startup.docs.map(doc => doc.name), ["unicode.log"])
  assert_eq(startup.docs[0].lines, [line, "", "段🚀", ""])
}

///|
// Elm: a short import still commits within its Loaded update
test "a short import still commits within its Loaded update" {
  let original = p64_import_original()
  let text = "x".repeat(16_383)
  let state = update(original, begin_import(1, 1))
  let done = update(state, import_file(1, "short.log", text))
  assert_true(done.batch is None)
  assert_true(frame_task(done) is None)
  assert_eq(done.docs.map(doc => doc.name), ["short.log"])
  assert_eq(done.docs[0].lines, [text])
}

///|
// Elm: an eight-file import idles between arrivals and commits in arrival order
test "an eight-file import idles between arrivals and commits in arrival order" {
  let original = p64_import_original()
  let files = Array::makei(8, i => {
    let body = if i % 2 == 0 { "line\n".repeat(5_000) } else { "" }
    ("file-\{i}.log", body + "last line \{i}")
  })
  let state = update(original, begin_import(1, files.length()))
  let mut state = update(state, import_file(1, files[0].0, files[0].1))
  state = update(state, frame_task(state).unwrap())
  assert_true(state.batch is Some(batch) && batch.docs.is_empty())
  state = drain_p64_import(state, original=Some(original))
  assert_true(state.batch is Some(batch) && batch.docs.length() == 1)
  assert_true(frame_task(state) is None)

  for i in 1..<files.length() {
    let (name, text) = files[i]
    state = update(state, import_file(1, name, text))
    assert_true(state.batch is Some(_))
    assert_p64_import_view(state, original)
  }
  let done = drain_p64_import(state, original=Some(original))
  assert_true(done.batch is None)
  assert_true(frame_task(done) is None)
  assert_eq(done.docs.map(doc => doc.name), files.map(file => file.0))
  assert_eq(done.docs.map(doc => doc.lines.length()), [
    5_001, 1, 5_001, 1, 5_001, 1, 5_001, 1,
  ])
  for i, doc in done.docs {
    assert_eq(doc.lines[doc.lines.length() - 1], "last line \{i}")
  }
}

///|
// Elm: cancelling or failing mid-import discards completed, active and queued files
test "cancelling or failing mid-import discards completed, active and queued files" {
  let original = p64_import_original()
  let long = "line\n".repeat(24_000)
  for stop in [CancelImport, import_error(1, "Read failed")] {
    let state = update(original, begin_import(1, 4))
    let state = update(state, import_file(1, "complete.log", "discard"))
    let state = update(state, import_file(1, "active.log", long))
    let state = update(state, frame_task(state).unwrap())
    let state = update(state, import_file(1, "queued.log", long))
    assert_true(state.batch is Some(batch) && batch.docs.length() == 1)
    assert_true(frame_task(state) is Some(_))
    assert_p64_import_view(state, original)

    let stopped = update(state, stop)
    assert_true(stopped.batch is None)
    assert_true(frame_task(stopped) is None)
    assert_p64_import_view(stopped, original)
    if stop is Failed(_, reason) {
      assert_eq(stopped.notice, reason)
    }
    let late = update(stopped, import_file(1, "late.log", long))
    let late = update(late, import_error(1, "Late failure"))
    assert_eq(late.notice, stopped.notice)
    assert_true(late.batch is None)
    assert_true(frame_task(late) is None)
    assert_p64_import_view(late, original)
    let recovered = update(late, begin_import(2, 1))
    let recovered = update(recovered, import_file(2, "fresh.log", "fresh"))
    assert_eq(recovered.docs.map(doc => doc.name), ["fresh.log"])
    assert_true(recovered.batch is None)
    assert_true(frame_task(recovered) is None)
  }
}

///|
// Elm: a newer Begin drops pending slices and ignores superseded host results
test "a newer Begin drops pending slices and ignores superseded host results" {
  let original = p64_import_original()
  let long = "line\n".repeat(24_000)
  let state = update(original, begin_import(1, 2))
  let state = update(state, import_file(1, "discard-active.log", long))
  let state = update(state, frame_task(state).unwrap())
  let state = update(state, import_file(1, "discard-queued.log", long))
  assert_true(frame_task(state) is Some(_))
  let replacement = update(state, begin_import(2, 1))
  assert_true(replacement.batch is Some(_))
  assert_true(frame_task(replacement) is None)
  assert_p64_import_view(replacement, original)

  let replacement = update(replacement, import_file(2, "fresh.log", long))
  let replacement = update(replacement, begin_import(1, 1))
  let replacement = update(replacement, import_file(1, "late.log", long))
  let replacement = update(replacement, import_error(1, "Late failure"))
  assert_eq(replacement.notice, "")
  assert_true(frame_task(replacement) is Some(_))
  let done = drain_p64_import(replacement, original=Some(original))
  assert_true(done.batch is None)
  assert_true(frame_task(done) is None)
  assert_eq(done.docs.map(doc => doc.name), ["fresh.log"])
  assert_eq(done.rows.length(), 24_001)
}

///|
// Elm: Runtime ignores a held Cancel import release after a new batch begins
test "Runtime ignores a held Cancel import release after a new batch begins" {
  let original = p64_import_original()
  let replay = rig(initial=original)
  let text = "line\n".repeat(24_000)
  replay.send(begin_import(1, 1))
  replay.send(import_file(1, "old-batch.log", text))
  replay.tick()
  let { x, y, w, h, } = replay.node(Button, "Cancel import").rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  replay.hold(px, py)
  replay.tick()

  replay.send(begin_import(2, 1))
  replay.send(import_file(2, "new-batch.log", text))
  replay.tick()
  let cancel = replay.node(Button, "Cancel import")
  let { x, y, w, h, } = cancel.rect
  assert_true(px >= x && px < x + w && py >= y && py < y + h)
  assert_eq(replay.s().ticket, 2)
  replay.release_stale(px, py)
  let importing = replay.s()
  assert_eq(importing.ticket, 2)
  assert_true(importing.batch is Some(_))
  assert_true(frame_task(importing) is Some(_))
  assert_p64_import_view(importing, original)

  replay.click(replay.node(Button, "Cancel import"))
  let cancelled = replay.s()
  assert_true(cancelled.batch is None)
  assert_true(frame_task(cancelled) is None)
  assert_p64_import_view(cancelled, original)
}

///|
// Elm: Runtime keeps the old file visible during partial and cancelled imports
test "Runtime keeps the old file visible during partial and cancelled imports" {
  let replay = rig(
    initial=with_files(initial_state(), [("old.log", "previous")]),
  )
  replay.send(begin_import(1, 2))
  replay.send(import_file(1, "partial.log", "discard me"))
  replay.tick(settle=true)
  assert_eq(replay.node(ProgressBar(Some(0.5)), "Opening files").value, "50%")
  let _ = replay.node(Row, "Selected · old.log · 1 · previous")

  replay.send(import_error(1, "Cancelled"))
  replay.send(import_file(1, "late.log", "discard me too"))
  replay.tick(settle=true)
  let _ = replay.node(StaticText, "Cancelled")
  let _ = replay.node(Row, "Selected · old.log · 1 · previous")

  replay.send(begin_import(2, 2))
  replay.send(import_file(2, "first.log", "new first line"))
  replay.send(import_file(2, "second.log", "new second line"))
  replay.tick(settle=true)
  let _ = replay.node(StaticText, "2 files  /  UTF-8")
  let _ = replay.node(Row, "Selected · first.log · 1 · new first line")
  let _ = replay.node(
    TreeItem({
      position: None,
      level: 2,
      selected: false,
      active: false,
      expanded: None,
    }),
    "second.log",
  )
}

///|
// Elm: p65 desktop import can be cancelled by button or Escape while waiting for files
test "p65 desktop import can be cancelled by button or Escape while waiting for files" {
  let original = p64_import_original()
  for escape in [false, true] {
    let replay = rig(initial=begin_local_import(original, 1, 3))
    let _ = replay.node(Button, "Cancel import")
    assert_true(accepts_import(replay.s(), 1))
    assert_true(frame_task(replay.s()) is None)
    assert_p64_import_view(replay.s(), original)

    replay.send(import_file(1, "first.log", "discard"))
    replay.tick(settle=true)
    let waiting = replay.s()
    assert_true(accepts_import(waiting, 1))
    assert_true(frame_task(waiting) is None)
    assert_p64_import_view(waiting, original)

    let cancel = replay.node(Button, "Cancel import")
    if escape {
      replay.key(@engine.vk_escape)
    } else {
      replay.click(cancel)
    }
    let cancelled = replay.s()
    assert_false(accepts_import(cancelled, 1))
    assert_true(cancelled.batch is None)
    assert_p64_import_view(cancelled, original)

    replay.send(import_file(1, "second.log", "late"))
    replay.send(import_file(1, "third.log", "also late"))
    replay.send(import_error(1, "Late read failure"))
    replay.tick(settle=true)
    let late = replay.s()
    assert_eq(late.notice, cancelled.notice)
    assert_true(late.batch is None)
    assert_false(accepts_import(late, 1))
    assert_p64_import_view(late, original)
  }
}

///|
// Elm: p65 desktop import only accepts the current ticket while a batch is live
test "p65 desktop import only accepts the current ticket while a batch is live" {
  let original = p64_import_original()
  assert_false(accepts_import(original, 0))
  let old = begin_local_import(original, 1, 2)
  let old = update(old, import_file(1, "superseded.log", "discard"))
  assert_true(accepts_import(old, 1))

  let replay = rig(initial=begin_local_import(old, 2, 2))
  assert_false(accepts_import(replay.s(), 1))
  assert_true(accepts_import(replay.s(), 2))
  assert_false(accepts_import(replay.s(), 3))
  replay.send(import_file(2, "first.log", "alpha\nbeta"))
  replay.send(import_file(1, "stale.log", "discard"))
  replay.send(import_error(1, "Old read failure"))
  replay.send(import_file(3, "future.log", "discard"))
  replay.tick(settle=true)
  let waiting = replay.s()
  assert_true(accepts_import(waiting, 2))
  assert_eq(waiting.notice, "")
  assert_true(frame_task(waiting) is None)
  assert_p64_import_view(waiting, original)
  let _ = replay.node(Button, "Cancel import")

  replay.send(import_file(2, "second.log", "gamma"))
  replay.tick(settle=true)
  let done = replay.s()
  assert_false(accepts_import(done, 2))
  assert_true(done.batch is None)
  assert_eq(done.docs.map(doc => doc.name), ["first.log", "second.log"])
  assert_eq(done.docs.map(doc => doc.lines), [["alpha", "beta"], ["gamma"]])
}

///|
// Elm: p65 browser import leaves early cancellation to the browser
test "p65 browser import leaves early cancellation to the browser" {
  let original = p64_import_original()
  let replay = rig(initial=original)
  replay.send(begin_import(1, 2))
  replay.send(import_file(1, "first.log", "alpha"))
  replay.tick(settle=true)
  assert_false(
    replay
    .nodes()
    .any(node => node.role == Button && node.label == "Cancel import"),
  )
  replay.key(@engine.vk_escape)
  let waiting = replay.s()
  assert_true(accepts_import(waiting, 1))
  assert_true(frame_task(waiting) is None)
  assert_p64_import_view(waiting, original)

  replay.send(import_file(1, "second.log", "line\n".repeat(12_000)))
  replay.tick()
  let _ = replay.node(Button, "Cancel import")
  replay.key(@engine.vk_escape)
  let cancelled = replay.s()
  assert_false(accepts_import(cancelled, 1))
  assert_true(cancelled.batch is None)
  assert_p64_import_view(cancelled, original)
}
