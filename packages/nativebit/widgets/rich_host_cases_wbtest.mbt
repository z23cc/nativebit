///|
/// A host that goes on in the text that it had when this was made, whatever changes since.
priv struct LateHost {
  editor : RichEditor
  session : UInt32
  mut number : UInt64
}

///|
fn LateHost::LateHost(editor : RichEditor) -> LateHost {
  let (session, number) = editor.driver.confirmed_edit()
  { editor, session, number, }
}

///|
fn LateHost::put(
  self : LateHost,
  start : Int32,
  length : Int32,
  text : String,
) -> Unit {
  self.number += 1UL
  self.editor.driver.push_host_key(
    Window,
    0U,
    0U,
    ime=true,
    session=self.session,
    seq=self.number,
    interps=[InsertText(start, length, text)],
  )
}

///|
fn RichEditor::id(self : RichEditor, i : Int32) -> UInt64 {
  self.doc.block(i).unwrap().id
}

///|
test "a late edit is for its own characters, wherever they are" {
  let cases : Array[
    (
      String,
      ((Int32, Int32), (Int32, Int32)),
      (RichEditor) -> Unit raise,
      Array[(Int32, Int32, String)],
      String,
    ),
  ] = [
    // The other part of the selection is behind it now.
    (
      "abc\n\ndef\n\nghi",
      ((0, 1), (1, 1)),
      editor => {
        editor.peer((2, 0), peer => {
          peer.run(MoveTo(editor.id(0), End), at_ms=0UL)
        })
        editor.pick((1, 1), (1, 1))
      },
      [(2, 1, "X")],
      "dX|f⏎ghi⏎abc",
    ),
    (
      "abc\n\ndef\n\nghi",
      ((0, 1), (1, 1)),
      editor => assert_true(editor.run(MoveTo(editor.id(0), End))),
      [(2, 1, "X")],
      "dX|f⏎ghi⏎abc",
    ),
    // Text for what is selected takes what is selected now, and not a block that left it.
    (
      "abc\n\ndef\n\nghi",
      ((0, 1), (2, 1)),
      editor => {
        editor.peer((0, 0), peer => {
          peer.run(MoveTo(editor.id(1), End), at_ms=0UL)
        })
        editor.peer((1, 0), peer => peer.insert("X", at_ms=0UL))
      },
      [(1, 1, "z")],
      "az|hi⏎def",
    ),
    // Text that the document changed on the way in.
    (
      "xy",
      ((0, 1), (0, 1)),
      _ => (),
      [(1, 0, "abc\r\ndef"), (2, 1, "B")],
      "xaB|c\ndefy",
    ),
    (
      "xy",
      ((0, 1), (0, 1)),
      _ => (),
      [(1, 0, "abc\u{FFFC}def"), (2, 1, "B"), (5, 1, "D")],
      "xaBcD|efy",
    ),
    ("xy", ((0, 1), (0, 1)), _ => (), [(1, 0, "a\rb"), (2, 2, "B")], "xaB|y"),
    // The host puts in what is there, and then goes on in that.
    (
      "abcdef",
      ((0, 1), (0, 4)),
      editor => editor.peer((0, 6), peer => peer.insert("X", at_ms=0UL)),
      [(1, 3, "bcd"), (2, 1, "C")],
      "abC|defX",
    ),
    ("ab", ((0, 0), (0, 0)), _ => (), [(1, 1, "b"), (2, 0, "X")], "abX|"),
    (
      "abcd",
      ((0, 1), (0, 3)),
      editor => editor.pick((0, 4), (0, 4)),
      [(1, 2, "bc")],
      "abc|d",
    ),
    // The start and the end of a text that came back share its letters.
    (
      "ababa",
      ((0, 5), (0, 5)),
      editor => {
        editor.peer((0, 0), peer => {
          let pos = (offset : Int32) => {
            ({ text: editor.id(0), offset, } : @richdoc.Pos)
          }
          peer.insert("aba", range=(pos(0), pos(5)), at_ms=0UL)
        })
      },
      [(4, 1, "X")],
      "abaX|",
    ),
    // What went and came back is not what the host had. The rest of it is.
    (
      "abc\n\ndef",
      ((0, 1), (1, 1)),
      editor => {
        assert_true(editor.run(Delete))
        assert_true(editor.undo())
        assert_eq(editor.draw(), "a‹bc⏎d›ef")
      },
      [(2, 1, "X")],
      "abc⏎dX|f",
    ),
    (
      "abc",
      ((0, 3), (0, 3)),
      editor => {
        assert_true(editor.run(SelectAll) && editor.run(Delete))
        assert_true(editor.undo())
      },
      [(1, 1, "X")],
      "X|abc",
    ),
    // Inside of a character of two units, and before an accent.
    ("x🌈y", ((0, 4), (0, 4)), _ => (), [(1, 2, "Z")], "xZ|y"),
    ("xe\u{301}y", ((0, 4), (0, 4)), _ => (), [(1, 2, "Z")], "xZ|y"),
  ]
  for i, case in cases {
    let (markdown, (from, to), change, edits, after) = case
    let editor = rich(markdown)
    editor.pick(from, to)
    let host = LateHost(editor)
    change(editor)
    for edit in edits {
      host.put(edit.0, edit.1, edit.2)
    }
    assert_eq((i, editor.draw()), (i, after))
  }
}

///|
test "a caret beside an accent is where the next text goes" {
  // The caret is not in the middle of a character, so the text after it is not either.
  let editor = rich("xe\u{301}y")
  editor.pick((0, 4), (0, 4))
  editor.host([InsertText(1, 1, "Z")])
  assert_eq(editor.draw(), "xZ\u{301}|y")
  editor.host([InsertText(-1, 0, "W")], ime=false)
  assert_eq(editor.draw(), "xZ\u{301}W|y")
}

///|
test "a correction is one change for the app and for undo" {
  let editor = rich("teh cat")
  editor.pick((0, 7), (0, 7))
  let told = []
  editor.on_edits(_ => told.push(editor.draw()))
  editor.host([InsertText(0, 3, "the")])
  assert_eq(told, ["the| cat"])
  assert_true(editor.undo())
  assert_eq(editor.draw(), "teh cat|")
  assert_true(editor.redo())
  assert_eq(editor.draw(), "the| cat")
}

///|
test "undo knows a syllable without what is composed after it" {
  // As Windows sends it: all of the new text, and then a mark over its end.
  let editor = rich("")
  editor.host([SetMarkedText(0, 0, 1, 0, "ㄱ", [])])
  let told = []
  editor.on_edits(_ => told.push(editor.draw()))
  editor.host([InsertText(0, 1, "가ㄴ"), SetMarkedText(1, 1, 1, 0, "ㄴ", [])])
  assert_eq(editor.draw(), "가[ㄴ|]")
  assert_eq(told, ["가|", "가[ㄴ|]"])
  editor.host([InsertText(1, 1, "나")])
  assert_eq(editor.draw(), "가나|")
  assert_true(editor.undo())
  assert_eq(editor.draw(), "가|")
  assert_true(editor.undo())
  assert_eq(editor.draw(), "|")
}

///|
test "an edit that a callback of the app overtakes is for the new selection" {
  let editor = rich("abc")
  editor.pick((0, 1), (0, 1))
  let host = LateHost(editor)
  editor.on_edits(_ => editor.pick((0, 0), (0, 0)))
  editor.host([SetMarkedText(-1, 0, 1, 0, "n", [])])
  assert_eq(editor.draw(), "|anbc")
  // It was for a composition that is over.
  host.number += 1UL
  host.put(-1, 0, "你")
  assert_eq(editor.draw(), "|anbc")
}

///|
test "the app hears of an edit only when there was one" {
  let editor = rich("---\n\nabc")
  editor.pick((1, 0), (1, 0))
  let driver = editor.driver
  let edited = () => {
    driver.take_actions().filter(action => action is TextEdited(_)).length()
  }
  ignore(edited())
  // It selects the divider before it.
  editor.host([Selector(@engine.sel_delete_backward)], ime=false)
  assert_eq(editor.draw(), "‹\u{FFFC}›⏎abc")
  assert_eq(edited(), 0)
  editor.host([Selector(@engine.sel_delete_backward)], ime=false)
  assert_eq(edited(), 1)
  // A composition counts once it is settled, and not when it is taken back.
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  assert_eq(edited(), 0)
  editor.host([SetMarkedText(-1, 0, 0, 0, "", [])])
  assert_eq(edited(), 0)
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  editor.host([InsertText(-1, 0, "你")])
  assert_eq(edited(), 1)
  // What it replaced is gone also when nothing came for it.
  editor.pick((0, 0), (0, 1))
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  assert_eq(edited(), 0)
  editor.host([SetMarkedText(-1, 0, 0, 0, "", [])])
  assert_eq(editor.draw(), "|abc")
  assert_eq(edited(), 1)
  // Text as it was is no change either.
  editor.pick((0, 0), (0, 1))
  editor.host([SetMarkedText(-1, 0, 1, 0, "a", [])])
  editor.host([InsertText(-1, 0, "a")])
  assert_eq(editor.draw(), "a|bc")
  assert_eq(edited(), 0)
}

///|
test "a paste that is too long replaces nothing" {
  let editor = rich("old")
  assert_true(editor.run(SelectAll))
  let lines = Array::make(20000, "x").join("\n")
  assert_eq(editor.rejected(), 0)
  ignore(editor.driver.push_paste("\{lines}\nEND"))
  assert_eq(editor.draw(), "‹old›")
  assert_eq(editor.rejected(), 1)
  assert_true(!editor.can_undo())
  ignore(editor.driver.push_paste(lines))
  assert_eq(editor.doc.count(), 20000)
  assert_eq(editor.rejected(), 1)
}

///|
test "the places of a host cost no more the longer a composition is open" {
  let editor = rich("ab")
  editor.pick((0, 1), (0, 1))
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  let session = editor.driver.ime_session()
  let peer = @richdoc.Editor::new(editor.document(), site=9U)
  for i in 0..<3000 {
    let text = ["yanib", "zanib"][i % 2]
    let body : @richdoc.Body = Paragraph(@richdoc.Inlines::new(text))
    let update = peer.run(SetBody(editor.id(0), body), at_ms=0UL).unwrap()
    assert_true(editor.apply_remote(update.edits))
  }
  assert_eq(editor.draw(), "za[ni|]b")
  // The input method was not disturbed, and what it settles has its place.
  assert_eq(editor.driver.ime_session(), session)
  let { views, .. } = editor.host
  assert_eq(views.length(), 1)
  assert_true(views[0].runs.length() < 4)
  editor.host([InsertText(1, 2, "你")])
  assert_eq(editor.draw(), "za你|b")
}

///|
test "a field of a document belongs to its window and keeps its state" {
  // A node that is disabled stays that.
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let scope = root.scope()
  let editor = RichEditor::new(
    driver,
    scope,
    @richdoc.read_text("abc").document,
  )
  let node = @signal.NodeHandle::box(scope, driver.scene(), 2UL)
  assert_true(root.append(node))
  driver.scene().set_control_flags(node.id(), @engine.ctrl_disabled) |> ignore
  assert_true(editor.adopt(node, 2UL))
  assert_true(driver.is_disabled_within(node))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.on_submit_result(Accepted)
  assert_true(!driver.focus_id(node.id()))
  editor.host([InsertText(-1, 0, "X")], ime=false)
  assert_eq(editor.draw(), "|abc")
  // A node of another window has the same number as one of this, and is not it.
  let other = @signal.SceneDriver::new(@signal.Graph::new())
  let top = other.mount_root(1UL).unwrap()
  let foreign = @signal.NodeHandle::box(top.scope(), other.scene(), 3UL)
  assert_true(top.append(foreign))
  assert_eq(foreign.id(), node.id())
  assert_true(!editor.adopt(foreign, 3UL))
  assert_eq(editor.field, Some(node.id()))
}

///|
test "a selector that the field does not take is asked for once" {
  let asked = []
  let editor = RichEditor::fixture(@richdoc.read_text("abc").document, target=target => {
    ..target,
    key: ev => {
      asked.push(ev.selector)
      false
    },
  })
  editor.host([Selector(@engine.sel_move_up)], ime=false)
  assert_eq(asked, [@engine.sel_move_up])
}

///|
/// What an assistive technology is told of a field, and then `change`, and then what it writes.
fn written_by_ax(
  markdown : String,
  before : (RichEditor) -> Unit raise,
  change : (RichEditor) -> Unit raise,
) -> (Bool, String) raise {
  let editor = rich(markdown)
  let driver = editor.driver
  before(editor)
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.on_submit_result(Accepted)
  assert_true(driver.encode_ax_publish_packet_v7(1U) is Some(_))
  driver.ax_published()
  change(editor)
  let done = driver.push_ax_action(3, 2UL, value="AX", rev=1U)
  (done, editor.draw())
}

///|
test "what an assistive technology writes is for the text it was told" {
  let compose : (RichEditor) -> Unit raise = editor => {
    editor.pick((0, 1), (0, 1))
    editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  }
  assert_eq(written_by_ax("abc", _ => (), _ => ()), (true, "AX|"))
  // The caret went to another block, or the block to another place.
  assert_eq(
    written_by_ax("abc\n\ndef", _ => (), editor => editor.pick((1, 0), (1, 0))),
    (true, "AX|⏎def"),
  )
  assert_eq(
    written_by_ax("abc\n\ndef", _ => (), editor => {
      editor.peer((1, 0), peer => peer.run(MoveTo(editor.id(0), End), at_ms=0UL))
    }),
    (true, "def⏎AX|"),
  )
  // What a peer wrote meanwhile stays.
  assert_eq(
    written_by_ax("abc", _ => (), editor => {
      editor.peer((0, 1), peer => peer.insert("X", at_ms=0UL))
    }),
    (true, "AX|X"),
  )
  // A composition ends before, and all of the text goes.
  assert_eq(written_by_ax("abc", compose, _ => ()), (true, "AX|"))
  assert_eq(written_by_ax("abc", _ => (), compose), (true, "AX|ni"))
  // There is nothing to replace.
  assert_eq(written_by_ax("---", _ => (), _ => ()), (false, "‹\u{FFFC}›"))
  assert_eq(
    written_by_ax("abc\n\ndef", _ => (), editor => {
      editor.pick((0, 0), (1, 0))
      assert_true(editor.run(Delete))
    }),
    (false, "|def"),
  )
}
