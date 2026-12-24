///|
test "column selection skips folded rows, clamps short lines, respects tabs, graphemes and undo" {
  let text = "abcd\n{abc\nhidden\n}\n\tab\n👩‍💻abc"
  let (_, ed, a) = assist_fx(text)
  let map = a.fold_map()
  assert_true(map.toggle(1))
  assert_true(a.select_columns((0, 1), (4, 3), folds=map))
  let selected = ed.selections().map(range => text[range.0:range.1].to_owned())
  assert_eq(selected, ["ab", "bc", "ab", "", "\t"])
  assert_true(ed.replace_selections("!"))
  assert_eq(ed.text(), "a!d\n{!c\nhidden\n}!\n!ab\n👩‍💻!c")
  assert_false(a.select_columns((0, 0), (1, 1), folds=map))
  assert_true(ed.undo())
  assert_eq(ed.text(), text)
  assert_eq(ed.selections().length(), 5)
  assert_false(a.select_columns((-1, 1), (3, 1)))
  assert_false(a.select_columns((0, -1), (3, 1)))
}

///|
test "Shift Alt arrows carry both columns through a short line and reverse back" {
  let f = layered_fx(w=600, h=420)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "abcd\nx\nwxyz")
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    105UL,
    ed,
    width=600,
    height=420,
    assist~,
  )
  let d = f.driver
  let shaper = @engine.DeterministicMetricsShaper::new()
  fn frame() -> Unit {
    d.frame(shaper) |> ignore
  }
  frame()
  ignore(d.focus_id(field.id()))
  assist_caret(f, ed, 1)
  frame()
  let key = (vk : UInt32) => {
    ignore(
      d.push_key(
        @signal.KeyInput::key(vk, mods=@engine.mod_shift | @engine.mod_alt),
      ),
    )
    frame()
  }
  key(@engine.vk_right)
  key(@engine.vk_right)
  key(@engine.vk_down)
  assert_eq(ed.selections(), [(6, 6), (1, 3)])
  key(@engine.vk_down)
  assert_eq(ed.selections(), [(8, 10), (1, 3), (6, 6)])
  key(@engine.vk_up)
  key(@engine.vk_left)
  assert_eq(ed.selections(), [(6, 6), (1, 2)])
  assert_true(d.push_ime_marked("ni", session=d.ime_session()))
  assert_false(assist.select_columns((0, 1), (1, 2)))
}

///|
test "Alt drag across a hint uses source columns without selecting the hint" {
  let f = layered_fx(w=600, h=420)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "abcd\nx\nwxyz")
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.inline_help(hints=() => [(1, ": Type")])
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    105UL,
    ed,
    width=600,
    height=420,
    assist~,
  )
  let d = f.driver
  let shaper = @engine.DeterministicMetricsShaper::new()
  ignore(d.frame(shaper))
  let scene = f.scene()
  let sp = scene.shaped_of(field.id()).unwrap()
  let origin = scene.abs_rect(field.id()).unwrap()
  let first = origin.y + sp.lines[0].baseline_y_pt - 3
  let last = origin.y + sp.lines[2].baseline_y_pt - 3
  let x = origin.x + 26
  d.push_pointer(x + 18, first, Down, mods=@engine.mod_alt)
  d.push_pointer(x + 25, last, Move, mods=@engine.mod_alt)
  d.push_pointer(x + 25, last, Up, mods=@engine.mod_alt)
  ignore(d.frame(shaper))
  assert_eq(ed.selections(), [(8, 10), (1, 3), (6, 6)])
  ignore(d.push_key(@signal.KeyInput::text("!")))
  assert_eq(ed.text(), "a!d\nx!\nw!z")
  assert_true(ed.undo())
  assert_eq(ed.text(), "abcd\nx\nwxyz")
}
