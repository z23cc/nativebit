///|
fn RichEditor::at(self : RichEditor, i : Int32, offset : Int32) -> @richdoc.Pos {
  { text: self.id(i), offset, }
}

///|
/// How many edits the app hears of from now on.
fn RichEditor::count_edits(self : RichEditor) -> Ref[Int32] {
  let count = Ref(0)
  self.on_edits(edits => count.val += edits.length())
  count
}

///|
/// A key as a host sends it, with the selector that the platform has for it.
fn RichPage::host_key(
  self : RichPage,
  code : UInt32,
  mods : UInt32,
  chars~ : String = "",
  selectors~ : Array[UInt32] = [],
) -> Unit raise {
  self.driver.push_host_key(
    Window,
    code,
    mods,
    chars~,
    session=self.driver.ime_session(),
    interps=selectors.map(selector => @engine.KeyInterp::Selector(selector)),
  )
  self.frame()
}

///|
/// Turns the wheel over the editor.
fn RichPage::scroll(self : RichPage, dy : Float) -> Unit raise {
  self.driver.push_scroll(100.0, 150.0, 0.0, dy) |> ignore
  self.frame()
}

///|
fn RichPage::edited(self : RichPage) -> Int32 {
  self.driver
  .take_actions()
  .filter(action => action is TextEdited(10UL))
  .length()
}

///|
fn long_page(first : String) -> RichPage raise {
  let rest = Array::makei(100, i => "abcdef\{i}")
  RichPage([first, ..rest].join("\n\n"))
}

///|
test "nothing that is asked for under the lock changes the document" {
  let slice = @richdoc.read_text("p").to_slice()
  let commands : Array[@richdoc.Command] = [
    Enter,
    HardBreak,
    Backspace,
    Delete,
    SelectAll,
    Toggle(Bold),
    SetKind(Heading(H1)),
    ToggleList(Bullet),
    MoveDown,
    InsertBlock(Divider),
    Paste(slice),
  ]
  let asked : Array[(String, (RichPage) -> Unit raise)] = [
    ("undo", page => page.editor.undo() |> ignore),
    ("redo", page => page.editor.redo() |> ignore),
    ("paste", page => page.driver.push_paste("p") |> ignore),
    (
      "cut",
      page => {
        let cut = @signal.KeyInput::chord(page.driver.primary_mod(), 'x')
        page.driver.push_key(cut) |> ignore
      },
    ),
    ("typed", page => page.editor.host([InsertText(-1, 0, "p")], ime=false)),
    ("ranged", page => page.editor.host([InsertText(0, 2, "p")])),
    (
      "composed",
      page => page.editor.host([SetMarkedText(-1, 0, 1, 0, "p", [])]),
    ),
    ("settled", page => page.editor.host([UnmarkText])),
    (
      "tab",
      page => {
        page.host_key(@engine.vk_tab, 0U, selectors=[@engine.sel_insert_tab])
      },
    ),
    ("kept", page => page.editor.finish(true)),
    ("taken back", page => page.editor.finish(false)),
  ]
  for i, command in commands {
    asked.push(("command \{i}", page => page.editor.run(command) |> ignore))
    asked.push(
      (
        "command \{i} for a range",
        page => {
          let editor = page.editor
          editor.run(command, range=(editor.at(0, 1), editor.at(1, 2)))
          |> ignore
        },
      ),
    )
  }
  let page = RichPage("- abc\n- def")
  let editor = page.editor
  page.click((0, 1))
  // Something to undo and something to make again.
  page.type_text("x")
  assert_true(
    editor.run(Toggle(Bold)) && editor.run(Backspace) && editor.undo(),
  )
  page.locked.set(true)
  page.frame()
  let was = editor.doc.document()
  let edits = editor.count_edits()
  for ask in asked {
    editor.pick((0, 0), (0, 1))
    (ask.1)(page)
    assert_true(editor.doc.document() == was, msg=ask.0)
    assert_eq(edits.val, 0, msg=ask.0)
  }
  assert_true(editor.run(SelectAll))
  assert_eq(editor.draw(), "‹axbc⏎def›")
}

///|
test "a lock that comes in a composition keeps the text as it is typed" {
  for frame in [true, false] {
    let page = RichPage("abc")
    let editor = page.editor
    page.click((0, 0))
    editor.host([SetMarkedText(-1, 0, 2, 0, "# ", [])])
    page.frame()
    let edits = editor.count_edits()
    page.edited() |> ignore
    page.locked.set(true)
    if frame {
      page.frame()
    } else {
      // The focus goes before the frame comes.
      let around = page.driver.scene().find_by_key(2UL)
      assert_true(page.driver.focus_id(around))
      page.frame()
    }
    assert_eq(editor.draw(), "# |abc")
    assert_true(!editor.doc.is_composing())
    assert_eq(edits.val, 0)
    assert_eq(page.edited(), 1)
  }
}

///|
/// The mounted row, the one that is scrolled away, and the one that changed since the last frame.
test "a line is the same one wherever its row is" {
  let long = "0123456789".repeat(15)
  let deleted = (before : (RichPage) -> Unit raise) => {
    let page = long_page(long)
    page.click((0, 60))
    before(page)
    page.keys([@engine.sel_delete_to_beginning_of_line])
    (page.editor.doc.block(0).unwrap().extent(), page.editor.ends().1.offset)
  }
  let mounted = deleted(_ => ())
  assert_eq(mounted, (139, 49))
  assert_eq(deleted(page => page.scroll(1800.0)), mounted)
  assert_eq(
    deleted(page => page.editor.host([InsertText(-1, 0, "X")], ime=false)),
    mounted,
  )
  // An edit of the document itself, whose rows are to be built yet.
  let page = long_page(long)
  page.click((0, 60))
  assert_true(page.editor.run(Enter))
  page.driver.push_key(
    @signal.KeyInput::selector(@engine.sel_move_to_end_of_line),
  )
  |> ignore
  assert_eq(page.editor.ends().1, page.editor.at(1, 49))
}

///|
test "steps by lines and pages do not care what is in sight" {
  let step = (selector : UInt32, away : Bool) => {
    let page = long_page("first")
    page.click((2, 2))
    if away {
      page.scroll(1800.0)
      assert_true(page.driver.ime_caret_rect() is None)
    }
    page.keys([selector])
    assert_true(page.driver.ime_caret_rect() is Some(_))
    let focus = page.editor.ends().1
    (page.editor.doc.index_of(focus.text).unwrap(), focus.offset)
  }
  for away in [false, true] {
    assert_eq(step(@engine.sel_move_up, away), (1, 2))
    assert_eq(step(@engine.sel_move_down, away), (3, 2))
  }
  let turned = (away : Bool) => {
    let page = long_page("first")
    page.click((2, 2))
    if away {
      page.scroll(1800.0)
    }
    page.driver.push_key(@signal.KeyInput::key(@engine.vk_page_down)) |> ignore
    page.frame()
    let focus = page.editor.ends().1
    (page.editor.doc.index_of(focus.text).unwrap(), focus.offset)
  }
  let near = turned(false)
  assert_true(near.0 > 5 && near.1 == 2)
  assert_eq(turned(true), near)
}

///|
test "only a soft wrap has two sides" {
  let page = RichPage("~~~\nabc\n\ndef\n~~~")
  let editor = page.editor
  let (home, end) = (
    @engine.sel_move_to_beginning_of_line, @engine.sel_move_to_end_of_line,
  )
  page.click((0, 4))
  page.keys([end, home])
  assert_eq(editor.ends().1.offset, 4)
  page.keys([end, @engine.sel_delete_to_beginning_of_line])
  assert_eq(editor.draw(), "abc\n|\ndef")
  // At the end of a line that goes on, and not at the start of the next.
  let page = RichPage("0123456789".repeat(15))
  let y = () => page.driver.ime_caret_rect().unwrap().1.y
  page.click((0, 2))
  let first = y()
  page.keys([end])
  assert_eq((page.editor.ends().1.offset, y()), (49, first))
  page.keys([home])
  assert_eq((page.editor.ends().1.offset, y()), (0, first))
  // Other keys that come to the same place mean the start of the next line.
  page.keys([end, @engine.sel_move_left, @engine.sel_move_right])
  assert_eq(page.editor.ends().1.offset, 49)
  assert_true(y() > first)
}

///|
test "the column of Up and Down ends with any other move" {
  let page = RichPage("abcdef\n\nab\n\nabcdef")
  let editor = page.editor
  let (up, down) = (@engine.sel_move_up, @engine.sel_move_down)
  page.click((0, 5))
  page.keys([down, down])
  assert_eq(editor.draw(), "abcdef⏎ab⏎abcde|f")
  page.keys([up, @engine.sel_move_left, @engine.sel_move_right, down])
  assert_eq(editor.draw(), "abcdef⏎ab⏎ab|cdef")
  // An edit of a peer elsewhere is no move.
  page.click((0, 5))
  page.keys([down])
  editor.peer((0, 0), peer => peer.insert("X", at_ms=0UL))
  page.keys([down])
  assert_eq(editor.draw(), "Xabcdef⏎ab⏎abcde|f")
}

///|
test "a drag goes on from the word it began at, whatever a peer writes" {
  for back in [false, true] {
    let page = RichPage("one two\n\nthree four")
    let editor = page.editor
    let (from, to) = if back { ((1, 2), (0, 5)) } else { ((0, 5), (1, 2)) }
    page.pointer(from, Down)
    page.pointer(from, Up)
    page.now_ns += 100000000UL
    page.pointer(from, Down)
    editor.peer((from.0, 0), peer => peer.insert("XX ", at_ms=0UL))
    page.frame()
    page.pointer(to, Move)
    page.pointer(to, Up)
    assert_eq(
      editor.draw(),
      if back {
        "one ‹two⏎XX three› four"
      } else {
        "XX one ‹two⏎three› four"
      },
    )
    // What comes beside the word is not of it.
    let page = RichPage("one two\n\nthree four")
    page.pointer(from, Down)
    page.pointer(from, Up)
    page.now_ns += 100000000UL
    page.pointer(from, Down)
    let start = if back { 0 } else { 4 }
    page.editor.peer((from.0, start), peer => peer.insert("Y", at_ms=0UL))
    page.frame()
    page.pointer(to, Move)
    page.pointer(from, Move)
    page.pointer(from, Up)
    assert_eq(
      page.editor.draw(),
      if back {
        "one two⏎‹Ythree› four"
      } else {
        "one ‹Ytwo›⏎three four"
      },
    )
  }
}

///|
test "a drag keeps the anchor that the selection has" {
  for back in [false, true] {
    let page = RichPage("one two three")
    let editor = page.editor
    let (first, last) = if back { (1, 2) } else { (7, 9) }
    page.pointer((0, 4), Down)
    page.pointer((0, first), Move)
    editor.peer((0, 4), peer => peer.insert("Y", at_ms=0UL))
    page.frame()
    let anchor = editor.ends().0
    page.pointer((0, last), Move)
    assert_eq(editor.ends(), (anchor, editor.at(0, last)))
  }
}

///|
test "the box of a task is for its own item" {
  let done = (editor : RichEditor) => {
    let levels = editor.doc.block(0).unwrap().levels
    [
      for level in levels => level is Item(_, Task(true))
    ]
  }
  for i, x in ([41.0, 17.0] : Array[Float]) {
    let expected = [i == 0, i == 1]
    let page = RichPage("- [ ]\n  - [ ] nested")
    let (left, y) = page.point((0, 0))
    page.driver.push_pointer(left - x, y, Down)
    page.driver.push_pointer(left - x, y, Up)
    page.frame()
    assert_eq(done(page.editor), expected)
    // And as an assistive technology presses it.
    let page = RichPage("- [ ]\n  - [ ] nested")
    let driver = page.driver
    assert_true(driver.encode_ax_publish_packet_v7(1U) is Some(_))
    driver.ax_published()
    let (left, y) = page.point((0, 0))
    let box = driver.scene().hit_test_accepted(left - x, y)
    let packed = (box.gen.to_uint64() << 32) | box.idx.to_uint64()
    assert_true(driver.push_ax_action_packed(1, packed))
    page.frame()
    assert_eq(done(page.editor), expected)
  }
}

///|
test "the host reads the caret in the text that it was given" {
  let page = RichPage("abc")
  let editor = page.editor
  page.click((0, 2))
  editor.host([SetMarkedText(-1, 0, 1, 0, "文", [])])
  page.frame()
  let x = () => page.driver.ime_caret_rect().unwrap().1.x
  let before = x()
  editor.peer((0, 0), peer => peer.insert("123456", at_ms=0UL))
  page.frame()
  assert_eq(editor.draw(), "123456ab[文|]c")
  assert_eq(page.driver.ime_model().unwrap().text, "ab文c")
  assert_eq(page.driver.ime_caret_rect().unwrap().0, 3)
  // It is drawn where the text is now.
  assert_true(x() > before)
  // The end that moves is before the other one.
  let page = RichPage("abc\n\ndef")
  for ends in [((1, 2), (0, 1)), ((1, 3), (1, 1))] {
    let (from, to) = ends
    page.click(from)
    page.click(to, mods=@engine.mod_shift)
    let model = page.driver.ime_model().unwrap()
    let caret = page.driver.ime_caret_rect().unwrap().0
    assert_eq((caret, page.editor.ends().1.offset), (model.sel_start, 1))
    // The other way around the host has the same text, and the caret at the other end.
    let number = page.driver.confirmed_edit()
    let (anchor, focus) = page.editor.ends()
    assert_true(page.editor.select(focus, anchor))
    page.frame()
    if from.0 == to.0 {
      assert_eq(page.driver.confirmed_edit(), number)
    }
    let caret = page.driver.ime_caret_rect().unwrap().0
    assert_eq(caret, model.sel_start + model.sel_len)
  }
}

///|
test "a key does the same with the selector of the platform" {
  let (shift, alt, ctrl) = (
    @engine.mod_shift, @engine.mod_alt, @engine.mod_ctrl,
  )
  let cases : Array[(UInt32, UInt32, UInt32, String)] = [
    (
      @engine.vk_down,
      alt | shift,
      @engine.sel_move_down_and_modify_selection,
      "def⏎a|bc⏎ghi",
    ),
    (@engine.vk_end, ctrl, @engine.sel_move_to_end_of_line, "abc⏎def⏎ghi|"),
    (
      @engine.vk_end,
      ctrl | shift,
      @engine.sel_move_to_end_of_line_and_modify_selection,
      "a‹bc⏎def⏎ghi›",
    ),
    (@engine.vk_down, ctrl, @engine.sel_move_down, "abc⏎d|ef⏎ghi"),
    (@engine.vk_right, ctrl, @engine.sel_move_word_right, "abc|⏎def⏎ghi"),
    (
      @engine.vk_right, shift, @engine.sel_move_right_and_modify_selection, "a‹b›c⏎def⏎ghi",
    ),
  ]
  for case in cases {
    let (code, mods, selector, after) = case
    for selectors in [[], [selector]] {
      let page = RichPage("abc\n\ndef\n\nghi")
      page.driver.set_primary_mod(ctrl)
      let keys = rich_keys(ctrl)
      page.editor.view.unwrap().keys.clear()
      for entry in keys {
        page.editor.view.unwrap().keys[entry.0] = entry.1
      }
      page.click((0, 1))
      page.host_key(code, mods, selectors~)
      assert_eq(page.editor.draw(), after)
    }
  }
}

///|
test "the keys of the app come before those of the platform" {
  let page = RichPage("abc\n\ndef", keys=[
    (@engine.chord_key(0U, @engine.vk_return), Run(HardBreak)),
    (@engine.chord_key(0U, @engine.vk_backspace), Run(SetKind(Heading(H1)))),
    (@engine.chord_key(@engine.mod_shift, @engine.vk_down), Run(MoveDown)),
  ])
  let editor = page.editor
  page.click((0, 1))
  page.host_key(@engine.vk_return, 0U, chars="\r", selectors=[
    @engine.sel_insert_newline,
  ])
  assert_eq(editor.draw(), "a\n|bc⏎def")
  page.host_key(@engine.vk_backspace, 0U, selectors=[
    @engine.sel_delete_backward,
  ])
  assert_true(editor.doc.block(0).unwrap().body is Heading(H1, _))
  // Two selectors for one key are still one key.
  page.host_key(@engine.vk_down, @engine.mod_shift, selectors=[
    @engine.sel_move_down_and_modify_selection, @engine.sel_move_to_end_of_line_and_modify_selection,
  ])
  assert_eq(editor.draw(), "def⏎a\n|bc")
}

///|
test "a chord of the editor is not left to the window" {
  let page = RichPage("abc")
  let press = (mods : UInt32, key : Char) => {
    page.driver.push_key(
      @signal.KeyInput::chord(page.driver.primary_mod() | mods, key),
    )
  }
  page.click((0, 1), count=2)
  for key in ['b', 'i', 'u', 'e', 'z'] {
    assert_eq(press(0U, key), L3)
  }
  assert_eq(press(@engine.mod_shift, 's'), L3)
  // Those of the clipboard have a tier of their own, for a browser has to do its part.
  for key in ['c', 'v', 'x'] {
    assert_eq(press(0U, key), L2)
  }
  assert_eq(press(0U, 'p'), Unhandled)
}

///|
test "a composition that ends is told of once, whatever ends it" {
  let ends : Array[(String, (RichPage) -> Unit raise, Int32, String)] = [
    ("a click", page => page.click((1, 2)), 1, "a文bc⏎de|f"),
    (
      "a command",
      page => assert_true(page.editor.run(Enter)),
      1,
      "a文⏎|bc⏎def",
    ),
    (
      "the app selects",
      page => page.editor.pick((1, 0), (1, 0)),
      1,
      "a文bc⏎|def",
    ),
    (
      "a peer",
      page => page.editor.peer((0, 2), peer => peer.insert("X", at_ms=0UL)),
      1,
      "a文|X文bc⏎def",
    ),
    ("the host", page => page.editor.host([UnmarkText]), 1, "a文|bc⏎def"),
    ("undo", page => assert_true(page.editor.undo()), 0, "a|bc⏎def"),
  ]
  for end in ends {
    let (what, make, told, after) = end
    let page = RichPage("abc\n\ndef")
    let editor = page.editor
    page.click((0, 1))
    let marked = if what == "a peer" { "文文" } else { "文" }
    editor.host([SetMarkedText(-1, 0, 1, 0, marked, [])])
    page.frame()
    assert_eq(page.edited(), 0)
    make(page)
    page.frame()
    assert_eq((what, editor.draw()), (what, after))
    assert_eq(page.edited(), told, msg=what)
    // What changes no text says nothing of it later.
    let bold = @signal.KeyInput::chord(page.driver.primary_mod(), 'b')
    page.driver.push_key(bold) |> ignore
    page.frame()
    assert_eq(page.edited(), 0, msg=what)
  }
}

///|
test "a picture is asked for once" {
  let asked = []
  let rest = Array::makei(100, i => "abcdef\{i}")
  let page = RichPage(
    ["![cat](animal)", ..rest, "![dog](animal)"].join("\n\n"),
    image=picture => {
      asked.push(picture.url)
      None
    },
  )
  for _ in 0..<3 {
    page.scroll(5000.0)
    page.scroll(-5000.0)
  }
  assert_eq(asked, ["animal"])
  let editor = page.editor
  assert_true(
    editor.run(SetBody(editor.id(0), Picture(@richdoc.Picture::new("other")))),
  )
  page.frame()
  assert_eq(asked, ["animal", "other"])
}

///|
test "a cut leaves the caret in sight" {
  let page = long_page("first")
  let editor = page.editor
  page.click((1, 2))
  editor.pick((1, 2), (50, 2))
  page.scroll(5000.0)
  let cut = @signal.KeyInput::chord(page.driver.primary_mod(), 'x')
  page.driver.push_key(cut) |> ignore
  page.frame()
  assert_eq(editor.doc.count(), 52)
  assert_true(page.driver.ime_caret_rect() is Some(_))
}
