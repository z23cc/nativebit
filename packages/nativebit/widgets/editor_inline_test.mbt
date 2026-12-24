///|
fn inline_fixture(
  f~ : Fx = layered_fx(w=640, h=460),
  source~ : String = "ab\nend",
  hints~ : () -> Array[(Int32, String)] = () => [(1, ":Int")],
  suggest~ : (@widgets.InlineRequest) -> Unit = _ => (),
) -> EditorFixture raise {
  let ed = @widgets.CodeEditor::new(f.driver, f.scope, source)
  assist_caret(f, ed, 1)
  let assist = @widgets.EditorAssist::new(f.scope, ed)
  assist.inline_help(hints~, suggest~)
  let open = f.scope.signal(false)
  let field = f.ui.code_editor(
    f.scope,
    f.root,
    81UL,
    ed,
    width=640,
    height=460,
    assist~,
    find_open=() => open.get(),
  )
  let shaper : EditorShaper = {
    inner: @engine.DeterministicMetricsShaper::new(),
    calls: 0,
    code_shapes: Map([]),
  }
  ignore(f.driver.frame(shaper, viewport_w=640, viewport_h=460))
  let box = f.scene().find_unique_by_key(part_key_of(81UL, 0x434F4445UL))
  let v : EditorFixture = { f, ed, field, box, shaper, open, }
  f.driver.focus_id(field.id()) |> ignore
  v.frame()
  v
}

///|
fn EditorFixture::projected(self : EditorFixture) -> String {
  let id = self.f.scene().shaped_of(self.field.id()).unwrap().shape_id
  self.shaper.code_shapes[id].0
}

///|
test "inline source stays clean across copy, selection, find, AX, save and undo" {
  let v = inline_fixture()
  let d = v.f.driver
  let source = "ab\nend"
  assert_eq(v.projected(), "a:Intb\nend")
  assert_true(v.ed.set_selections([(0, source.length())]))
  v.frame()
  assert_eq(v.ed.buffer().state().selected_text(), source)
  assert_eq(v.projected(), "a:Intb\nend")
  d.set_primary_mod(@engine.mod_meta)
  ignore(d.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'c')))
  assert_eq(d.take_clipboard_writes().map(c => c.text), [source])
  assert_true(v.ed.set_query("Int"))
  assert_eq(v.ed.match_count(), 0)
  assert_true(v.ed.set_query("ab"))
  assert_eq(v.ed.match_count(), 1)
  v.frame()
  assert_eq(v.ax("Code editor").value, source)
  let docs = []
  d.encode_ax_text_v1(1U, true, (_, a) => {
    docs.push(a)
    true
  })
  |> ignore
  assert_eq(docs[0].value, source)
  assert_eq(docs[0].value.length(), source.length())
  assert_eq(docs[0].focus, source.length())
  assert_eq(v.ed.text(), source)
  assert_eq(v.ed.buffer().text(), source)
  assert_false(v.ed.can_undo())
  assert_true(v.ed.replace_selections("x"))
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), source)
  assert_false(v.ed.can_undo())
}

///|
test "inline changes reshape the mounted field and retire the old id" {
  let f = layered_fx(w=640, h=460)
  let label = f.scope.signal(":Int")
  let v = inline_fixture(f~, hints=() => [(1, label.get())])
  let scene = v.f.scene()
  let old = scene.shaped_of(v.field.id()).unwrap().shape_id
  label.set(":Long")
  v.frame()
  assert_eq(v.projected(), "a:Longb\nend")
  assert_true(scene.shaped_of(v.field.id()).unwrap().shape_id != old)
  assert_true(v.shaper.code_shapes.get(old) is None)
}

///|
test "ghost reply is one shot and stale after a move, Tab accepts multiline as one edit" {
  let requests = []
  let v = inline_fixture(suggest=r => requests.push(r))
  let d = v.f.driver
  assist_caret(v.f, v.ed, 2)
  v.frame()
  assert_false((requests[0].reply)("late"))
  let r = requests[requests.length() - 1]
  assert_true((r.reply)(" first word\nnext"))
  assert_false((r.reply)("again"))
  v.frame()
  assert_eq(v.projected(), "a:Intb first word\nend")
  let sp = v.f.scene().shaped_of(v.field.id()).unwrap()
  assert_true(sp.lines[0].gap_after_pt >= 20)
  assert_eq(
    ax_view(d.encode_ax_packet_v7(1U).unwrap())
    .filter(a => a.label.contains("first word"))
    .length(),
    1,
  )
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_tab)))
  v.frame()
  assert_eq(v.ed.text(), "ab first word\nnext\nend")
  assert_true(v.ed.undo())
  assert_eq(v.ed.text(), "ab\nend")
  assert_false(v.ed.can_undo())
}

///|
test "ghost word, Escape, and normal typing" {
  let requests = []
  let v = inline_fixture(suggest=r => requests.push(r))
  let d = v.f.driver
  assert_true((requests[0].reply)("first word"))
  v.frame()
  assert_eq(v.projected(), "a:Intfirst wordb\nend")
  ignore(
    d.push_key(@signal.KeyInput::key(@engine.vk_right, mods=@engine.mod_alt)),
  )
  v.frame()
  assert_eq(v.ed.text(), "afirstb\nend")
  assert_eq(v.projected(), "a:Intfirst wordb\nend")
  ignore(d.push_key(@signal.KeyInput::key(@engine.vk_escape)))
  v.frame()
  assert_eq(v.projected(), "a:Intfirstb\nend")
  assist_caret(v.f, v.ed, 1)
  v.frame()
  assert_true((requests[requests.length() - 1].reply)("offer"))
  v.frame()
  v.insert("!")
  v.frame()
  assert_eq(v.projected(), "a:Int!firstb\nend")
}

///|
test "IME hides inline help until cancel or commit at a source caret" {
  for cancel in [true, false] {
    let v = inline_fixture(suggest=r => (r.reply)("ghost") |> ignore)
    let d = v.f.driver
    assert_eq(v.projected(), "a:Intghostb\nend")
    assert_true(d.push_ime_marked("ni", session=d.ime_session()))
    v.frame()
    assert_eq(v.projected(), "anib\nend")
    assert_eq(v.ed.text(), "ab\nend")
    if cancel {
      assert_true(v.ed.buffer().cancel_composition())
    } else {
      assert_true(d.push_ime_commit("你", session=d.ime_session()))
    }
    v.frame()
    let n = if cancel { 1 } else { 2 }
    assert_eq(v.ed.selection_range(), (n, n))
    assert_eq(
      v.projected(),
      if cancel {
        "a:Intghostb\nend"
      } else {
        "a:Int你ghostb\nend"
      },
    )
  }
}

///|
impl @engine.TextLayoutPort for EditorShaper with fn line_spans(self, q) {
  @engine.TextLayoutPort::line_spans(self.inner, q)
}

///|
test "visual arrows cross an inline hint in a Hebrew line using only source offsets" {
  let f = layered_fx(w=640, h=460)
  f.driver.bind_direction(f.scope, () => Rtl)
  let v = inline_fixture(f~, source="אבג", hints=() => [(1, ":סוג")])
  assert_eq(v.projected(), "א:סוגבג")
  assist_caret(f, v.ed, 0)
  v.frame()
  let stops = []
  for
    key in [
      @engine.sel_move_left, @engine.sel_move_left, @engine.sel_move_left, @engine.sel_move_right,
      @engine.sel_move_right, @engine.sel_move_right,
    ] {
    ignore(f.driver.push_key(@signal.KeyInput::selector(key)))
    v.frame()
    stops.push(v.ed.selection_range())
    assert_eq(v.ed.text(), "אבג")
  }
  assert_eq(stops, [(1, 1), (2, 2), (3, 3), (2, 2), (1, 1), (0, 0)])
}
