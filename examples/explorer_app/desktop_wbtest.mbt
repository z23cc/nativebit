///|
// Elm: p66 file controls and open shortcuts are desktop only
test "p66 file controls and open shortcuts are desktop only" {
  let replay = rig(initial=p64_import_original())
  replay.send(RecentFiles([(41UL, "report.log")]))
  replay.tick(settle=true)
  assert_false(
    replay
    .nodes()
    .any(node => node.label == "Open files" || node.label == "Recent"),
  )
  for modifier in [@engine.mod_ctrl, @engine.mod_meta] {
    replay.driver().set_primary_mod(modifier)
    replay.key(31U, modifiers=modifier, chars="o")
    assert_true(desktop_request(replay.s()) is None)
  }
}

///|
// Elm: p66 desktop opens files through AX and shortcuts at both layouts
test "p66 desktop opens files through AX and shortcuts at both layouts" {
  for width in [1100.0F, 680.0F] {
    let original = p64_import_original()
    let replay = rig(initial=desktop_state(original, None), w=width)
    assert_true(desktop_request(replay.s()) is None)

    let open = replay.node(Button, "Open files")
    assert_true(replay.driver().push_ax_action_packed(1, open.packed_id))
    assert_true(desktop_request(replay.s()) is Some((1, Choose)))
    replay.tick(settle=true)
    assert_true(desktop_request(replay.s()) is Some((1, Choose)))

    replay.key(31U, modifiers=@engine.mod_ctrl, chars="o")
    assert_true(desktop_request(replay.s()) is Some((2, Choose)))
    replay.driver().set_primary_mod(@engine.mod_meta)
    replay.key(31U, modifiers=@engine.mod_meta, chars="o")
    assert_true(desktop_request(replay.s()) is Some((3, Choose)))
  }
}

///|
fn p66_recent_button(replay : Rig, basename : String) -> AxNode raise {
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
// Elm: p66 recent buttons send their stable IDs after reordering and clear via the host
test "p66 recent buttons send their stable IDs after reordering and clear via the host" {
  let replay = rig(initial=desktop_state(p64_import_original(), None))
  let report = (41UL, "report.log")
  let notes = (612UL, "notes.txt")
  replay.send(RecentFiles([report, notes]))
  replay.tick(settle=true)
  let recent = replay.node(Tab(false), "Recent")
  assert_true(replay.driver().push_ax_action_packed(1, recent.packed_id))
  replay.tick(settle=true)
  let _ = replay.node(Tab(true), "Recent")

  let button = p66_recent_button(replay, "report.log")
  assert_true(replay.driver().push_ax_action_packed(1, button.packed_id))
  assert_true(desktop_request(replay.s()) is Some((1, Reopen(41UL))))

  replay.send(RecentFiles([notes, report]))
  replay.tick(settle=true)
  let button = p66_recent_button(replay, "report.log")
  assert_true(replay.driver().push_ax_action_packed(1, button.packed_id))
  assert_true(desktop_request(replay.s()) is Some((2, Reopen(41UL))))
  replay.tick(settle=true)
  let button = p66_recent_button(replay, "notes.txt")
  assert_true(replay.driver().push_ax_action_packed(1, button.packed_id))
  assert_true(desktop_request(replay.s()) is Some((3, Reopen(612UL))))

  replay.tick(settle=true)
  let clear = replay.node(Button, "Clear recent")
  assert_true(replay.driver().push_ax_action_packed(1, clear.packed_id))
  assert_true(desktop_request(replay.s(), after=3) is Some((4, Forget)))
  replay.send(RecentFiles([]))
  replay.tick(settle=true)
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
// Elm: p66 desktop preferences restore and reflect subsequent settings changes
test "p66 desktop preferences restore and reflect subsequent settings changes" {
  let original = p64_import_original()
  assert_eq(
    desktop_preferences(desktop_state(original, None)),
    (false, 232.0F, 14),
  )
  let replay = rig(initial=desktop_state(original, Some((true, 288.0F, 17))))
  assert_eq(desktop_preferences(replay.s()), (true, 288.0F, 17))
  replay.key(@engine.vk_f4)
  replay.click(replay.node(Switch(true), "Dark mode"))
  replay.click(replay.node(Group, "Resize sidebar, 288 pt"))
  replay.key(@engine.vk_home)
  let slider = replay.node(Group, "Text size, 17")
  assert_true(replay.driver().focus_id(slider.id()))
  replay.key(@engine.vk_left)
  assert_eq(desktop_preferences(replay.s()), (false, 164.0F, 16))
}

///|
// Elm: p66 only a fully committed desktop batch advances the committed ticket
test "p66 only a fully committed desktop batch advances the committed ticket" {
  let replay = rig(initial=desktop_state(p64_import_original(), None))
  assert_eq(committed_ticket(replay.s()), 0)

  replay.send(LocalBegin(1, 2))
  replay.send(import_file(1, "first.log", "alpha"))
  replay.tick(settle=true)
  assert_true(accepts_import(replay.s(), 1))
  assert_eq(committed_ticket(replay.s()), 0)
  replay.send(import_file(1, "second.log", "beta"))
  replay.tick(settle=true)
  let committed = replay.s()
  assert_eq(committed_ticket(committed), 1)
  assert_eq(committed.docs.map(doc => doc.name), ["first.log", "second.log"])

  replay.send(LocalBegin(2, 2))
  replay.send(import_file(2, "partial.log", "discard"))
  replay.send(import_error(2, "Read failed"))
  replay.tick(settle=true)
  assert_false(accepts_import(replay.s(), 2))
  assert_eq(committed_ticket(replay.s()), 1)
  assert_committed_view(replay.s(), committed)

  replay.send(LocalBegin(3, 2))
  replay.send(import_file(3, "replaced.log", "discard"))
  replay.send(LocalBegin(4, 1))
  replay.send(import_file(3, "late.log", "discard"))
  replay.send(import_error(3, "Late read failure"))
  replay.send(import_file(4, "replacement.log", "line\n".repeat(9000)))
  replay.tick()
  assert_false(accepts_import(replay.s(), 3))
  assert_true(accepts_import(replay.s(), 4))
  assert_eq(committed_ticket(replay.s()), 1)
  assert_committed_view(replay.s(), committed)

  replay.tick(settle=true)
  let complete = replay.s()
  assert_false(accepts_import(complete, 4))
  assert_eq(committed_ticket(complete), 4)
  assert_eq(complete.docs.map(doc => doc.name), ["replacement.log"])
  assert_eq(complete.docs[0].lines.length(), 9001)
}

///|
// Elm: p66 Clear recent followed by Ctrl+O
test "p66 Clear recent followed by Ctrl+O" {
  let replay = rig(initial=desktop_state(p64_import_original(), None))
  replay.send(RecentFiles([(9UL, "a.txt")]))
  replay.send(Navigate(Recent))
  replay.tick(settle=true)
  let node = replay.node(Button, "Clear recent")
  let { x, y, w, h, } = node.rect
  let px = x + w / 2.0
  let py = y + h / 2.0
  replay.driver().push_pointer(px, py, Down)
  replay.driver().push_pointer(px, py, Up)
  replay.key(31U, modifiers=@engine.mod_ctrl, chars="o")
  let state = replay.s()
  assert_true(recent_files(state).is_empty())
  assert_true(desktop_request(state, after=0) is Some((1, Forget)))
  assert_true(desktop_request(state, after=1) is Some((2, Choose)))
  assert_true(desktop_request(state, after=2) is None)
}
