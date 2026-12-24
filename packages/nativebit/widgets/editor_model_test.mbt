///|
fn editor_fx(text : String) -> (Fx, @widgets.CodeEditor) {
  let f = fx()
  let editor = @widgets.CodeEditor::new(f.driver, f.scope, text)
  (f, editor)
}

///|
test "find uses literal case-sensitive nonoverlapping matches and wraps" {
  let (_, ed) = editor_fx("😀 aaa aa AA a.a")
  let original = ed.selection_range()
  assert_true(ed.set_query("aa"))
  assert_eq(ed.match_count(), 2)
  assert_eq(ed.selection_range(), original)
  assert_true(ed.find_next())
  assert_eq(ed.selection_range(), (3, 5))
  assert_true(ed.find_next())
  assert_eq(ed.selection_range(), (7, 9))
  assert_true(ed.find_next())
  assert_eq(ed.selection_range(), (3, 5))
  assert_true(ed.find_previous())
  assert_eq(ed.selection_range(), (7, 9))
  assert_true(ed.find_next())
  assert_true(ed.set_query("a.a"))
  assert_eq(ed.match_count(), 1)
  assert_true(ed.find_next())
  assert_eq(ed.selection_range(), (13, 16))
  assert_true(ed.set_query(""))
  assert_eq(ed.match_count(), 0)
  assert_false(ed.find_next())
  assert_eq(ed.selection_range(), (13, 16))
  assert_false(ed.can_undo())
}

///|
test "replace current selects the next match at its updated UTF-16 range" {
  let (_, ed) = editor_fx("😀 aa AA aa")
  assert_true(ed.set_query("aa"))
  assert_true(ed.set_replacement("x"))
  assert_true(ed.find_next())
  assert_eq(ed.selection_range(), (3, 5))
  assert_true(ed.replace_current())
  assert_eq(ed.text(), "😀 x AA aa")
  assert_eq(ed.match_count(), 1)
  assert_eq(ed.selection_range(), (8, 10))
  assert_true(ed.can_undo())
}

///|
test "replace all is a single undoable edit even when replacement contains the query" {
  let original = "😀aaaa\nAA aa"
  let updated = "😀aaa😀aaa😀\nAA aaa😀"
  let (_, ed) = editor_fx(original)
  assert_true(ed.set_query("aa"))
  assert_true(ed.set_replacement("aaa😀"))
  assert_eq(ed.match_count(), 3)
  assert_true(ed.replace_all())
  assert_eq(ed.text(), updated)
  assert_eq(ed.match_count(), 3)
  assert_true(ed.can_undo())
  assert_false(ed.can_redo())
  assert_true(ed.undo())
  assert_eq(ed.text(), original)
  assert_eq(ed.match_count(), 3)
  assert_false(ed.can_undo())
  assert_true(ed.can_redo())
  assert_true(ed.redo())
  assert_eq(ed.text(), updated)
  assert_false(ed.can_redo())
}

///|
test "code editor view: typing records history and undo restores" {
  let (f, ed) = editor_fx("let x = 1")
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=480.0,
    height=320.0,
  )
  f.frame()
  f.click(field)
  f.frame()
  assert_eq(f.focused(), field.id())
  assert_true(f.driver.push_key(@signal.KeyInput::text("!")) is L1)
  assert_true(ed.text().contains("!"))
  assert_true(ed.can_undo())
  assert_eq(
    f.driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'z')),
    L3,
  )
  assert_eq(ed.text(), "let x = 1")
}

///|
test "word and case filters and variable-length capture replacements share ranges" {
  let (_, e) = editor_fx("cat Cat scatter Cat42 Cat123")
  e.set_query("cat") |> ignore
  e.find_options(ignore_case=true, whole_word=true)
  assert_eq(e.match_count(), 2)
  e.find_options(regex=true)
  e.set_query("(Cat)([0-9]+)") |> ignore
  assert_eq(e.match_count(), 2)
  assert_true(e.find_next())
  assert_eq(e.selection_range(), (16, 21))
  e.set_replacement("$2-$1") |> ignore
  assert_true(e.replace_current())
  assert_eq(e.text(), "cat Cat scatter 42-Cat Cat123")
  assert_true(e.undo())
  assert_true(e.replace_all())
  assert_eq(e.text(), "cat Cat scatter 42-Cat 123-Cat")
  assert_true(e.undo())
  e.set_query("(") |> ignore
  assert_eq(e.find_error(), "Invalid regex")
  e.set_query("a*") |> ignore
  assert_eq(e.match_count(), 5)
}

///|
test "regex budget refuses hostile input without partial replacement" {
  let (_, e) = editor_fx("a\n".repeat(100000))
  e.find_options(regex=true)
  e.set_query("(a+)+b") |> ignore
  assert_eq(e.find_error(), "Search limit")
  assert_false(e.replace_all())
  e.buffer().set_text("a".repeat(4000)) |> ignore
  e.set_query("a") |> ignore
  assert_eq(e.find_error(), "Search limit")
  assert_eq(e.match_count(), 0)
}
