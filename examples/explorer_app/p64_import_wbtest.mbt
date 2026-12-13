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
test "Runtime ignores a held Cancel import release after a new batch begins" {
  let original = p64_import_original()
  let replay = explorer_replay(original)
  let text = "line\n".repeat(24_000)
  replay.rt.dispatch_msg(begin_import(1, 1))
  replay.rt.dispatch_msg(import_file(1, "old-batch.log", text))
  replay.step([])
  let { x, y, w, h, } = replay.node(Button, "Cancel import").rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  let seq = 73U
  replay.step([Pointer(1U, replay.now, seq, Down, Primary, 0U, px, py)])
  assert_true(replay.rt.scene().is_valid(replay.rt.scene().captured_pointer()))

  replay.rt.dispatch_msg(begin_import(2, 1))
  replay.rt.dispatch_msg(import_file(2, "new-batch.log", text))
  replay.step([])
  let cancel = replay.node(Button, "Cancel import")
  let { x, y, w, h, } = cancel.rect
  assert_true(px >= x && px < x + w && py >= y && py < y + h)
  replay.step([Pointer(1U, replay.now, seq, Up, Primary, 0U, px, py)])
  let importing = replay.rt.state()
  assert_eq(importing.ticket, 2)
  assert_true(importing.batch is Some(_))
  assert_true(frame_task(importing) is Some(_))
  assert_p64_import_view(importing, original)

  replay.click(replay.node(Button, "Cancel import"))
  let cancelled = replay.rt.state()
  assert_true(cancelled.batch is None)
  assert_true(frame_task(cancelled) is None)
  assert_p64_import_view(cancelled, original)
}
