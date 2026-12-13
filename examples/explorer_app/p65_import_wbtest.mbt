///|
test "p65 desktop import can be cancelled by button or Escape while waiting for files" {
  let original = p64_import_original()
  for escape in [false, true] {
    let replay = explorer_replay(begin_local_import(original, 1, 3))
    let _ = replay.node(Button, "Cancel import")
    assert_true(accepts_import(replay.rt.state(), 1))
    assert_true(frame_task(replay.rt.state()) is None)
    assert_p64_import_view(replay.rt.state(), original)

    replay.rt.dispatch_msg(import_file(1, "first.log", "discard"))
    replay.frame([])
    let waiting = replay.rt.state()
    assert_true(accepts_import(waiting, 1))
    assert_true(frame_task(waiting) is None)
    assert_p64_import_view(waiting, original)

    let cancel = replay.node(Button, "Cancel import")
    if escape {
      replay.key(@engine.vk_escape)
    } else {
      replay.click(cancel)
    }
    let cancelled = replay.rt.state()
    assert_false(accepts_import(cancelled, 1))
    assert_true(cancelled.batch is None)
    assert_p64_import_view(cancelled, original)

    replay.rt.dispatch_msg(import_file(1, "second.log", "late"))
    replay.rt.dispatch_msg(import_file(1, "third.log", "also late"))
    replay.rt.dispatch_msg(import_error(1, "Late read failure"))
    replay.frame([])
    let late = replay.rt.state()
    assert_eq(late.notice, cancelled.notice)
    assert_true(late.batch is None)
    assert_false(accepts_import(late, 1))
    assert_p64_import_view(late, original)
  }
}

///|
test "p65 desktop import only accepts the current ticket while a batch is live" {
  let original = p64_import_original()
  assert_false(accepts_import(original, 0))
  let old = begin_local_import(original, 1, 2)
  let old = update(old, import_file(1, "superseded.log", "discard"))
  assert_true(accepts_import(old, 1))

  let replay = explorer_replay(begin_local_import(old, 2, 2))
  assert_false(accepts_import(replay.rt.state(), 1))
  assert_true(accepts_import(replay.rt.state(), 2))
  assert_false(accepts_import(replay.rt.state(), 3))
  replay.rt.dispatch_msg(import_file(2, "first.log", "alpha\nbeta"))
  replay.rt.dispatch_msg(import_file(1, "stale.log", "discard"))
  replay.rt.dispatch_msg(import_error(1, "Old read failure"))
  replay.rt.dispatch_msg(import_file(3, "future.log", "discard"))
  replay.frame([])
  let waiting = replay.rt.state()
  assert_true(accepts_import(waiting, 2))
  assert_eq(waiting.notice, "")
  assert_true(frame_task(waiting) is None)
  assert_p64_import_view(waiting, original)
  let _ = replay.node(Button, "Cancel import")

  replay.rt.dispatch_msg(import_file(2, "second.log", "gamma"))
  replay.frame([])
  let done = replay.rt.state()
  assert_false(accepts_import(done, 2))
  assert_true(done.batch is None)
  assert_eq(done.docs.map(doc => doc.name), ["first.log", "second.log"])
  assert_eq(done.docs.map(doc => doc.lines), [["alpha", "beta"], ["gamma"]])
}

///|
test "p65 browser import leaves early cancellation to the browser" {
  let original = p64_import_original()
  let replay = explorer_replay(original)
  replay.rt.dispatch_msg(begin_import(1, 2))
  replay.rt.dispatch_msg(import_file(1, "first.log", "alpha"))
  replay.frame([])
  assert_false(
    replay
    .nodes()
    .any(node => node.role == Button && node.label == "Cancel import"),
  )
  replay.key(@engine.vk_escape)
  let waiting = replay.rt.state()
  assert_true(accepts_import(waiting, 1))
  assert_true(frame_task(waiting) is None)
  assert_p64_import_view(waiting, original)

  replay.rt.dispatch_msg(import_file(1, "second.log", "line\n".repeat(12_000)))
  replay.step([])
  let _ = replay.node(Button, "Cancel import")
  replay.key(@engine.vk_escape)
  let cancelled = replay.rt.state()
  assert_false(accepts_import(cancelled, 1))
  assert_true(cancelled.batch is None)
  assert_p64_import_view(cancelled, original)
}
