///|
test "file drops follow the newest live registration on this driver" {
  let (d, _) = layered()
  let (other, _) = layered()
  let root = d.root_scope()
  let dead = root.child()
  dead.dispose()
  assert_false(d.on_files_dropped(other.root_scope(), _ => ()))
  assert_false(d.on_files_dropped(dead, _ => ()))
  assert_false(d.accepts_file_drops())
  assert_false(d.push_files_dropped(["ignored"]))

  let log = []
  let first = root.child()
  let second = root.child()
  let third = root.child()
  assert_true(d.on_files_dropped(first, _ => log.push("first")))
  assert_true(d.on_files_dropped(second, _ => log.push("second")))
  assert_true(d.on_files_dropped(third, _ => log.push("third")))
  assert_true(d.accepts_file_drops())
  assert_true(d.push_files_dropped(["a"]))
  third.dispose()
  assert_true(d.push_files_dropped(["b"]))
  first.dispose()
  assert_true(d.accepts_file_drops())
  assert_true(d.push_files_dropped(["c"]))
  second.dispose()
  assert_false(d.accepts_file_drops())
  assert_false(d.push_files_dropped(["ignored"]))
  assert_eq(log, ["third", "second", "second"])
}

///|
test "Retry replays clicks, drops, keys and dialog completions in arrival order" {
  let (d, node, scope) = native_fixture()
  let log = []
  let port = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port))
  let id = d
    .begin_file_dialog(scope, 1U, OpenOne, @host.FileDialogSpec::new(), _ => {
      log.push("dialog")
    })
    .unwrap()
  assert_true(
    d.on_action(node, () => log.push("click"), keys=() => {
      [(k_chord(), () => log.push("key"))]
    }),
  )
  assert_true(d.on_files_dropped(scope, paths => log.push(paths[0])))
  assert_true(lframe(d) is Staged(_))
  d.scene().mark_dirty(@engine.dirty_paint)
  let result = lframe(d, submit=_ => {
    lclick(d, node)
    let paths = ["a"]
    try! assert_true(d.push_files_dropped(paths))
    paths[0] = "changed"
    try! assert_eq(d.push_key(@signal.KeyInput::chord(0U, 'k')), Queued)
    try! assert_true(port.complete_selected(id, ["picked"]))
    for cmd in port.drain_commands() {
      if cmd is DialogCompleted(req, result) {
        try! assert_true(d.push_dialog_completed(req, result))
      }
    }
    try! assert_true(d.push_files_dropped(["b"]))
    try! assert_eq(log, [])
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(log, ["click", "a", "key", "dialog", "b"])
  assert_true(lframe(d) is Staged(Accepted))
  assert_eq(log, ["click", "a", "key", "dialog", "b"])
  assert_eq(d.pending_input(), 0)
}

///|
test "a queued drop resolves its receiver after earlier input replaces or removes it" {
  let (d, node, scope) = native_fixture()
  let old = scope.child()
  let next = scope.child()
  let log = []
  assert_true(d.on_files_dropped(old, _ => log.push("old")))
  assert_true(
    d.on_action(node, () => {
      old.dispose()
      d.on_files_dropped(next, paths => {
        log.push(paths[0])
        next.dispose()
      })
      |> ignore
    }),
  )
  assert_true(lframe(d) is Staged(Accepted))
  d.scene().mark_dirty(@engine.dirty_paint)
  let result = lframe(d, submit=_ => {
    lclick(d, node)
    try! assert_true(d.push_files_dropped(["new"]))
    try! assert_true(d.push_files_dropped(["unclaimed"]))
    try! assert_eq(log, [])
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(log, ["new"])
  assert_true(lframe(d) is Staged(Accepted))
  assert_eq(log, ["new"])
  assert_false(d.accepts_file_drops())
  assert_eq(d.pending_input(), 0)
}

///|
test "a nested drop waits for the callback and sees its settled writes" {
  let (d, _) = layered()
  let scope = d.root_scope()
  let value = scope.signal(0)
  let log = []
  scope.effect(() => log.push(value.get()))
  d.graph().flush() |> ignore
  let mut queued = false
  assert_true(
    d.on_files_dropped(scope, paths => {
      if paths[0] == "outer" {
        value.set(1)
        queued = d.push_files_dropped(["inner"])
        value.set(2)
      } else {
        log.push(10 + value.peek())
        value.set(3)
      }
    }),
  )
  assert_true(d.push_files_dropped(["outer"]))
  assert_true(queued)
  assert_eq(log, [0, 2, 12, 3])
}

///|
test "closing the window releases every request and ignores late completions" {
  let (d, _) = layered()
  let owner = d.root_scope().child()
  let port = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port))
  let got = []
  let ids = []
  for wid in [1U, 2U, 3U] {
    let id = d
      .begin_file_dialog(owner, wid, OpenOne, @host.FileDialogSpec::new(), r => {
        got.push(r)
      })
      .unwrap()
    assert_true(port.is_pending(id))
    ids.push(id)
  }
  assert_true(d.bind_window(1U))
  assert_true(d.detach_window(d.window_serial()))
  assert_false(owner.is_disposed())
  assert_eq(owner.child_count(), 0)
  for id in ids {
    assert_false(port.is_pending(id))
    assert_false(d.push_dialog_completed(id, Selected(["late"])))
  }
  for cmd in port.drain_commands() {
    if cmd is DialogCompleted(id, result) {
      assert_false(d.push_dialog_completed(id, result))
    }
  }
  assert_eq(got, [])
}
