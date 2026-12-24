///|
test "snippet tab order, choices, mirrored defaults, Escape and final stop" {
  let f = layered_fx(w=600, h=420)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "")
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
  frame()
  assert_true(
    assist.insert_completion("${2|yes,no|}: ${1:name} = $1$0!", snippet=true),
  )
  frame()
  assert_eq(ed.text(), "yes: name = name!")
  assert_eq(ed.selections(), [(5, 9), (12, 16)])
  ignore(d.push_key(@signal.KeyInput::text("user")))
  frame()
  assert_eq(ed.text(), "yes: user = user!")
  ignore(d.push_key(@signal.KeyInput::text("s")))
  frame()
  assert_eq(ed.text(), "yes: users = users!")
  fn tab(back : Bool) -> Unit {
    ignore(
      d.push_key(
        @signal.KeyInput::key(
          @engine.vk_tab,
          mods=if back { @engine.mod_shift } else { 0U },
        ),
      ),
    )
    frame()
  }
  tab(false)
  assert_eq(ed.selection_range(), (0, 3))
  ignore(d.push_key(@signal.KeyInput::text("x")))
  frame()
  tab(true)
  assert_eq(ed.selections(), [(3, 8), (11, 16)])
  tab(false)
  tab(false)
  assert_eq(ed.selection_range(), (16, 16))
  assert_true(assist.insert_completion("${1:x} $1", snippet=true))
  frame()
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_escape)))
  frame()
  assert_eq(ed.selections().length(), 1)
  tab(false)
  assert_true(ed.text().has_prefix("\t"))
}

///|
test "snippet completion and disjoint import share one undo and validate before writing" {
  let (_, ed, assist) = assist_fx("fn\npr")
  assert_false(
    assist.insert_completion("foo", range=(3, 5), additional=[(4, 5, "!")]),
  )
  assert_false(assist.insert_completion("foo", range=(-1, 2)))
  assert_false(assist.insert_completion("${1:incomplete", snippet=true))
  assert_eq(ed.text(), "fn\npr")
  assert_false(ed.can_undo())
  assert_true(
    assist.insert_completion(
      "print(${1:${VAR:value}}, $1)$0",
      range=(3, 5),
      snippet=true,
      additional=[(0, 0, "import\n")],
    ),
  )
  assert_eq(ed.text(), "import\nfn\nprint(value, value)")
  assert_eq(ed.selections(), [(16, 21), (23, 28)])
  assert_true(ed.undo())
  assert_eq(ed.text(), "fn\npr")
  assert_false(ed.can_undo())
  assert_true(ed.redo())
  assert_eq(ed.text(), "import\nfn\nprint(value, value)")
}

///|
test "snippet defaults propagate backwards and syntax escapes stay literal" {
  let (_, ed, assist) = assist_fx("")
  assert_true(
    assist.insert_completion(
      "$1 = ${1|a\\,b,c|}; \\$ \\} \\\\ $UNKNOWN ${VAR:ok}",
      snippet=true,
    ),
  )
  assert_eq(ed.text(), "a,b = a,b; $ } \\  ok")
  assert_eq(ed.selections(), [(0, 3), (6, 9)])
}

///|
test "IME commits at both mirrors and walking stops ends on leaving the placeholder" {
  let f = layered_fx(w=600, h=420)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "abc")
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
  frame()
  assert_true(
    assist.insert_completion("${1:a} $1 ${2:b}$0", range=(3, 3), snippet=true),
  )
  frame()
  assert_true(d.push_ime_marked("ni", session=d.ime_session()))
  frame()
  assert_eq(ed.text(), "abca a b")
  assert_true(d.push_ime_commit("你好", session=d.ime_session()))
  frame()
  assert_eq(ed.text(), "abc你好 你好 b")
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  frame()
  assert_eq(ed.selection_range(), (9, 10))
  assist_caret(f, ed, 0)
  frame()
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  assert_eq(ed.text(), "\tabc你好 你好 b")
}
