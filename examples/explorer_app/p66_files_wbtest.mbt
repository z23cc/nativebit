///|
test "p66 file controls and open shortcuts are desktop only" {
  let replay = explorer_replay(p64_import_original())
  replay.rt.dispatch_msg(RecentFiles([(41UL, "report.log")]))
  replay.frame([])
  assert_false(
    replay
    .nodes()
    .any(node => node.label == "Open files" || node.label == "Recent"),
  )
  for modifier in [@engine.mod_ctrl, @engine.mod_meta] {
    replay.rt.set_primary_mod(modifier)
    replay.key(31U, modifiers=modifier, chars="o")
    assert_true(desktop_request(replay.rt.state()) is None)
  }
}

///|
test "p66 desktop opens files through AX and shortcuts at both layouts" {
  for width in [1100.0F, 680.0F] {
    let original = { ..p64_import_original(), width, }
    let replay = explorer_replay(desktop_state(original, None))
    assert_true(desktop_request(replay.rt.state()) is None)

    let open = replay.node(Button, "Open files")
    assert_true(replay.rt.apply_ax_action(Press(open.packed_id)))
    assert_true(desktop_request(replay.rt.state()) is Some((1, Choose)))
    replay.frame([])
    assert_true(desktop_request(replay.rt.state()) is Some((1, Choose)))

    replay.key(31U, modifiers=@engine.mod_ctrl, chars="o")
    assert_true(desktop_request(replay.rt.state()) is Some((2, Choose)))
    replay.rt.set_primary_mod(@engine.mod_meta)
    replay.key(31U, modifiers=@engine.mod_meta, chars="o")
    assert_true(desktop_request(replay.rt.state()) is Some((3, Choose)))
  }
}

///|
fn p66_recent_button(
  replay : ExplorerReplay,
  basename : String,
) -> @element.AxSnapshotNode raise {
  let matches = replay
    .nodes()
    .filter(node => node.role == Button && node.label.contains(basename))
  assert_eq(
    matches.length(),
    1,
    msg="expected one recent button for \{basename}",
  )
  let button = matches[0]
  assert_false(button.label.contains("/") || button.label.contains("\\"))
  button
}

///|
test "p66 recent buttons send their stable IDs after reordering and clear via the host" {
  let replay = explorer_replay(desktop_state(p64_import_original(), None))
  let report = (41UL, "report.log")
  let notes = (612UL, "notes.txt")
  replay.rt.dispatch_msg(RecentFiles([report, notes]))
  replay.frame([])
  let recent = replay.node(Tab(false), "Recent")
  assert_true(replay.rt.apply_ax_action(Press(recent.packed_id)))
  replay.frame([])
  let _ = replay.node(Tab(true), "Recent")

  let button = p66_recent_button(replay, "report.log")
  assert_true(replay.rt.apply_ax_action(Press(button.packed_id)))
  assert_true(desktop_request(replay.rt.state()) is Some((1, Reopen(41UL))))

  replay.rt.dispatch_msg(RecentFiles([notes, report]))
  replay.frame([])
  let button = p66_recent_button(replay, "report.log")
  assert_true(replay.rt.apply_ax_action(Press(button.packed_id)))
  assert_true(desktop_request(replay.rt.state()) is Some((2, Reopen(41UL))))
  replay.frame([])
  let button = p66_recent_button(replay, "notes.txt")
  assert_true(replay.rt.apply_ax_action(Press(button.packed_id)))
  assert_true(desktop_request(replay.rt.state()) is Some((3, Reopen(612UL))))

  replay.frame([])
  let clear = replay.node(Button, "Clear recent")
  assert_true(replay.rt.apply_ax_action(Press(clear.packed_id)))
  assert_true(desktop_request(replay.rt.state(), after=3) is Some((4, Forget)))
  replay.rt.dispatch_msg(RecentFiles([]))
  replay.frame([])
  assert_false(
    replay
    .nodes()
    .any(node => {
      node.label.contains("report.log") || node.label.contains("notes.txt")
    }),
  )
  assert_false(replay.node(Button, "Clear recent").enabled)
}

///|
test "p66 desktop preferences restore and reflect subsequent settings changes" {
  let original = p64_import_original()
  assert_eq(
    desktop_preferences(desktop_state(original, None)),
    (false, 232.0F, 14),
  )
  let replay = explorer_replay(
    desktop_state(original, Some((true, 288.0F, 17))),
  )
  assert_eq(desktop_preferences(replay.rt.state()), (true, 288.0F, 17))
  replay.rt.dispatch_msg(Theme)
  replay.rt.dispatch_msg(Split(Edge(false)))
  replay.rt.dispatch_msg(Font(Step(-1)))
  replay.frame([])
  assert_eq(desktop_preferences(replay.rt.state()), (false, 164.0F, 16))
}

///|
test "p66 only a fully committed desktop batch advances the committed ticket" {
  let replay = explorer_replay(desktop_state(p64_import_original(), None))
  assert_eq(committed_ticket(replay.rt.state()), 0)

  replay.rt.dispatch_msg(LocalBegin(1, 2))
  replay.rt.dispatch_msg(import_file(1, "first.log", "alpha"))
  replay.frame([])
  assert_true(accepts_import(replay.rt.state(), 1))
  assert_eq(committed_ticket(replay.rt.state()), 0)
  replay.rt.dispatch_msg(import_file(1, "second.log", "beta"))
  replay.frame([])
  let committed = replay.rt.state()
  assert_eq(committed_ticket(committed), 1)
  assert_eq(committed.docs.map(doc => doc.name), ["first.log", "second.log"])

  replay.rt.dispatch_msg(LocalBegin(2, 2))
  replay.rt.dispatch_msg(import_file(2, "partial.log", "discard"))
  replay.rt.dispatch_msg(import_error(2, "Read failed"))
  replay.frame([])
  assert_false(accepts_import(replay.rt.state(), 2))
  assert_eq(committed_ticket(replay.rt.state()), 1)
  assert_committed_view(replay.rt.state(), committed)

  replay.rt.dispatch_msg(LocalBegin(3, 2))
  replay.rt.dispatch_msg(import_file(3, "replaced.log", "discard"))
  replay.rt.dispatch_msg(LocalBegin(4, 1))
  replay.rt.dispatch_msg(import_file(3, "late.log", "discard"))
  replay.rt.dispatch_msg(import_error(3, "Late read failure"))
  replay.rt.dispatch_msg(
    import_file(4, "replacement.log", "line\n".repeat(9000)),
  )
  replay.step([])
  assert_false(accepts_import(replay.rt.state(), 3))
  assert_true(accepts_import(replay.rt.state(), 4))
  assert_eq(committed_ticket(replay.rt.state()), 1)
  assert_committed_view(replay.rt.state(), committed)

  replay.frame([])
  let complete = replay.rt.state()
  assert_false(accepts_import(complete, 4))
  assert_eq(committed_ticket(complete), 4)
  assert_eq(complete.docs.map(doc => doc.name), ["replacement.log"])
  assert_eq(complete.docs[0].lines.length(), 9001)
}

///|
test "p66 Clear recent followed by Ctrl+O" {
  let replay = explorer_replay(desktop_state(p64_import_original(), None))
  replay.rt.dispatch_msg(RecentFiles([(9UL, "a.txt")]))
  replay.rt.dispatch_msg(Navigate(Recent))
  replay.frame([])
  let node = replay.node(Button, "Clear recent")
  let { x, y, w, h, } = node.rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  let seq = (replay.now / 16_000_000UL).to_uint()
  let session = replay.rt.ime_session_id()
  replay.frame([
    Pointer(1U, replay.now, seq, Down, Primary, 0U, px, py),
    Pointer(1U, replay.now + 1UL, seq, Up, Primary, 0U, px, py),
    Key(
      1U,
      replay.now + 2UL,
      31U,
      @engine.mod_ctrl,
      Down,
      false,
      false,
      session,
      12UL,
      "o",
      [],
    ),
    Key(
      1U,
      replay.now + 3UL,
      31U,
      @engine.mod_ctrl,
      Up,
      false,
      false,
      session,
      0UL,
      "",
      [],
    ),
  ])
  let state = replay.rt.state()
  assert_true(recent_files(state).is_empty())
  assert_true(desktop_request(state, after=0) is Some((1, Forget)))
  assert_true(desktop_request(state, after=1) is Some((2, Choose)))
  assert_true(desktop_request(state, after=2) is None)
}
