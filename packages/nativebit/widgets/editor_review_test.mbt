///|
test "blocks leave the preceding band, trailing caret and scrollable height intact" {
  let f = layered_fx(w=640, h=400)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "one\ntwo\n")
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.block(1, 100, (_, _) => ()) |> ignore
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    assist~,
    find_open=() => false,
  )
  f.frame()
  let sp = f.scene().shaped_of(field.id()).unwrap()
  let lines = @engine.editable_visual_lines(ed.text(), sp, 14)
  let (a, b) = @engine.visual_line_band(lines, 1)
  assert_true(b - a < 20)
  assert_true(lines[2].baseline_y_pt > b + 100)
  assert_true(@engine.editable_extra_height_pt(ed.text(), sp, 14) > 15)
}

///|
test "plain styles gain and lose gaps, identical gap arrays keep the shape" {
  let f = fx()
  let text = f.ui.text(f.scope, f.root, () => "abc\nxyz", size=14, color=p => {
    p.text_primary
  })
  f.frame()
  let apply = (n : Float) => {
    f
    .scene()
    .set_text_style(
      text.id(),
      @engine.TextStyle::default().with_code_gaps([(3, n)]),
    )
  }
  f.scene().set_text_style(text.id(), @engine.TextStyle::default()) |> ignore
  assert_true(apply(50))
  assert_false(apply(50))
  assert_true(apply(40))
  assert_true(f.scene().set_text_style(text.id(), @engine.TextStyle::default()))
}

///|
test "moving the caret five times reuses code lines even with a tall block" {
  let f = layered_fx(w=640, h=400)
  let ed = @widgets.CodeEditor::new(
    f.driver,
    f.scope,
    "word\n".repeat(30),
    language=MoonBit,
  )
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.block(0, 200, (_, _) => ()) |> ignore
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    assist~,
    find_open=() => false,
  )
  let shaper : EditorShaper = {
    inner: @engine.DeterministicMetricsShaper::new(),
    calls: 0,
    code_shapes: Map([]),
  }
  f.driver.frame(shaper) |> ignore
  assert_true(f.driver.focus_id(field.id()))
  assist_caret(f, ed, 0)
  f.driver.frame(shaper) |> ignore
  let shape = () => shaper.calls
  let id = shape()
  for i in 0..<5 {
    f.driver.push_key(
      @signal.KeyInput::selector(
        if i % 2 == 0 {
          @engine.sel_move_right
        } else {
          @engine.sel_move_left
        },
      ),
    )
    |> ignore
    f.driver.frame(shaper) |> ignore
    assert_eq(ed.selection_range().0, 1 - i % 2)
    assert_eq(shape(), id)
  }
  f.step_key(@engine.vk_page_down)
  assert_true(ed.selection_range().0 > 15)
}

///|
test "app writes are tracked before each exact command range, even in one turn" {
  for action in 0..<3 {
    let (_, ed, a) = assist_fx("0123456789\nbad")
    assert_true(a.set_marks([assist_issue(11, 14)]))
    ed.buffer().set_text("x\nbad") |> ignore
    ed.set_selections([(0, 0)]) |> ignore
    match action {
      0 => ed.toggle_comment() |> ignore
      1 => {
        ed.set_query("x") |> ignore
        ed.set_replacement("//x") |> ignore
        ed.replace_all() |> ignore
      }
      _ => ed.replace_selections("//") |> ignore
    }
    assert_eq(ed.text(), "//x\nbad")
    assert_eq(a.diagnostics(), [assist_issue(4, 7)])
  }
}

///|
test "edits expire a hover delay before calling the language provider" {
  let f = layered_fx(w=640, h=400)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "word")
  let calls = []
  let assist = @widgets.EditorAssist::new(f.scope, ed, hover=(at, _) => {
    calls.push(at)
  })
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    assist~,
  )
  f.frame()
  let r = f.scene().abs_rect(field.id()).unwrap()
  for edit in [true, false] {
    let now = if edit { 50UL } else { 600UL }
    f.driver.set_frame_time(now)
    f.driver.push_pointer(r.x + 30, r.y + 8, Move)
    f.frame()
    if edit {
      ed.buffer().set_text("😀word") |> ignore
    }
    f.driver.set_frame_time(now + 500UL)
    f.frame()
    assert_eq(calls.length(), if edit { 0 } else { 1 })
  }
}

///|
test "scroll invalidates pending completion and hover, replacing text retires actions" {
  let f = layered_fx(w=640, h=400)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "word\n".repeat(100))
  let requests = []
  let mut called = 0
  let assist = @widgets.EditorAssist::new(
    f.scope,
    ed,
    hover=(_, reply) => requests.push(reply),
    actions=_ => [@widgets.menu_action(2UL, "Refactor", 4U)],
    on_action=_ => called += 1,
  )
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    assist~,
  )
  f.frame()
  assert_true(f.driver.focus_id(field.id()))
  assist_caret(f, ed, 0)
  f.step_key(@engine.vk_f1)
  let req = assist.request_completion().unwrap()
  let id = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
  assert_true(f.driver.push_scroll(80, 70, 0, 400))
  f.frame()
  assert_true(f.scene().scroll_offset(id).unwrap().1 > 0)
  requests[0](0, 2, (_, _) => called += 1)
  f.frame()
  assert_eq(called, 0)
  assert_false(assist.completion_pending(req))
  f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, '.')) |> ignore
  f.frame()
  assert_true(f.ax().iter().any(n => n.label == "Refactor"))
  ed.buffer().set_text("other") |> ignore
  f.frame()
  assert_false(f.ax().iter().any(n => n.label == "Refactor"))
  f.step_key(@engine.vk_return)
  assert_eq(called, 0)
}

///|
test "visible diagnostics after 1024 offscreen ones emit decoration quads" {
  let f = layered_fx(w=640, h=400)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "word\n".repeat(2100))
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  let marks = Array::makei(2000, i => assist_issue(i * 5, i * 5 + 3))
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=400,
    assist~,
    find_open=() => false,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let frame = () => f.driver.frame(shaper) |> ignore
  frame()
  assert_true(f.driver.focus_id(field.id()))
  assert_true(ed.reveal_range(7500, "word"))
  frame()
  assert_true(assist.set_marks(Array::makei(2000, i => assist_issue(i, i + 1))))
  frame()
  let empty = f.driver.staged_packet_len()
  assert_true(assist.set_marks(marks))
  frame()
  let id = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
  let y = f.scene().scroll_offset(id).unwrap().1
  assert_true(
    y > 20000,
    msg="y=\{y} before=\{empty} after=\{f.driver.staged_packet_len()}",
  )
  assert_true(f.driver.staged_packet_len() > empty + 100)
}

///|
test "comments use the common indent, skip blank lines and preserve secondary carets" {
  let (_, ed, _) = assist_fx("  // a\n \n    // b")
  ed.set_selections([(0, ed.text().length())]) |> ignore
  assert_true(ed.toggle_comment())
  assert_eq(ed.text(), "   a\n \n     b")
  ed.set_selections([(3, 3), (12, 12)]) |> ignore
  assert_true(ed.toggle_comment())
  assert_eq(ed.text(), "   //a\n \n   //  b")
  assert_eq(ed.selections().length(), 2)
  assert_true(ed.undo())
  assert_eq(ed.selections(), [(3, 3), (12, 12)])
}

///|
test "whole-word rejection still finds an overlapping word and same replacements advance" {
  for flags in 0..<3 {
    let (_, ed, _) = assist_fx("xa.a.a")
    ed.find_options(whole_word=true, ignore_case=flags == 1, regex=flags == 2)
    ed.set_query("a.a") |> ignore
    assert_eq(ed.match_count(), 1)
    assert_true(ed.find_next())
    assert_eq(ed.selection_range(), (3, 6))
    ed.buffer().set_text("cat Cat") |> ignore
    ed.find_options(ignore_case=true, regex=flags == 2)
    ed.set_query(if flags == 2 { "(cat)" } else { "cat" }) |> ignore
    ed.set_replacement(if flags == 2 { "$1" } else { "cat" }) |> ignore
    ed.set_selections([(0, 3)]) |> ignore
    assert_true(ed.replace_current())
    assert_eq(ed.selection_range(), (4, 7))
  }
}

///|
test "caret beyond an app fold opens the navigator without folding its predecessor" {
  let f = layered_fx(w=640, h=460)
  let ed = @widgets.CodeEditor::new(
    f.driver,
    f.scope,
    "header\nhost\nport\nrestart",
  )
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.set_folds([(0, 2)])
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=460,
    assist~,
  )
  f.frame()
  f.driver.focus_id(field.id()) |> ignore
  assist_caret(f, ed, 17)
  f.driver.push_key(
    @signal.KeyInput::chord(@engine.mod_ctrl | @engine.mod_shift, 'o'),
  )
  |> ignore
  f.frame()
  assert_true(f.ax().iter().any(n => n.label.has_suffix("  host")))
}

///|
test "literal case search has no regex size limits and retains UTF-16 offsets" {
  let prefix = "x".repeat(1048576) + " 😀 "
  let needle = "àÿςΆᾀжё".repeat(20)
  let (_, e) = editor_fx(prefix + "ÀŸΣάᾈЖЁ".repeat(20))
  e.find_options(ignore_case=true, whole_word=true)
  e.set_query(needle) |> ignore
  assert_eq(e.find_error(), "")
  assert_eq(e.match_count(), 1)
  assert_true(e.find_next())
  assert_eq(
    e.selection_range(),
    (prefix.length(), prefix.length() + needle.length()),
  )
  e.find_options(regex=true, ignore_case=true)
  assert_eq(e.find_error(), "Search limit")
}

///|
test "case insensitive search scans 1 MiB to a final hit" (b : @bench.T) {
  let (_, e) = editor_fx("a".repeat(1048576) + "CAT")
  e.find_options(ignore_case=true)
  let mut alternate = false
  b.bench(fn() {
    alternate = !alternate
    e.set_query(if alternate { "cat" } else { "Cat" }) |> ignore
    b.keep(e.match_count())
  })
}

///|
test "plain search folds one BMP unit at a time across scripts" {
  for
    (a, b) in [
      ("ŁÓDŹ", "łódź"),
      ("ĐƯỜNG", "đường"),
      ("ČŘȘȚ", "čřșț"),
      ("ẞ", "ß"),
      ("ＡＢＣ", "ａｂｃ"),
      ("Ԁ", "ԁ"),
      ("Ա", "ա"),
      ("Ꭰ", "ꭰ"),
      ("K", "K"),
      ("İ", "İ"),
    ] {
    for (text, query) in [(a, b), (b, a)] {
      let (_, e) = editor_fx("😀" + text)
      e.find_options(ignore_case=true)
      e.set_query(query) |> ignore
      assert_eq(e.match_count(), 1, msg=text)
      assert_true(e.find_next())
      assert_eq(e.selection_range(), (2, 2 + text.length()))
    }
  }
  let (_, e) = editor_fx("İ")
  e.find_options(ignore_case=true)
  e.set_query("i") |> ignore
  assert_eq(e.match_count(), 0)
}
