///|
test "line block moves following glyphs and hit targets and retires with its line" {
  let f = layered_fx(w=640, h=460)
  let shaper = @engine.DeterministicMetricsShaper::new()
  fn frame() -> Unit raise {
    assert_true(f.driver.frame(shaper) is (Staged(Accepted) | Unchanged))
  }
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, "one\ntwo\nthree")
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=460,
    assist~,
  )
  frame()
  let scene = f.scene()
  let lines = () => scene.shaped_of(field.id()).unwrap().lines
  let y = lines()[2].baseline_y_pt
  let mut clicks = 0
  let add = () => {
    assist.block(1, 40, (sc, row) => {
      f.ui.button(sc, row, 91UL, () => "Review", () => clicks += 1) |> ignore
    })
  }
  let remove = add()
  frame()
  assert_eq(lines()[2].baseline_y_pt, y + 44)
  let rect = f.key_rect(91UL)
  let origin = scene.abs_rect(field.id()).unwrap()
  assert_eq(rect.x, origin.x + 26)
  assert_true(
    rect.y >= origin.y + lines()[1].baseline_y_pt + lines()[1].descent_pt + 3 &&
    rect.y + rect.h <= origin.y + lines()[2].baseline_y_pt,
  )
  f.click_key(91UL)
  frame()
  assert_eq(clicks, 1)
  assert_eq(f.focused(), scene.find_unique_by_key(91UL))
  let py = origin.y + lines()[2].baseline_y_pt - 3
  f.driver.push_pointer(origin.x + 27, py, Down)
  f.driver.push_pointer(origin.x + 27, py, Up)
  frame()
  assert_eq(ed.selection_range(), (8, 8))
  ed.buffer().set_text("one\ntwo\nthree" + "\nmore".repeat(7)) |> ignore
  frame()
  assert_eq(f.key_rect(91UL).x, origin.x + 40)
  ed.buffer().set_text("one\ntwo\nthree") |> ignore
  frame()
  assert_eq(f.key_rect(91UL).x, rect.x)
  remove()
  frame()
  assert_eq(lines()[2].baseline_y_pt, y)
  add() |> ignore
  ed.buffer().set_text("zero\none\ntwo\nthree") |> ignore
  frame()
  assert_true(f.key_rect(91UL).y > rect.y)
  ed.buffer().set_text("zero\none\nthree") |> ignore
  frame()
  assert_false(scene.find_by_key(91UL).is_present())
  assert_eq(lines()[2].baseline_y_pt, y)
}

///|
test "command and app removal agree on line ownership, even for CRLF and repeated prefixes" {
  for sep in ["\n", "\r\n"] {
    for neighbor in ["three", "two"] {
      for command in [false, true] {
        let f = layered_fx(w=640, h=400)
        let first = "one" + sep
        let removed = "two" + sep
        let rest = neighbor + sep + "last"
        let ed = @widgets.CodeEditor::new(
          f.driver,
          f.scope,
          first + removed + rest,
        )
        let assist = @widgets.EditorAssist::new(f.scope, ed)
        let lo = first.length()
        let hi = lo + removed.length()
        assert_true(
          assist.set_marks([assist_issue(lo, lo + 3), assist_issue(hi, hi + 3)]),
        )
        assist.block(1, 24, (child, row) => {
          f.ui.button(child, row, 91UL, () => "Review", () => ()) |> ignore
        })
        |> ignore
        f.ui.code_editor(
          f.scope,
          f.root,
          81UL,
          ed,
          width=640,
          height=400,
          assist~,
        )
        |> ignore
        f.frame()
        assert_true(f.scene().find_by_key(91UL).is_present())
        if command {
          ed.set_selections([(lo, hi)]) |> ignore
          assert_true(ed.replace_selections(""))
        } else {
          ed.buffer().set_text(first + rest) |> ignore
        }
        f.frame()
        assert_false(
          f.scene().find_by_key(91UL).is_present(),
          msg="command=\{command} next=\{neighbor}",
        )
        assert_eq(assist.diagnostics(), [assist_issue(lo, lo + 3)])
        if command {
          assert_true(ed.undo())
          f.frame()
          assert_false(f.scene().find_by_key(91UL).is_present())
          assert_eq(assist.diagnostics(), [assist_issue(hi, hi + 3)])
          assert_true(ed.redo())
          f.frame()
          assert_eq(assist.diagnostics(), [assist_issue(lo, lo + 3)])
        }
      }
    }
  }
}

///|
test "deleting the second of two identical lines keeps the first anchored" {
  let (_, ed, assist) = assist_fx("two\ntwo\nend")
  assert_true(assist.set_marks([assist_issue(0, 3)]))
  ed.set_selections([(4, 8)]) |> ignore
  assert_true(ed.replace_selections(""))
  assert_eq(assist.diagnostics(), [assist_issue(0, 3)])
  assert_true(ed.undo())
  assert_eq(assist.diagnostics(), [assist_issue(0, 3)])
}

///|
test "block moves with editor scroll and removal of final line retires it" {
  let f = layered_fx(w=640, h=240)
  let prefix = "source\n".repeat(60)
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, prefix + "tail")
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.block(60, 32, (sc, row) => {
    f.ui.button(sc, row, 91UL, () => "Details", () => ()) |> ignore
  })
  |> ignore
  f.ui.code_editor(f.scope, f.root, 81UL, ed, width=640, height=240, assist~, find_open=() => {
    false
  })
  |> ignore
  // Reused shape ids must be queried through the shaper that created them.
  let shaper = @engine.DeterministicMetricsShaper::new()
  fn frame() -> Unit raise {
    assert_true(f.driver.frame(shaper) is (Staged(Accepted) | Unchanged))
  }
  frame()
  let y = f.key_rect(91UL).y
  assert_true(ed.reveal_range(prefix.length(), "tail"))
  frame()
  assert_true(f.key_rect(91UL).y < y)
  ed.set_selections([(prefix.length() - 1, ed.text().length())]) |> ignore
  assert_true(ed.replace_selections(""))
  frame()
  assert_false(f.scene().find_by_key(91UL).is_present())
}

///|
test "marks between disjoint replacements survive forward and inverse edits" {
  let (_, ed, a) = assist_fx("x middle x")
  assert_true(a.set_marks([assist_issue(2, 8)]))
  ed.set_query("x") |> ignore
  ed.set_replacement("long") |> ignore
  assert_true(ed.replace_all())
  assert_eq(a.diagnostics(), [assist_issue(5, 11)])
  assert_true(ed.undo())
  assert_eq(a.diagnostics(), [assist_issue(2, 8)])
  assert_true(ed.redo())
  assert_eq(a.diagnostics(), [assist_issue(5, 11)])
}
