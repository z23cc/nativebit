///|
test "multi selections align UTF-16 boundaries and merge overlaps but not neighbors" {
  let (_, ed) = editor_fx("a😀bcde")
  assert_true(ed.set_selections([(6, 4), (2, 2), (99, 99), (99, 99)]))
  assert_eq(ed.selections(), [(4, 6), (1, 1), (7, 7)])
  assert_eq(ed.selection_range(), (4, 6))
  assert_true(ed.set_selections([(4, 6), (2, 4)]))
  assert_eq(ed.selections(), [(4, 6), (1, 4)])
  assert_true(ed.add_selection(5, 7))
  assert_eq(ed.selections(), [(4, 7), (1, 4)])
  assert_false(ed.add_selection(4, 1))
  assert_true(ed.clear_secondary_selections())
  assert_eq(ed.selections(), [(4, 7)])
  assert_false(ed.clear_secondary_selections())
  assert_false(ed.can_undo())
}

///|
test "select next expands a caret to its word then promotes each match and wraps once" {
  let (_, ed) = editor_fx("foo 😀 foo foo")
  assert_true(ed.set_selections([(8, 8)]))
  assert_true(ed.select_next_occurrence())
  assert_eq(ed.selections(), [(7, 10)])
  assert_true(ed.select_next_occurrence())
  assert_eq(ed.selections(), [(11, 14), (7, 10)])
  assert_true(ed.select_next_occurrence())
  assert_eq(ed.selection_range(), (0, 3))
  assert_eq(ed.selections(), [(0, 3), (7, 10), (11, 14)])
  assert_false(ed.select_next_occurrence())
  assert_eq(ed.selections(), [(0, 3), (7, 10), (11, 14)])
}

///|
test "multi replace rebases the primary and restores all ranges in one undo and redo" {
  let (_, ed) = editor_fx("a bc def")
  let ranges = [(5, 8), (0, 1), (2, 4)]
  let carets = [(8, 8), (2, 2), (5, 5)]
  assert_true(ed.set_selections(ranges))
  assert_true(ed.replace_selections("😀"))
  assert_eq(ed.text(), "😀 😀 😀")
  assert_eq(ed.selections(), carets)
  assert_eq(ed.selection_range(), (8, 8))
  assert_true(ed.undo())
  assert_eq(ed.text(), "a bc def")
  assert_eq(ed.selections(), ranges)
  assert_false(ed.can_undo())
  assert_true(ed.redo())
  assert_eq(ed.text(), "😀 😀 😀")
  assert_eq(ed.selections(), carets)
  assert_false(ed.can_redo())
}

///|
fn record_primary_edit(
  ed : @widgets.CodeEditor,
  kind : @engine.EditOpKind,
  before : @engine.TextEditState,
) -> Unit {
  let after = ed.buffer().state()
  let op = @engine.EditOp::from_diff(
    kind,
    before.text,
    (before.anchor, before.focus),
    after.text,
    (after.anchor, after.focus),
  )
  ed.record(op.unwrap())
}

///|
test "record mirrors typing and multiline paste at the updated carets" {
  let (_, ed) = editor_fx("a b")
  let buf = ed.buffer()
  assert_true(ed.set_selections([(3, 3), (1, 1)]))
  let before = buf.state()
  assert_true(buf.insert_text("!"))
  record_primary_edit(ed, Insert, before)
  assert_eq(ed.text(), "a! b!")
  assert_eq(ed.selections(), [(5, 5), (2, 2)])
  let typed = buf.state()
  assert_true(buf.insert_text("\n😀"))
  record_primary_edit(ed, Paste, typed)
  assert_eq(ed.text(), "a!\n😀 b!\n😀")
  assert_eq(ed.selections(), [(11, 11), (5, 5)])
  assert_true(ed.undo())
  assert_eq(ed.text(), "a! b!")
  assert_eq(ed.selections(), [(5, 5), (2, 2)])
}

///|
test "record mirrors backspace by the preceding character at each caret" {
  let (_, ed) = editor_fx("a😀 bx")
  let buf = ed.buffer()
  assert_true(ed.set_selections([(6, 6), (3, 3)]))
  let before = buf.state()
  assert_true(buf.apply_selector(@engine.sel_delete_backward))
  record_primary_edit(ed, Delete, before)
  assert_eq(ed.text(), "a b")
  assert_eq(ed.selections(), [(3, 3), (1, 1)])
  assert_true(ed.undo())
  assert_eq(ed.text(), "a😀 bx")
}

///|
test "IME preedit stays at the primary and only the commit is mirrored" {
  let (_, ed) = editor_fx("a b")
  let buf = ed.buffer()
  assert_true(ed.set_selections([(1, 1), (3, 3)]))
  let before = buf.state()
  assert_true(buf.set_marked("n"))
  assert_true(buf.set_marked("ni"))
  assert_eq(buf.display(), "ani b")
  assert_true(ed.display_spans().is_empty())
  assert_true(buf.commit("你"))
  record_primary_edit(ed, ImeCommit, before)
  assert_eq(ed.text(), "a你 b你")
  assert_eq(ed.selections(), [(2, 2), (5, 5)])
  assert_true(ed.undo())
  assert_eq(ed.text(), "a b")
  assert_false(ed.can_undo())
}

///|
test "neither secondary ranges nor primary selection recolor matches or adjacent scalars" {
  let (_, ed) = editor_fx("😀 aa bb cc")
  assert_true(ed.set_query("bb"))
  let spans = ed.display_spans()
  assert_eq(spans.map(s => (s.start, s.end)), [(6, 8)])
  assert_true(ed.set_selections([(6, 8), (9, 11), (3, 5)]))
  assert_true(ed.display_spans() == spans)
  assert_true(ed.set_selections([(6, 6), (3, 3), (11, 11)]))
  assert_true(ed.display_spans() == spans)
  assert_true(ed.clear_secondary_selections())
  assert_true(ed.display_spans() == spans)
}

///|
test "mounted editor mirrors typing and IME commit and undoes each as one edit" {
  let v = EditorFixture::new("a b")
  v.click("Code editor")
  let d = v.f.driver
  assert_true(v.ed.set_selections([(1, 1), (3, 3)]))
  v.insert("!")
  assert_eq(v.ed.text(), "a! b!")
  assert_true(d.push_ime_marked("ni", session=d.ime_session()))
  v.frame()
  assert_eq(v.ed.buffer().display(), "a!ni b!")
  assert_eq(v.ed.text(), "a! b!")
  assert_true(d.push_ime_commit("你", session=d.ime_session()))
  v.frame()
  assert_eq(v.ax("Code editor").value, "a!你 b!你")
  d.set_primary_mod(@engine.mod_meta)
  for expected in ["a! b!", "a b"] {
    assert_eq(d.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'z')), L3)
    v.frame()
    assert_eq(v.ax("Code editor").value, expected)
  }
  assert_eq(v.ed.selections(), [(1, 1), (3, 3)])
  assert_false(v.ed.can_undo())
}

///|
test "single edit after undo discards the multi-selection redo branch" {
  let v = EditorFixture::new("a b")
  v.click("Code editor")
  assert_true(v.ed.set_selections([(1, 1), (3, 3)]))
  v.insert("!")
  assert_true(v.ed.undo())
  assert_true(v.ed.clear_secondary_selections())
  v.insert("?")
  assert_false(v.ed.can_redo())
  assert_false(v.ed.redo())
  assert_true(v.ed.undo())
  assert_eq(v.ed.selections(), [(1, 1)])
  assert_true(v.ed.redo())
  assert_eq(v.ed.text(), "a? b")
  assert_eq(v.ed.selections(), [(2, 2)])
}

///|
test "Tab and Shift+Tab affect each selected line once without replacing selections" {
  let v = EditorFixture::new("a b\nc d")
  v.click("Code editor")
  let before = [(0, 1), (2, 3), (4, 5)]
  assert_true(v.ed.set_selections(before))
  v.frame()
  let d = v.f.driver
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  v.frame()
  assert_eq(v.ed.text(), "\ta b\n\tc d")
  assert_eq(v.ed.selections(), [(1, 2), (3, 4), (6, 7)])
  ignore(d.push_key(@signal.KeyInput::selector(@engine.sel_insert_backtab)))
  v.frame()
  assert_eq(v.ed.text(), "a b\nc d")
  assert_eq(v.ed.selections(), before)
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "\ta b\n\tc d")
}

///|
test "multi-cut exports every selection in document order and undo restores both" {
  let v = EditorFixture::new("first second")
  v.click("Code editor")
  let d = v.f.driver
  d.set_primary_mod(@engine.mod_meta)
  assert_true(v.ed.set_selections([(6, 12), (0, 5)]))
  v.frame()
  for key in ['c', 'x'] {
    ignore(d.push_key(@signal.KeyInput::chord(@engine.mod_meta, key)))
    v.frame()
    assert_true(d.take_actions().any(a => a is ClipboardWrite("first\nsecond")))
  }
  assert_eq(v.ed.text(), " ")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "first second")
  assert_eq(v.ed.selections(), [(6, 12), (0, 5)])
}

///|
test "identical replacements preserve all carets through typing and IME commit" {
  for input in ["x", "字"] {
    let v = EditorFixture::new(input + " " + input)
    v.click("Code editor")
    assert_true(v.ed.set_selections([(2, 3), (0, 1)]))
    v.frame()
    if input == "字" {
      let d = v.f.driver
      ignore(d.push_ime_marked("zi", session=d.ime_session()))
      v.frame()
      ignore(d.push_ime_commit(input, session=d.ime_session()))
      v.frame()
    } else {
      v.insert(input)
    }
    assert_eq(v.ed.selections(), [(3, 3), (1, 1)])
    assert_false(v.ed.can_undo())
    v.insert("y")
    assert_eq(v.ed.text(), input + "y " + input + "y")
  }
}

///|
test "word deletion resolves the word boundary at each caret" {
  let v = EditorFixture::new("abc hello")
  v.click("Code editor")
  assert_true(v.ed.set_selections([(9, 9), (3, 3)]))
  ignore(
    v.f.driver.push_key(
      @signal.KeyInput::selector(@engine.sel_delete_word_backward),
    ),
  )
  v.frame()
  assert_eq(v.ed.text(), " ")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "abc hello")
}

///|
test "distant replacements retain undo history and charge only changed text" {
  let gap = "a".repeat(500001)
  let original = "x" + gap + "x"
  let ed = moonbit_editor(original)
  assert_true(ed.set_selections([(0, 1), (500002, 500003)]))
  assert_true(ed.replace_selections("y"))
  assert_true(ed.undo())
  assert_true(ed.text() == original)
  assert_true(ed.redo())
  assert_true(ed.text() == "y" + gap + "y")
}
