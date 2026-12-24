///|
/// A page with a list for `/` and one for `@`, whose entries put a mention in.
fn menu_page(markdown : String, height~ : Float = 400.0) -> RichPage raise {
  let page = RichPage(markdown, height~)
  let { editor, driver, .. } = page
  let scope = driver.root_scope()
  let ui = Ui::new(driver, scope)
  let blocks = rich_entries()
  assert_true(
    ui.rich_menu(scope, 20UL, editor, '/', "Insert", query => {
      match_entries(blocks, query)
    }),
  )
  let people = ["Ann", "Bob", "李雷"].mapi((i, name) => {
    let id = i.to_uint64() + 1UL
    let who : @richdoc.Atom = Mention({
      kind: "user",
      id: id.to_string(),
      label: name,
    })
    { key: id, label: name, pick: Run(InsertAtom(who)), }
  })
  assert_true(
    ui.rich_menu(scope, 21UL, editor, '@', "People", query => {
      match_entries(people, query)
    }),
  )
  page.frame()
  page
}

///|
/// The open list as an assistive technology has it: its name, its options and a star behind the
/// active one. It has to belong to the field, which has the focus. "" without a list.
fn RichPage::listed(self : RichPage) -> String raise {
  let packet = self.driver.encode_ax_packet_v7(1U).unwrap()
  // A header of 32 bytes, and 72 for each node: its role at 12, its label at 32, its state at 56
  // and its owner at 60.
  let at = off => {
    for i in 0..<4; n = 0 {
      continue n | (packet[off + i].to_int() << (8 * i))
    } nobreak {
      n
    }
  }
  let label = node => {
    let from = at(20) + at(node + 32)
    String::from_array(
      Array::makei(at(node + 36), i => {
        let unit = packet[from + 2 * i].to_int() |
          (packet[from + 2 * i + 1].to_int() << 8)
        unit.unsafe_to_char()
      }),
    )
  }
  let out = StringBuilder()
  for i in 0..<at(16) {
    let node = 32 + i * 72
    match at(node + 12) {
      19 => {
        assert_eq(at(node + 60), at(12))
        assert_eq(label(32 + at(12) * 72), "Notes")
        out.write_string("\{label(node)}:")
      }
      20 => {
        let active = (at(node + 56) & 0x400) != 0
        out.write_string(" \{label(node)}\{if active { "*" } else { "" }}")
      }
      _ => ()
    }
  }
  out.to_string()
}

///|
fn RichPage::type_each(self : RichPage, text : String) -> Unit raise {
  for c in text {
    self.type_text(c.to_string())
  }
}

///|
/// The keys that `code` sends on a platform without selectors and on one that has them.
fn RichPage::press(
  self : RichPage,
  code : UInt32,
  selector : UInt32,
  plain : Bool,
) -> Unit raise {
  self.host_key(code, 0U, selectors=if plain { [] } else { [selector] })
}

///|
/// Clicks a row of the list that is `key`. Where it was.
fn RichPage::press_row(
  self : RichPage,
  key : UInt64,
  row : UInt64,
) -> @nb.Rect raise {
  let scene = self.driver.scene()
  let row = scene.find_unique_by_key(part_key(key, 0x524D524F5700UL + row))
  let r = scene.window_rect(row).unwrap()
  for phase in ([Down, Up] : Array[@engine.PointerPhase]) {
    self.driver.push_pointer(r.x + 5.0, r.y + 5.0, phase, now_ns=self.now_ns)
  }
  self.frame()
  r
}

///|
/// What a peer does with the document as it is.
fn RichPage::by_peer(
  self : RichPage,
  f : (@richdoc.Editor) -> @richdoc.Update?,
) -> Unit raise {
  let peer = @richdoc.Editor::new(self.editor.doc.document(), site=2U)
  assert_true(self.editor.apply_remote(f(peer).unwrap().edits))
  self.frame()
}

///|
test "a mark opens its list, and what is typed narrows it down" {
  let page = menu_page("abc")
  page.click((0, 3))
  // In a word it is a character like any other.
  page.type_each("/")
  assert_eq(page.listed(), "")
  page.type_each(" /")
  assert_eq(
    page.listed(),
    "Insert: Text* Heading 1 Heading 2 Heading 3 Bulleted list Numbered list To-do list Quote",
  )
  page.type_each("hea")
  assert_eq(page.listed(), "Insert: Heading 1* Heading 2 Heading 3")
  page.type_each("x")
  assert_eq(page.listed(), "")
  page.keys([@engine.sel_delete_backward])
  assert_eq(page.listed(), "Insert: Heading 1* Heading 2 Heading 3")
  // A space right behind the mark says that it was meant as it is.
  page.keys(Array::make(3, @engine.sel_delete_backward))
  page.type_each(" ")
  assert_eq(page.listed(), "")
  page.type_each("(@b")
  assert_eq(page.listed(), "People: Bob*")
  // With the mark the list goes.
  page.keys(Array::make(2, @engine.sel_delete_backward))
  assert_eq(page.listed(), "")
  page.type_each("中@")
  assert_eq(page.listed(), "People: Ann* Bob 李雷")
}

///|
test "Return or Tab picks and does not part the block, in one step of the history" {
  for plain in [true, false] {
    for
      key in [
        (@engine.vk_return, @engine.sel_insert_newline),
        (@engine.vk_tab, @engine.sel_insert_tab),
      ] {
      let page = menu_page("abc\n\n- x")
      let { editor, .. } = page
      page.click((0, 3))
      page.type_each(" /head")
      page.press(@engine.vk_down, @engine.sel_move_down, plain)
      assert_eq(page.listed(), "Insert: Heading 1 Heading 2* Heading 3")
      page.press(@engine.vk_up, @engine.sel_move_up, plain)
      page.press(@engine.vk_down, @engine.sel_move_down, plain)
      ignore(page.edited())
      let edits = editor.count_edits()
      page.press(key.0, key.1, plain)
      assert_eq(
        (editor.draw(), editor.markdown()),
        ("abc |⏎x", "## abc&#32;\n\n- x"),
      )
      assert_eq((page.listed(), page.edited()), ("", 1))
      assert_true(edits.val > 0)
      assert_true(editor.undo())
      page.frame()
      assert_eq((editor.draw(), page.listed()), ("abc /head|⏎x", ""))
      // It has its usual meaning again.
      page.press(@engine.vk_return, @engine.sel_insert_newline, false)
      assert_eq(editor.draw(), "abc /head⏎|⏎x")
    }
  }
}

///|
test "Escape closes the list and leaves what was typed" {
  for plain in [true, false] {
    let page = menu_page("")
    let { editor, .. } = page
    page.click((0, 0))
    page.type_each("/he")
    assert_true(page.listed() != "")
    page.press(@engine.vk_escape, @engine.sel_cancel_operation, plain)
    assert_eq((editor.draw(), page.listed()), ("/he|", ""))
    assert_eq(page.driver.scene().focused_id(), page.field.id())
    page.type_each("a")
    assert_eq((editor.draw(), page.listed()), ("/hea|", ""))
  }
}

///|
test "a mark of the input method opens nothing, and it keeps its keys" {
  let page = menu_page("")
  let { editor, driver, .. } = page
  page.click((0, 0))
  for text in ["/", "@"] {
    editor.host([SetMarkedText(-1, 0, 1, 0, text, [])])
    page.frame()
    assert_eq(page.listed(), "")
    editor.host([InsertText(-1, 0, text)])
    page.frame()
    assert_eq(page.listed(), "")
    page.type_each(" ")
  }
  page.type_each("@")
  editor.host([SetMarkedText(-1, 0, 2, 0, "li", [])])
  page.frame()
  // The names are not looked up by the letters of a syllable.
  assert_eq(page.listed(), "People: Ann* Bob 李雷")
  for
    key in [
      @engine.vk_return, @engine.vk_tab, @engine.vk_escape, @engine.vk_up, @engine.vk_down,
    ] {
    let ev = { ..@signal.KeyInput::selector(0U), key_code: key, }
    assert_true(!driver.has_key_meaning(ev))
  }
  editor.host([InsertText(-1, 0, "李")])
  page.frame()
  assert_eq(page.listed(), "People: 李雷*")
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  assert_eq(editor.draw(), "/ @ 李雷|")
}

///|
test "a click picks, and a press or a caret elsewhere closes" {
  let page = menu_page("abc\n\nd\n\n``` \ne\n```")
  let { editor, driver, .. } = page
  let open = () => {
    page.click((1, 1))
    page.type_each(" @")
    assert_true(page.listed() != "")
  }
  open()
  // Below the mark and not over it.
  let (_, y) = page.point((1, 2))
  assert_true(page.press_row(21UL, 1UL).y > y)
  assert_eq(editor.draw(), "abc⏎d Bob|⏎e")
  assert_eq(page.listed(), "")
  assert_eq(driver.scene().focused_id(), page.field.id())
  page.type_each("!")
  assert_eq(editor.draw(), "abc⏎d Bob!|⏎e")
  open()
  page.click((0, 1))
  assert_eq((editor.draw(), page.listed()), ("a|bc⏎d @ Bob!⏎e", ""))
  open()
  page.keys([@engine.sel_move_left])
  page.keys([@engine.sel_move_right])
  assert_eq(page.listed(), "")
  open()
  assert_true(driver.focus_id(page.around.id()))
  page.frame()
  assert_eq(page.listed(), "")
  assert_true(driver.focus_id(page.field.id()))
  page.frame()
  assert_eq(page.listed(), "")
  // Code has marks of its own.
  page.click((2, 0))
  page.type_each("/")
  assert_eq(page.listed(), "")
}

///|
test "a list keeps to its mark while others edit, and is there only with it" {
  let lines = Array::makei(40, i => "line \{i}")
  let page = menu_page(["abc", ..lines].join("\n\n"), height=200.0)
  let { editor, driver, .. } = page
  page.click((0, 3))
  page.type_each(" /he")
  let peer = @richdoc.Editor::new(editor.doc.document(), site=2U)
  let update = peer
    .insert("XY", range=(editor.at(0, 1), editor.at(0, 1)), at_ms=1UL)
    .unwrap()
  assert_true(editor.apply_remote(update.edits))
  page.frame()
  assert_eq(page.listed(), "Insert: Heading 1* Heading 2 Heading 3")
  driver.push_scroll(400.0, 150.0, 0.0, 300.0) |> ignore
  page.frame()
  assert_eq(page.listed(), "")
  driver.push_scroll(400.0, 150.0, 0.0, -300.0) |> ignore
  page.frame()
  assert_eq(page.listed(), "Insert: Heading 1* Heading 2 Heading 3")
  page.locked.set(true)
  page.frame()
  assert_eq(page.listed(), "")
  page.locked.set(false)
  page.frame()
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  assert_true(editor.draw().has_prefix("aXYbc |⏎line 0"))
}

///|
test "an entry that has no meaning at its place only takes the text away" {
  let page = RichPage("")
  let { editor, driver, .. } = page
  let scope = driver.root_scope()
  let ui = Ui::new(driver, scope)
  let called = []
  let more = scope.signal(false)
  assert_true(
    ui.rich_menu(scope, 20UL, editor, '/', "Insert", _ => {
      let entries : Array[RichEntry] = [
        { key: 1UL, label: "In", pick: Run(Indent), },
        {
          key: 2UL,
          label: "Ask",
          pick: Call(() => called.push(editor.draw())),
        },
      ]
      if more.get() {
        entries.insert(0, { key: 3UL, label: "New", pick: Run(Enter), })
      }
      entries
    }),
  )
  page.frame()
  page.click((0, 0))
  page.type_each("a /")
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  assert_eq(editor.draw(), "a |")
  page.type_each("/b")
  page.press(@engine.vk_down, @engine.sel_move_down, false)
  // What the app finds later does not move the active entry.
  more.set(true)
  page.frame()
  assert_eq(page.listed(), "Insert: New In Ask*")
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  assert_eq((editor.draw(), called), ("a |", ["a |"]))
}

///|
test "a question is over for good once more than its end changes" {
  let enter = (page : RichPage) => {
    page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  }
  let run = (page : RichPage, command : @richdoc.Command, from, to) => {
    page.by_peer(doc => {
      doc.select(page.editor.at(0, from), page.editor.at(0, to))
      doc.run(command, at_ms=1UL)
    })
  }
  let write = (page : RichPage, at) => {
    page.by_peer(doc => {
      doc.insert(
        "e",
        range=(page.editor.at(0, at), page.editor.at(0, at)),
        at_ms=1UL,
      )
    })
  }
  let changes : Array[((RichPage) -> Unit raise, String)] = [
    // The caret goes on into what was there.
    (page => page.keys([@engine.sel_move_right]), "x @bB⏎|udget"),
    // Others write in it, or give it another look or kind.
    (page => write(page, 3), "x @eb⏎|Budget"),
    (page => run(page, Toggle(Code), 2, 4), "x @b⏎|Budget"),
    (page => run(page, Toggle(Bold), 3, 4), "x @b⏎|Budget"),
    (page => run(page, SetKind(Heading(H1)), 0, 0), "x @b⏎|Budget"),
  ]
  for i, change in changes {
    let page = menu_page("x Budget")
    page.click((0, 2))
    page.type_each("@b")
    assert_eq(page.listed(), "People: Bob*")
    (change.0)(page)
    assert_eq((i, page.listed()), (i, ""))
    enter(page)
    assert_eq((i, page.editor.draw()), (i, change.1))
  }
  // What others write around it is not in it.
  let page = menu_page("x Budget")
  page.click((0, 2))
  page.type_each("@b")
  write(page, 0)
  write(page, 5)
  assert_eq(page.listed(), "People: Bob*")
  enter(page)
  assert_eq(page.editor.draw(), "ex Bob|eBudget")
  assert_true(page.editor.undo())
  assert_eq(page.editor.draw(), "ex @b|eBudget")
}

///|
test "what a mark has to follow" {
  let page = menu_page("[a b](https://ex.org)")
  page.click((0, 2))
  page.type_each("@")
  assert_eq(page.listed(), "")
  let cases = [
    ("中", true),
    ("𠮷", true),
    ("か", true),
    ("ｶ", true),
    ("，", true),
    ("（", true),
    ("。", true),
    ("ＡＢ", false),
    ("１", false),
    ("𐐷", false),
    ("한", false),
    ("👩‍💻", false),
    ("á", false),
  ]
  for case in cases {
    let page = menu_page("")
    page.click((0, 0))
    page.type_text(case.0)
    page.type_each("@")
    assert_eq((case.0, page.listed() != ""), case)
  }
  // A mention.
  let page = menu_page("")
  page.click((0, 0))
  page.type_each("@b")
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  page.type_each("@")
  assert_true(page.listed() != "")
}

///|
test "nothing is picked while an input method composes" {
  for key in [20UL, 21UL] {
    let page = menu_page("")
    let { editor, .. } = page
    page.click((0, 0))
    page.type_each(if key == 20UL { "/" } else { "@" })
    editor.host([SetMarkedText(-1, 0, 2, 0, "li", [])])
    page.frame()
    let was = editor.draw()
    ignore(page.press_row(key, 1UL))
    assert_eq((editor.draw(), editor.is_composing()), (was, true))
  }
}

///|
test "a list that is not shown takes no key" {
  // Its scope is hidden, or the window has no layers.
  for hidden in [true, false] {
    let page = RichPage("", layers=hidden)
    let { editor, driver, .. } = page
    let scope = driver.root_scope().child()
    let shown = scope.signal(true)
    scope.show_while(() => shown.get())
    let entries = rich_entries()
    assert_eq(
      Ui::new(driver, scope).rich_menu(scope, 20UL, editor, '/', "Insert", query => {
        match_entries(entries, query)
      }),
      hidden,
    )
    page.frame()
    page.click((0, 0))
    page.type_each("/he")
    assert_eq(page.listed() != "", hidden)
    shown.set(false)
    page.frame()
    assert_eq(page.listed(), "")
    page.press(@engine.vk_return, @engine.sel_insert_newline, false)
    assert_eq(editor.draw(), "/he⏎|")
  }
}

///|
test "a list goes with its text when the page around the editor scrolls" {
  let page = menu_page("abc", height=200.0)
  let { driver, editor, .. } = page
  let scope = driver.root_scope()
  Ui::new(driver, scope).add_box(
    scope,
    page.around,
    4UL,
    layout=column_layout().with_h(Pt(1200.0)),
  )
  |> ignore
  page.frame()
  page.click((0, 3))
  page.type_each(" @")
  let scroll = dy => {
    ignore(driver.push_scroll(450.0, 600.0, 0.0, dy))
    page.frame()
  }
  scroll(20.0)
  assert_true(page.listed() != "")
  scroll(280.0)
  assert_eq(page.listed(), "")
  page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  assert_eq(editor.draw(), "abc @⏎|")
}

///|
test "a list of an editor in a dialog comes to rest" {
  let page = RichPage("")
  let { driver, .. } = page
  let scope = driver.root_scope()
  let ui = Ui::new(driver, scope)
  let editor = RichEditor::new(driver, scope, @richdoc.read_text("").document)
  let mut shown : @signal.NodeHandle? = None
  ui.dialog(
    scope,
    50UL,
    () => true,
    "Edit",
    (sc, panel) => {
      // In the middle of the window its place is no round number.
      shown = Some(ui.rich_editor(sc, panel, 11UL, editor, height=() => 120.0))
      ignore(
        ui.rich_menu(sc, 20UL, editor, '/', "Insert", query => {
          match_entries(rich_entries(), query)
        }),
      )
    },
    _ => (),
  )
  |> ignore
  page.frame()
  assert_true(driver.focus_id(shown.unwrap().id()))
  editor.host([InsertText(-1, 0, "/")], ime=false)
  for _ in 0..<3 {
    page.frame()
  }
  let list = driver.scene().find_by_key(part_key(20UL, 0x524D4C53UL))
  assert_true(list.is_present())
  assert_true(!driver.scene().needs_layout())
}

///|
test "a list that comes late starts at its first entry, whatever the keys" {
  let page = RichPage("")
  let { editor, driver, .. } = page
  let scope = driver.root_scope()
  let ready = scope.signal(false)
  let entries : Array[RichEntry] = [
    { key: 1UL, label: "First", pick: Run(Enter), },
    { key: 0UL, label: "Last", pick: Run(Enter), },
  ]
  assert_true(
    Ui::new(driver, scope).rich_menu(scope, 20UL, editor, '/', "Insert", _ => {
      if ready.get() {
        entries
      } else {
        []
      }
    }),
  )
  page.frame()
  page.click((0, 0))
  page.type_each("/")
  ready.set(true)
  page.frame()
  assert_eq(page.listed(), "Insert: First* Last")
}
