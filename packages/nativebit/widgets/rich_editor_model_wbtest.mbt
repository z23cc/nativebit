///|
/// The blocks, with `|` for the caret, `‹›` around what is selected and `[]` around a composition.
fn RichEditor::draw(self : RichEditor) -> String {
  let doc = self.doc
  let (first, from, last, to) = selected_of(doc)
  let marks : Array[(Int32, Int32, String)] = if (first, from) == (last, to) {
    [(first, from, "|")]
  } else {
    [(first, from, "‹"), (last, to, "›")]
  }
  if doc.composition() is Some((a, b)) {
    let i = texts_of(doc).search(a.text).unwrap()
    marks.insert(0, (i, a.offset, "["))
    marks.push((i, b.offset, "]"))
  }
  let lines = lines_of(doc).mapi((i, line) => {
    let out = StringBuilder()
    let mut from = 0
    for at in 0..<=line.length() {
      for mark in marks {
        if mark.0 == i && mark.1 == at {
          out.write_view(line[from:at])
          out.write_string(mark.2)
          from = at
        }
      }
    }
    out.write_view(line[from:])
    out.to_string()
  })
  lines.join("⏎")
}

///|
fn RichEditor::pick(
  self : RichEditor,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Unit {
  let pos = (at : (Int32, Int32)) => {
    ({ text: self.doc.block(at.0).unwrap().id, offset: at.1, } : @richdoc.Pos)
  }
  ignore(self.select(pos(a), pos(b)))
}

///|
/// An edit that a host makes of the text it was given last.
fn RichEditor::host(
  self : RichEditor,
  interps : Array[@engine.KeyInterp],
  ime~ : Bool = true,
) -> Unit {
  let (session, number) = self.driver.confirmed_edit()
  self.driver.push_host_key(
    Window,
    0U,
    0U,
    ime~,
    session~,
    seq=number + 1UL,
    interps~,
  )
}

///|
fn rich(markdown : String) -> RichEditor raise {
  RichEditor::fixture(@richdoc.read_markdown(markdown).document)
}

///|
/// The edits of another editor of the same document.
fn RichEditor::peer(
  self : RichEditor,
  at : (Int32, Int32),
  change : (@richdoc.Editor) -> @richdoc.Update?,
) -> Unit raise {
  let peer = @richdoc.Editor::new(self.doc.document(), site=9U)
  let pos : @richdoc.Pos = { text: peer.block(at.0).unwrap().id, offset: at.1, }
  peer.select(pos, pos)
  assert_true(self.apply_remote(change(peer).unwrap().edits))
}

///|
test "a syllable that settles and the next one come in one key" {
  let editor = rich("")
  let driver = editor.driver
  editor.host([SetMarkedText(-1, 0, 1, 0, "가", [])])
  let session = driver.ime_session()
  editor.host([InsertText(-1, 0, "가"), SetMarkedText(-1, 0, 1, 0, "ㄴ", [])])
  assert_eq(editor.draw(), "가[ㄴ|]")
  // What settles is Markdown here. The composition after it is one of the same session.
  let editor = rich("")
  editor.host([SetMarkedText(-1, 0, 2, 0, "# ", [])])
  editor.host([InsertText(-1, 0, "# "), SetMarkedText(-1, 0, 1, 0, "ㄴ", [])])
  assert_eq(editor.draw(), "[ㄴ|]")
  assert_true(editor.doc.block(0).unwrap().body is Heading(H1, _))
  assert_eq(editor.driver.ime_session(), session)
  for action in editor.driver.take_actions() {
    assert_true(!(action is DiscardIme(_)))
  }
  // The host is told, as it still has the mark.
  let model = editor.driver.ime_model().unwrap()
  assert_eq((model.text, model.marked_start, model.marked_len), ("ㄴ", 0, 1))
}

///|
test "what else changes under a composition ends it on the host first" {
  let changes : Array[(String, (RichEditor) -> Unit raise, String)] = [
    (
      "a peer",
      editor => editor.peer((0, 2), peer => peer.insert("X", at_ms=0UL)),
      "anXi|b⏎c",
    ),
    ("undo", editor => assert_true(editor.undo()), "a|b⏎c"),
    ("a command", editor => assert_true(editor.run(Enter)), "ani⏎|b⏎c"),
    ("a click", editor => editor.pick((1, 1), (1, 1)), "anib⏎c|"),
  ]
  for change in changes {
    let (what, make, after) = change
    let editor = rich("ab\n\nc")
    let driver = editor.driver
    editor.pick((0, 1), (0, 1))
    editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
    assert_eq(editor.draw(), "a[ni|]b⏎c")
    driver.take_actions() |> ignore
    let (session, number) = driver.confirmed_edit()
    make(editor)
    assert_eq(editor.draw(), after)
    let discards = driver
      .take_actions()
      .filter(action => action is DiscardIme(_))
    assert_true(discards is [DiscardIme(old)] && old == session, msg=what)
    // What the host gets is of a new session and has no marked text.
    let model = driver.ime_model().unwrap()
    assert_true(model.session > session, msg=what)
    assert_eq(model.marked_start, -1, msg=what)
    // What it had sent before does nothing.
    let late : Array[Array[@engine.KeyInterp]] = [
      [SetMarkedText(1, 2, 3, 0, "nih", [])],
      [InsertText(1, 2, "你")],
      [UnmarkText],
    ]
    for i, interps in late {
      driver.push_host_key(
        Window,
        0U,
        0U,
        ime=true,
        session~,
        seq=number + 1UL + i.to_uint64(),
        interps~,
      )
    }
    assert_eq(editor.draw(), after, msg=what)
    // And it goes on in the new one.
    editor.host([InsertText(-1, 0, "Y")], ime=false)
    assert_true(lines_of(editor.doc).join("").contains("Y"), msg=what)
  }
  // Beside the text the composition goes on, and a host that composes is given no other text.
  let editor = rich("ab")
  editor.pick((0, 1), (0, 1))
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  let (session, number) = editor.driver.confirmed_edit()
  editor.peer((0, 0), peer => peer.insert("X", at_ms=0UL))
  assert_eq(editor.draw(), "Xa[ni|]b")
  assert_eq(editor.driver.confirmed_edit(), (session, number))
  assert_eq(editor.driver.ime_model().unwrap().text, "anib")
  editor.host([InsertText(1, 2, "你")])
  assert_eq(editor.draw(), "Xa你|b")
  assert_eq(editor.driver.ime_model().unwrap().text, "Xa你b")
}

///|
test "a host edits a selection over blocks as one character" {
  let select = () => {
    let editor = rich("abc\n\n- def\n\nghi")
    editor.pick((0, 1), (2, 2))
    let model = editor.driver.ime_model().unwrap()
    assert_eq(
      (model.text, model.sel_start, model.sel_len),
      ("a\u{2029}i", 1, 1),
    )
    editor
  }
  let one : Array[(String, Array[@engine.KeyInterp], Bool, String)] = [
    ("typing", [InsertText(-1, 0, "x")], false, "ax|i"),
    ("typing on Windows", [InsertText(1, 1, "x")], true, "ax|i"),
    ("Backspace", [Selector(@engine.sel_delete_backward)], false, "a|i"),
    ("a deletion on Windows", [InsertText(1, 1, "")], true, "a|i"),
    ("composing", [SetMarkedText(-1, 0, 2, 0, "ni", [])], true, "a[ni|]i"),
    (
      "composing on Windows",
      [SetMarkedText(1, 1, 1, 0, "ni", [])],
      true,
      "a[n|i]i",
    ),
    ("dictation", [InsertText(1, 1, "two words")], true, "atwo words|i"),
  ]
  for one in one {
    let (what, interps, ime, after) = one
    let editor = select()
    editor.host(interps, ime~)
    assert_eq(editor.draw(), after, msg=what)
    let model = editor.driver.ime_model().unwrap()
    assert_eq(model.text, lines_of(editor.doc)[0], msg=what)
    // It is one step.
    assert_true(editor.undo())
    assert_eq(editor.draw(), "a‹bc⏎def⏎gh›i", msg=what)
  }
}

///|
test "the editor reads a text that a host compared as typing" {
  // Each is what Windows says for text typed over what is selected.
  let cases : Array[(String, (Int32, Int32), (Int32, Int32, String), String)] = [
    ("aaaa", (2, 2), (4, 0, "a"), "aaa|aa"),
    ("xax", (0, 1), (2, 0, "a"), "xa|ax"),
    ("abab", (0, 2), (2, 2, ""), "|ab"),
    ("hello", (1, 4), (2, 1, ""), "hel|o"),
  ]
  for case in cases {
    let (text, (from, to), (start, len, put), after) = case
    let editor = rich(text)
    editor.pick((0, from), (0, to))
    editor.host([InsertText(start, len, put)])
    assert_eq(editor.draw(), after)
  }
  // A correction elsewhere is for its range.
  let editor = rich("teh cat")
  editor.pick((0, 7), (0, 7))
  editor.host([InsertText(0, 3, "the")])
  assert_eq(editor.draw(), "the| cat")
}

///|
test "a host that does not count its edits" {
  // A browser: no numbers, and an input for the text as it is.
  let editor = rich("ab\n\ncd")
  let driver = editor.driver
  let session = () => driver.ime_session()
  editor.pick((0, 1), (0, 1))
  assert_true(driver.push_ime_marked("ni", session=session(), sel_start=2))
  assert_eq(editor.draw(), "a[ni|]b⏎cd")
  assert_true(
    driver.push_ime_marked("nih", session=session(), sel_start=3, sel_len=0),
  )
  editor.peer((0, 0), peer => peer.insert("X", at_ms=0UL))
  assert_true(driver.push_ime_commit("你", session=session()))
  assert_eq(editor.draw(), "Xa你|b⏎cd")
  assert_eq(driver.ime_model().unwrap().text, "Xa你b")
  // A command ends a composition there too.
  assert_true(driver.push_ime_marked("hao", session=session(), sel_start=3))
  let old = session()
  assert_true(editor.run(Enter))
  assert_true(session() > old)
  assert_true(!driver.push_ime_commit("好", session=old))
  assert_eq(editor.draw(), "Xa你hao⏎|b⏎cd")
  editor.pick((0, 2), (2, 1))
  assert_true(driver.push_ime_commit("z", session=session()))
  assert_eq(editor.draw(), "Xaz|d")
}

///|
test "the keys and the clipboard of a field work in an editor" {
  let editor = rich("ab\n\n- cd")
  let driver = editor.driver
  let key = (c : Char) => {
    ignore(driver.push_key(@signal.KeyInput::chord(driver.primary_mod(), c)))
  }
  let copied = () => {
    driver
    .take_actions()
    .filter_map(action => {
      if action is ClipboardWriteRich(clip) {
        Some(clip.text)
      } else {
        None
      }
    })
  }
  key('a')
  assert_eq(editor.draw(), "‹ab⏎cd›")
  ignore(copied())
  key('c')
  assert_eq(copied(), ["ab\n- cd"])
  editor.pick((0, 1), (1, 1))
  key('x')
  assert_eq(copied(), ["b\n- c"])
  assert_eq(editor.draw(), "a|d")
  assert_true(driver.push_paste("1\n2"))
  assert_eq(editor.draw(), "a1⏎2|d")
  assert_true(editor.undo())
  assert_eq(editor.draw(), "a|d")
  editor.host([Selector(@engine.sel_insert_newline)], ime=false)
  assert_eq(editor.draw(), "a⏎|d")
}

///|
test "an editor that loses the focus keeps its composition" {
  let editor = rich("ab")
  let driver = editor.driver
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  let edits = []
  editor.on_edits(some => edits.append(some))
  driver.take_actions() |> ignore
  let session = driver.ime_session()
  driver.push_window_focus(false)
  assert_eq(lines_of(editor.doc), ["niab"])
  assert_true(!editor.is_composing())
  assert_true(
    driver
    .take_actions()
    .iter()
    .any(action => action is DiscardIme(old) && old == session),
  )
  assert_true(driver.ime_session() > session || driver.ime_model() is None)
}

///|
test "rich editor defers host input until submit returns and accepts commands after Retry" {
  let editor = rich("ab")
  let driver = editor.driver
  assert_true(editor.run(SelectAll))
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut during = ""
  assert_true(
    driver.frame(shaper, viewport_w=400, viewport_h=300, submit=_ => {
      editor.host([InsertText(-1, 0, "x")], ime=false)
      during = editor.draw()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(during, "‹ab›")
  assert_eq(editor.draw(), "x|")
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(editor.draw(), "x|")
  assert_true(editor.run(SelectAll))
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(driver.frame(shaper, submit=_ => Retry) is Staged(Retry))
  assert_true(editor.run(Delete))
  assert_eq(editor.draw(), "|")
  assert_true(editor.undo())
  assert_eq(editor.draw(), "‹x›")
  assert_true(driver.frame(shaper) is Staged(Accepted))
}
