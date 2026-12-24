///|
fn moonbit_editor(text : String) -> @widgets.CodeEditor {
  let f = fx()
  @widgets.CodeEditor::new(f.driver, f.scope, text, language=MoonBit)
}

///|
test "incremental spans match fresh highlighting across UTF-16 edits, splits and joins" {
  let tail = "\nreturn true"
  let ed = moonbit_editor("😀 let x = 1" + tail)
  assert_eq(ed.display_spans()[0].start, 3)
  for
    text in [
      "😀 let x = \"a\\\"b\" // 1" + tail,
      "😀 let x = \"a\\\"b // 1" + tail,
      "😀 let x = \"a\\\"\nb // 1" + tail,
      "😀 let x = \"a\\\"\nb //\n 1" + tail,
      "😀 let x = \"a\\\"\nb // 1" + tail,
      "let x = '文'\n// 😀\nb // 1" + tail,
      "let x = '文'\nb // 1" + tail,
      "let x = '文'\nb // 1" + tail + "\n",
      "",
      tail,
    ] {
    assert_true(ed.buffer().set_text(text))
    assert_eq(
      ed.display_spans(),
      moonbit_editor(text).display_spans(),
      msg=text,
    )
  }
}

///|
test "local edits including line insertion and deletion reuse a long suffix" {
  let prefix = "let n = 1\n".repeat(1000)
  let suffix = "return false\n".repeat(1000)
  let ed = moonbit_editor(prefix + "let x = 2\n" + suffix)
  assert_false(ed.display_spans().is_empty())
  // Removing a whole line can reuse both neighbors without lexing either.
  for
    (middle, minimum) in [
      ("let x = 30\n", 1),
      ("// 😀\nlet x = 30\n", 1),
      ("let x = 30\n", 0),
    ] {
    let text = prefix + middle + suffix
    assert_true(ed.buffer().set_text(text))
    let count = ed.last_relexed_lines()
    assert_true(
      minimum <= count && count <= 4,
      msg="\{middle}relexed \{count} lines",
    )
    assert_true(
      ed.display_spans() == moonbit_editor(text).display_spans(),
      msg=middle,
    )
    assert_eq(ed.last_relexed_lines(), count)
  }
}

///|
test "plain text skips lexing before and after edits" {
  let (_, ed) = editor_fx("let x = 42")
  assert_eq(ed.last_relexed_lines(), 0)
  assert_true(ed.display_spans().is_empty())
  assert_true(ed.buffer().set_text("// 😀\nreturn true"))
  assert_true(ed.display_spans().is_empty())
  assert_eq(ed.last_relexed_lines(), 0)
}

///|
test "app syntax propagates until states converge and skips oversized lines" {
  let (_, ed) = editor_fx("open\ninside\nend\nlast")
  ed.set_syntax(
    (line, state) => {
      let spans = if state == 1 {
        [@engine.TextRun::colored(0, line.length(), @nb.Color::rgb(1, 2, 3))]
      } else {
        []
      }
      (
        spans,
        match line {
          "open" => 1
          "end" => 0
          _ => state
        },
      )
    },
    comment=";",
    pairs="[]",
  )
  assert_eq(ed.display_spans().length(), 2)
  assert_true(ed.buffer().set_text("x\ninside\nend\nlast"))
  assert_eq(ed.last_relexed_lines(), 3)
  assert_true(ed.display_spans().is_empty())
  assert_true(ed.buffer().set_text("x".repeat(8193)))
  assert_eq(ed.last_relexed_lines(), 0)
  assert_true(ed.buffer().set_text("[[x]]"))
  ed.set_selections([(0, 0)]) |> ignore
  assert_true(ed.match_bracket())
  assert_eq(ed.selection_range(), (4, 5))
  assert_true(ed.toggle_comment())
  assert_eq(ed.text(), ";[[x]]")
  assert_true(ed.toggle_comment())
  assert_eq(ed.text(), "[[x]]")
}

///|
test "auto close and indent are single undo steps" {
  let v = EditorFixture::new("")
  v.ed.set_syntax((_, _) => ([], 0), pairs="[]", indent=_ => "  ")
  v.click("Code editor")
  v.insert("[")
  assert_eq(v.ed.text(), "[]")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "")
  v.insert("\n")
  assert_eq(v.ed.text(), "\n  ")
}
