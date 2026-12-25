///|
fn assist_caret(f : Fx, ed : @widgets.CodeEditor, at : Int32) -> Unit {
  let doc = ed.buffer()
  ignore(
    f.driver.set_edit_state(doc, { ..doc.state(), anchor: at, focus: at, }),
  )
}

///|
fn assist_fx(
  source : String,
) -> (Fx, @widgets.CodeEditor, @widgets.EditorAssist) {
  let f = fx()
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, source, language=MoonBit)
  assist_caret(f, ed, source.length())
  (f, ed, @widgets.EditorAssist::new(f.scope, ed))
}

///|
test "MoonBit completion combines keywords and document symbols and wraps" {
  let (_, ed, assist) = assist_fx("fn lemon() { le")
  assert_true(assist.complete())
  let items = assist.completions()
  assert_true(items.contains("let"))
  assert_true(items.contains("lemon"))
  assert_eq(assist.completion_index(), 0)
  assert_true(assist.previous_completion())
  assert_eq(assist.completion_index(), items.length() - 1)
  assert_true(assist.next_completion())
  assert_eq(assist.completion_index(), 0)
  assert_true(assist.cancel_completion())
  assert_true(assist.completions().is_empty())
  assert_eq(assist.completion_index(), -1)
  assert_false(assist.accept_completion())
  assert_false(ed.can_undo())
}

///|
test "accept replaces the UTF-16 prefix up to the caret as one undoable edit" {
  let original = "😀 pri + 1"
  let (f, ed, assist) = assist_fx(original)
  assist_caret(f, ed, 6)
  let req = assist.request_completion().unwrap()
  assert_eq(req.source, original)
  assert_eq((req.start, req.end, req.prefix), (3, 6, "pri"))
  assert_true(assist.publish_completions(req, ["print", "println"]))
  assert_true(assist.next_completion())
  let chosen = assist.completions()[1]
  assert_true(assist.accept_completion())
  assert_eq(ed.text(), "😀 " + chosen + " + 1")
  let end = 3 + chosen.length()
  assert_eq(ed.selection_range(), (end, end))
  assert_eq(assist.completion_index(), -1)
  assert_true(ed.undo())
  assert_eq(ed.text(), original)
  assert_false(ed.can_undo())
  assert_true(ed.redo())
  assert_eq(ed.text(), "😀 " + chosen + " + 1")
}

///|
test "completion rejects superseded, cancelled and displaced requests" {
  let (f, ed, assist) = assist_fx("pri")
  let old = assist.request_completion().unwrap()
  let current = assist.request_completion().unwrap()
  assert_false(assist.publish_completions(old, ["private"]))
  assert_true(assist.publish_completions(current, ["print"]))
  assert_eq(assist.completions(), ["print"])
  assist_caret(f, ed, 2)
  assert_false(assist.accept_completion())
  assert_eq(ed.text(), "pri")
  let moved = assist.request_completion().unwrap()
  assist_caret(f, ed, 3)
  assert_false(assist.publish_completions(moved, ["print"]))
  let cancelled = assist.request_completion().unwrap()
  ignore(assist.cancel_completion())
  assert_false(assist.publish_completions(cancelled, ["print"]))
  assert_true(assist.completions().is_empty())
  assert_false(ed.can_undo())
}

///|
fn assist_issue(start : Int32, end : Int32) -> @widgets.EditorDiagnostic {
  { start, end, severity: Error, message: "unexpected token", }
}

///|
test "a same-length edit invalidates both providers even at the same caret" {
  let (f, ed, assist) = assist_fx("a pri")
  let c = assist.request_completion().unwrap()
  let d = assist.request_diagnostics().unwrap()
  assert_eq(d.source, "a pri")
  assert_true(ed.buffer().set_text("b pri"))
  assist_caret(f, ed, 5)
  assert_false(assist.publish_completions(c, ["print"]))
  assert_false(assist.publish_diagnostics(d, [assist_issue(0, 1)]))
  assert_true(assist.completions().is_empty())
  assert_true(assist.diagnostics().is_empty())
}

///|
test "delimiter diagnostics skip strings and comments and expire after edits" {
  let prefix = "😀 \"[\" // (\n"
  let (_, ed, assist) = assist_fx(prefix + "}")
  assert_true(assist.diagnose())
  let issues = assist.diagnostics()
  assert_eq(issues.length(), 1)
  assert_eq(
    (issues[0].start, issues[0].end),
    (prefix.length(), prefix.length() + 1),
  )
  assert_true(issues[0].severity is Error)
  assert_true(ed.buffer().set_text(prefix))
  assert_true(assist.diagnostics().is_empty())
  assert_false(assist.next_diagnostic())
  ignore(assist.diagnose())
  assert_true(assist.diagnostics().is_empty())
}

///|
test "diagnostics survive caret movement, wrap and decorate only their ranges" {
  let (f, ed, assist) = assist_fx("😀 abc xy")
  let old = assist.request_diagnostics().unwrap()
  let current = assist.request_diagnostics().unwrap()
  let first = assist_issue(3, 6)
  let second : @widgets.EditorDiagnostic = {
    start: 7,
    end: 9,
    severity: Warning,
    message: "unused",
  }
  assist_caret(f, ed, 0)
  assert_false(assist.publish_diagnostics(old, [second]))
  assert_true(assist.publish_diagnostics(current, [first, second]))
  assert_true(assist.next_diagnostic())
  assert_eq(ed.selection_range(), (3, 6))
  assert_true(assist.previous_diagnostic())
  assert_eq(ed.selection_range(), (7, 9))
  assert_true(assist.next_diagnostic())
  assert_eq(ed.selection_range(), (3, 6))
  assert_false(ed.can_undo())
  assist_caret(f, ed, 3)
  assert_eq(assist.diagnostic_at_caret().unwrap().message, first.message)
  assist_caret(f, ed, 6)
  assert_true(assist.diagnostic_at_caret() is None)
  let color = @nb.Color::rgb(1, 2, 3)
  let runs = assist.decorate([@engine.TextRun::new(0, 9, color~)])
  assert_eq(runs.map(s => (s.start, s.end)), [(0, 3), (3, 6), (6, 7), (7, 9)])
  let colors = runs.map(s => s.color())
  assert_true(colors[0] == Some(color) && colors[2] == Some(color))
  assert_true(colors[1] != Some(color) && colors[3] != Some(color))
  let paper = @nb.Color::rgb(255, 255, 255)
  for run in assist.decorate([], paper~) {
    assert_true(@nb.contrast_ratio(run.color().unwrap(), paper) >= 4.5)
  }
}

///|
test "diagnostics never expose empty, reversed, out-of-bounds or split surrogate ranges" {
  let (_, _, assist) = assist_fx("😀x")
  for (start, end) in [(-1, 2), (0, 4), (2, 2), (3, 2), (0, 1), (1, 2)] {
    let req = assist.request_diagnostics().unwrap()
    ignore(assist.publish_diagnostics(req, [assist_issue(start, end)]))
    assert_true(assist.diagnostics().is_empty())
  }
}

///|
test "composition and scope disposal block new requests and pending results" {
  for dispose in [false, true] {
    let (f, ed, assist) = assist_fx("pri")
    let c = assist.request_completion().unwrap()
    let d = assist.request_diagnostics().unwrap()
    if dispose {
      f.scope.dispose()
    } else {
      assert_true(ed.buffer().set_marked("拼"))
      assert_true(ed.is_composing())
    }
    assert_true(assist.request_completion() is None)
    assert_true(assist.request_diagnostics() is None)
    assert_false(assist.publish_completions(c, ["print"]))
    assert_false(assist.publish_diagnostics(d, [assist_issue(0, 1)]))
    assert_false(assist.accept_completion())
    if !dispose {
      assert_eq(ed.buffer().marked(), "拼")
    }
  }
}

///|
test "an additional caret cancels pending and open completions" {
  let (_, ed, assist) = assist_fx("ret ret")
  assert_true(ed.set_selections([(3, 3)]))
  let request = assist.request_completion().unwrap()
  assert_true(ed.add_selection(7, 7))
  assert_false(assist.publish_completions(request, ["return"]))
  assert_true(assist.request_completion() is None)
  assert_true(ed.clear_secondary_selections())
  assert_true(assist.complete())
  assert_true(ed.add_selection(7, 7))
  assert_false(assist.accept_completion())
  assert_eq(ed.text(), "ret ret")
  assert_eq(ed.selections().length(), 2)
}

///|
test "tracked marks shift across UTF-16 edits and disappear with deleted text" {
  let (_, ed, a) = assist_fx("xy bad")
  assert_true(a.set_marks([assist_issue(3, 6)]))
  ed.buffer().set_text("😀xy bad") |> ignore
  assert_true(a.next_diagnostic())
  assert_eq(ed.selection_range(), (5, 8))
  ed.buffer().set_text("😀xy ") |> ignore
  assert_true(a.diagnostics().is_empty())
}

///|
test "unmarked symbol requests from the keyboard expire on edits" {
  let f = layered_fx(w=640, h=360)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "word")
  let requests = []
  let mut go = -1
  let mut menu = -1
  let assist = @widgets.EditorAssist::new(
    f.scope,
    ed,
    hover=(_, reply) => requests.push(reply),
    definition=i => go = i,
    actions=i => {
      menu = i
      [@widgets.menu_action(2UL, "Refactor", 4U)]
    },
  )
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=360,
    assist~,
  )
  f.frame()
  f.click(field)
  assist_caret(f, ed, 2)
  f.frame()
  f.step_key(@engine.vk_f12)
  assert_eq(go, 2)
  f.step_key(@engine.vk_f1)
  assert_eq(requests.length(), 1)
  ed.buffer().set_text("word!") |> ignore
  let mut made = 0
  requests[0](0, 4, (_, _) => made += 1)
  f.frame()
  assert_eq(made, 0)
  assist_caret(f, ed, 2)
  f.step_key(@engine.vk_f1)
  requests[1](0, 4, (_, _) => made += 1)
  f.frame()
  assert_eq(made, 1)
  f.step_key(@engine.vk_escape)
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, '.')) |> ignore
  f.frame()
  assert_eq(menu, 2)
}
