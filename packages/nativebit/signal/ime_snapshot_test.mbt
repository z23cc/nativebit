///|
fn snapshot_field(
  initial : String,
  filter~ : @signal.InputFilterSpec = @signal.InputFilterSpec::default(),
) -> (@signal.SceneDriver, @signal.TextBuffer, @signal.NodeHandle) raise {
  let (driver, buffer, node) = field_fixture(initial~, filter~)
  buffer.keep_history()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  assert_true(driver.focus_id(node.id()))
  (driver, buffer, node)
}

///|
test "IME snapshot refuses busy input without replay and compares the full before model" {
  let (d, b, _) = snapshot_field("ab")
  let before = d.ime_model().unwrap()
  let after = { ..before, text: "abc", sel_start: 3, }
  d.invoke_app(() => {
    try! assert_false(d.apply_ime_snapshot(before, after))
    try! assert_eq(d.pending_input(), 0)
  })
  assert_eq(d.ime_model(), Some(before))
  for
    stale in [
      { ..before, text: "xy", },
      { ..before, sel_start: 1, },
      { ..before, marked_start: 0, marked_len: 2, },
    ] {
    assert_false(d.apply_ime_snapshot(stale, after))
  }
  assert_eq(d.ime_model(), Some(before))
  assert_eq(d.take_actions(), [])
  assert_false(b.can_undo())
  assert_true(d.apply_ime_snapshot(before, after))
  assert_eq(d.ime_model(), Some(after))
}

///|
test "IME snapshots cannot cross owners even when both fields are empty" {
  let (d, a, first, b, second) = two_fields()
  assert_true(d.focus_id(first.id()))
  let old = d.ime_model().unwrap()
  assert_true(d.focus_id(second.id()))
  let current = d.ime_model().unwrap()
  assert_true(old.session != current.session)
  let edit = { ..current, text: "x", sel_start: 1, }
  let late = { ..edit, session: old.session, }
  assert_false(d.apply_ime_snapshot(old, late))
  assert_false(d.apply_ime_snapshot(old, edit))
  assert_false(d.apply_ime_snapshot(current, late))
  assert_eq(d.ime_model(), Some(current))
  assert_eq((a.text(), b.text()), ("", ""))
  assert_eq(d.take_actions(), [])
}

///|
test "IME snapshots only edit plain single-line fields" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = d.root_scope()
  let secret = @signal.SecretBuffer::new(scope)
  let multiline = @signal.TextBuffer::new(scope, multiline=true)
  let password = d
    .mount_secret_field(scope, root, 2UL, secret, layout=field_layout())
    .unwrap()
  let area = d
    .mount_text_field(scope, root, 3UL, multiline, layout=field_layout())
    .unwrap()
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  for node in [password, area] {
    assert_true(d.focus_id(node.id()))
    let before = d.ime_model().unwrap()
    assert_false(
      d.apply_ime_snapshot(before, { ..before, text: "x", sel_start: 1, }),
    )
    assert_eq(d.ime_model(), Some(before))
  }
  assert_false(secret.has_value())
  assert_eq(multiline.text(), "")
  assert_eq(d.take_actions(), [])
}

///|
test "IME snapshot deletes around a composition and finishes in place as one undo step" {
  let (d, b, node) = snapshot_field("abcd")
  let start = d.ime_model().unwrap()
  let at = { ..start, sel_start: 2, }
  assert_true(d.apply_ime_snapshot(start, at))
  let marked = {
    ..at,
    text: "abn😀icd",
    marked_start: 2,
    marked_len: 4,
    sel_start: 3,
    sel_len: 2,
  }
  assert_true(d.apply_ime_snapshot(at, marked))
  assert_eq(d.ime_model(), Some(marked))
  assert_eq(b.text(), "abcd")
  assert_eq(d.take_actions(), [])
  // Delete b and c, retaining both the mark and its selected emoji.
  let trimmed = { ..marked, text: "an😀id", marked_start: 1, sel_start: 2, }
  assert_true(d.apply_ime_snapshot(marked, trimmed))
  assert_eq(d.ime_model(), Some(trimmed))
  assert_eq((b.text(), b.marked()), ("ad", "n😀i"))
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  assert_false(b.can_undo())
  let finished = {
    ..trimmed,
    marked_start: -1,
    marked_len: 0,
    sel_start: 4,
    sel_len: 0,
  }
  assert_true(d.apply_ime_snapshot(trimmed, finished))
  assert_eq(d.ime_model(), Some(finished))
  assert_eq(b.text(), "an😀id")
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  assert_true(b.undo())
  assert_eq(d.ime_model(), Some(at))
  assert_false(b.can_undo())
  assert_true(b.redo())
  assert_eq(d.ime_model(), Some(finished))
}

///|
test "IME snapshots preserve UTF-16 selections and replace emoji sharing a high surrogate" {
  let (d, b, node) = snapshot_field("ax😀yb")
  let start = d.ime_model().unwrap()
  let selected = { ..start, sel_start: 2, sel_len: 2, }
  assert_true(d.apply_ime_snapshot(start, selected))
  assert_eq(b.selected_text(), "😀")
  assert_false(b.is_dirty())
  assert_eq(d.take_actions(), [])
  let trimmed = { ..selected, text: "a😀b", sel_start: 1, }
  assert_true(d.apply_ime_snapshot(selected, trimmed))
  assert_eq(d.ime_model(), Some(trimmed))
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  let changed = { ..trimmed, text: "a😁b", sel_start: 3, sel_len: 0, }
  assert_true(d.apply_ime_snapshot(trimmed, changed))
  assert_eq(d.ime_model(), Some(changed))
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  assert_true(b.undo())
  assert_eq(d.ime_model(), Some(trimmed))
}

///|
test "IME snapshot rejects malformed UTF-16 ranges without installing any text" {
  let (d, b, _) = snapshot_field("a")
  let before = d.ime_model().unwrap()
  let edit = { ..before, text: "a😀", sel_start: 3, }
  for
    invalid in [
      { ..edit, sel_start: -1, },
      { ..edit, sel_len: 2147483647, },
      { ..edit, sel_start: 2, },
      { ..edit, sel_start: 1, sel_len: 1, },
      { ..edit, marked_len: 1, },
      { ..edit, marked_start: 2, marked_len: 1, },
      { ..edit, marked_start: 1, marked_len: 2147483647, },
    ] {
    assert_false(d.apply_ime_snapshot(before, invalid))
    assert_eq(d.ime_model(), Some(before))
  }
  assert_false(b.is_dirty())
  assert_false(b.can_undo())
  assert_eq(d.take_actions(), [])
}

///|
test "IME snapshot reports processed on filter refusal and reconciles a filtered commit once" {
  // The programmatic seed is outside the edit and must not be refiltered.
  let (d, b, node) = snapshot_field("Q2", filter=digits_only)
  let before = d.ime_model().unwrap()
  assert_true(
    d.apply_ime_snapshot(before, { ..before, text: "Q2x", sel_start: 3, }),
  )
  assert_eq(d.ime_model(), Some(before))
  assert_eq(b.rejected(), 1)
  assert_false(b.is_dirty())
  assert_false(b.can_undo())
  assert_eq(d.take_actions(), [])
  let marked = {
    ..before,
    text: "Q23x4",
    sel_start: 5,
    marked_start: 2,
    marked_len: 3,
  }
  assert_true(d.apply_ime_snapshot(before, marked))
  assert_eq(d.ime_model(), Some(marked))
  assert_eq(b.rejected(), 1)
  assert_eq(d.take_actions(), [])
  let finish = { ..marked, marked_start: -1, marked_len: 0, }
  assert_true(d.apply_ime_snapshot(marked, finish))
  assert_eq(d.ime_model(), Some({ ..before, text: "Q234", sel_start: 4, }))
  assert_eq(b.rejected(), 2)
  assert_true(b.is_dirty())
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  assert_true(b.undo())
  assert_eq(d.ime_model(), Some(before))
}

///|
test "IME insertion before a full field reserves the unchanged digits when finishing a mark" {
  let (d, b, _) = snapshot_field("1234", filter=digits_only)
  let initial = d.ime_model().unwrap()
  assert_true(d.push_ime_marked("5", session=initial.session))
  let before = d.ime_model().unwrap()
  assert_eq(before.text, "12345")
  let after = { ..initial, text: "912345", sel_start: 1, }
  assert_true(
    d.apply_ime_snapshot(before, after, replace_start=0, replace_end=0),
  )
  assert_eq(d.ime_model().unwrap().text, "1234")
  assert_false(b.is_composing())
  assert_false(b.can_undo())
  assert_eq(d.take_actions(), [])
}

///|
test "IME refusal preserves the replaced digit when a separate mark is also refused" {
  let (d, b, _) = snapshot_field("12", filter=digits_only)
  let initial = d.ime_model().unwrap()
  assert_true(d.push_ime_marked("q", session=initial.session))
  let before = d.ime_model().unwrap()
  assert_eq(before.text, "12q")
  let after = { ..initial, text: "x2q", sel_start: 1, }
  assert_true(
    d.apply_ime_snapshot(before, after, replace_start=0, replace_end=1),
  )
  assert_eq(d.ime_model().unwrap().text, "12")
  assert_false(b.is_composing())
  assert_false(b.can_undo())
  assert_eq(d.take_actions(), [])
}

///|
test "IME filters the whole explicit replacement even when it shares a prefix" {
  let (d, b, node) = snapshot_field("12", filter=digits_only)
  let before = d.ime_model().unwrap()
  let after = { ..before, text: "1x", sel_start: 2, }
  assert_true(
    d.apply_ime_snapshot(before, after, replace_start=0, replace_end=2),
  )
  assert_eq(d.ime_model(), Some({ ..before, text: "1", sel_start: 1, }))
  assert_eq(b.rejected(), 1)
  assert_eq(d.take_actions(), [TextEdited(node.key())])
  assert_true(b.undo())
  assert_eq(d.ime_model(), Some(before))
}

///|
test "IME validates the UTF-16 replacement range and both unchanged sides before editing" {
  let (d, b, node) = snapshot_field("a😀b")
  let before = d.ime_model().unwrap()
  let after = { ..before, text: "aXb", sel_start: 2, }
  for
    (start, end) in [(-1, 3), (1, -1), (-2, -2), (3, 1), (1, 5), (2, 3), (1, 2)] {
    assert_false(
      d.apply_ime_snapshot(before, after, replace_start=start, replace_end=end),
    )
    assert_eq(d.ime_model(), Some(before))
  }
  for text in ["zXb", "aXz"] {
    assert_false(
      d.apply_ime_snapshot(
        before,
        { ..after, text, },
        replace_start=1,
        replace_end=3,
      ),
    )
    assert_eq(d.ime_model(), Some(before))
  }
  assert_false(b.is_dirty())
  assert_false(b.can_undo())
  assert_eq(d.take_actions(), [])
  assert_true(
    d.apply_ime_snapshot(before, after, replace_start=1, replace_end=3),
  )
  assert_eq(d.ime_model(), Some(after))
  assert_eq(d.take_actions(), [TextEdited(node.key())])
}
