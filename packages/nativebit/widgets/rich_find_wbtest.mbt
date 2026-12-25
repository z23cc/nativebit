///|
/// Finds `query` in an editor of `markdown`.
fn found_in(markdown : String, query : String) -> (RichEditor, RichFind) raise {
  let editor = rich(markdown)
  let find = RichFind::new(editor, editor.driver.root_scope())
  assert_true(find.query.set_text(query))
  (editor, find)
}

///|
/// All matches in the order of the document, by going to each.
fn RichFind::walk(self : RichFind) -> Array[String] {
  Array::makei(self.match_count(), _ => {
    self.find_next() |> ignore
    self.editor.draw()
  })
}

///|
test "matches go over marks and not over blocks, cells or atoms" {
  let grid = "| one | t |\n| --- | --- |\n| wo | two |"
  let (editor, find) = found_in(
    "a **tw**o\n\ntw\n\no\n\n\{grid}\n\n```\ntwo\n```",
    "two",
  )
  assert_eq(find.walk(), [
    "a ‹two›⏎tw⏎o⏎one⏎t⏎wo⏎two⏎two", "a two⏎tw⏎o⏎one⏎t⏎wo⏎‹two›⏎two",
    "a two⏎tw⏎o⏎one⏎t⏎wo⏎two⏎‹two›",
  ])
  // Round at both ends.
  assert_true(find.find_next())
  assert_eq(editor.draw(), "a ‹two›⏎tw⏎o⏎one⏎t⏎wo⏎two⏎two")
  assert_true(find.find_previous())
  assert_eq(editor.draw(), "a two⏎tw⏎o⏎one⏎t⏎wo⏎two⏎‹two›")
  assert_true(find.find_previous())
  assert_eq(editor.draw(), "a two⏎tw⏎o⏎one⏎t⏎wo⏎‹two›⏎two")
  // An atom stops a match of any kind, and no query finds one.
  editor.pick((0, 3), (0, 3))
  let ann : @richdoc.Atom = Mention({ kind: "user", id: "1", label: "two", })
  assert_true(editor.run(InsertAtom(ann)))
  assert_eq(find.match_count(), 2)
  find.find_options(regex=true)
  assert_true(find.query.set_text("t.*o"))
  assert_eq(find.match_count(), 2)
  assert_true(find.query.set_text("\u{FFFC}"))
  assert_eq(find.match_count(), 0)
}

///|
test "no match has half of a character" {
  let (_, find) = found_in("e e\u{301} 👩‍👩‍👧 👩", "e")
  assert_eq(find.match_count(), 1)
  assert_true(find.query.set_text("👩"))
  assert_eq(find.match_count(), 1)
  assert_true(find.query.set_text("e\u{301}"))
  assert_eq(find.match_count(), 1)
  // What starts in one that was not a match can be one.
  let (editor, find) = found_in("🇺🇸🇸🇸 xe\u{301}", "🇸🇸")
  assert_eq(find.walk(), ["🇺🇸‹🇸🇸› xe\u{301}"])
  find.find_options(regex=true)
  assert_true(find.query.set_text("x.|e."))
  assert_eq(find.walk(), ["🇺🇸🇸🇸 x‹e\u{301}›"])
  assert_true(editor.doc.count() == 1)
}

///|
test "the ends of a block and of a word are not where an atom is" {
  let (editor, find) = found_in("aaabbb", "z")
  editor.pick((0, 3), (0, 3))
  let amy : @richdoc.Atom = Mention({ kind: "user", id: "1", label: "Amy", })
  assert_true(editor.run(InsertAtom(amy)))
  find.find_options(regex=true)
  for
    case in [
      ("^bbb$", 0),
      ("^bbb", 0),
      ("aaa$", 0),
      (".*$", 1),
      ("bbb$", 1),
      ("^aaa", 1),
      (".*", 2),
      ("[ab]+", 2),
    ] {
    let (query, count) = case
    assert_true(find.query.set_text(query))
    assert_eq((query, find.match_count()), (query, count))
  }
}

///|
test "the next match is after all that is selected" {
  let (editor, find) = found_in("intro r\n\n\{grid_text(2, 3)}\n\nend r", "r")
  let intro : @richdoc.Pos = { text: editor.id(0), offset: 0, }
  let table = editor.id(1)
  let first = editor.in_table(0, 0, 0)
  let right = editor.in_table(0, 2, 0)
  let left = editor.in_table(1, 0, 0)
  let all : (@richdoc.Pos, @richdoc.Pos) = (
    { text: table, offset: 0, },
    { text: table, offset: 1, },
  )
  for
    ends in [
      (all, 2, 0),
      ((intro, left), 2, 2),
      ((left, intro), 2, 2),
      ((right, left), 2, 0),
      ((left, right), 2, 0),
    ] {
    let ((anchor, focus), next, before) = ends
    editor.select(anchor, focus) |> ignore
    assert_true(find.find_next())
    assert_eq(find.selected().0.text, editor.id(next))
    editor.select(anchor, focus) |> ignore
    assert_true(find.find_previous())
    assert_eq(find.selected().0.text, editor.id(before))
  }
  assert_true(first.text != table)
}

///|
test "each finder of an editor keeps up with it" {
  let (editor, find) = found_in("cat dog", "cat")
  assert_eq(find.match_count(), 1)
  assert_true(find.replacement.set_text("Rat"))
  let other = RichFind::new(editor, editor.driver.root_scope())
  assert_true(other.query.set_text("dog"))
  editor.peer((0, 0), peer => peer.insert("Bob ", at_ms=0UL))
  assert_eq((find.match_count(), other.match_count()), (1, 1))
  assert_true(find.replace_all())
  assert_true(other.find_next())
  assert_eq(editor.draw(), "Bob Rat ‹dog›")
}

///|
test "case, whole words and regular expressions, with an error that has a name" {
  let (editor, find) = found_in("cat Cat scatter\n\nCat42 Cat123", "cat")
  assert_eq(find.match_count(), 2)
  find.find_options(ignore_case=true, whole_word=true)
  assert_eq(find.match_count(), 2)
  find.find_options(regex=true)
  assert_true(find.query.set_text("(Cat)([0-9]+)"))
  assert_eq(find.match_count(), 2)
  assert_true(find.replacement.set_text("$2-$1"))
  assert_true(find.replace_all())
  assert_eq(editor.draw(), "|cat Cat scatter⏎42-Cat 123-Cat")
  assert_true(find.query.set_text("("))
  assert_eq((find.match_count(), find.find_error()), (0, "Invalid regex"))
  assert_true(find.query.set_text("a{1}b{2}"))
  assert_eq(find.find_error(), "Search limit")
  assert_true(find.query.set_text("a*"))
  assert_eq((find.match_count(), find.find_error()), (5, ""))
}

///|
test "what a search costs is that of the document, whatever was done to it" {
  let (editor, find) = found_in("a".repeat(1900), "a")
  find.find_options(regex=true)
  assert_eq(find.match_count(), 1900)
  for _ in 0..<20 {
    editor.pick((0, 0), (0, 0))
    assert_true(editor.change(doc => doc.insert("b", at_ms=0UL)))
    assert_true(editor.undo())
  }
  assert_eq((find.match_count(), find.find_error()), (1900, ""))
  assert_true(editor.change(doc => doc.insert("a".repeat(200), at_ms=0UL)))
  assert_eq((find.match_count(), find.find_error()), (0, "Search limit"))
  assert_false(find.find_next() || find.replace_all())
}

///|
test "two blocks that become one cost no more than a new search of that one" {
  let (editor, find) = found_in(
    "a".repeat(1000) + "\n\n" + "a".repeat(990),
    "a",
  )
  find.find_options(regex=true)
  assert_eq(find.match_count(), 1990)
  editor.pick((1, 0), (1, 0))
  assert_true(editor.run(Backspace))
  assert_eq((find.match_count(), find.find_error()), (1990, ""))
}

///|
test "a replacement that is the same text goes on, and leaves nothing to undo" {
  let (editor, find) = found_in("ba ba", "ba")
  assert_true(find.replacement.set_text("ba"))
  for want in ["‹ba› ba", "ba ‹ba›", "‹ba› ba"] {
    assert_true(find.replace_current())
    assert_eq(editor.draw(), want)
  }
  assert_false(find.replace_all() || editor.can_undo())
  // Nor does it take the link from it when others are replaced.
  let (editor, find) = found_in("a[b](https://a.b)c ABC", "abc")
  find.find_options(ignore_case=true)
  assert_true(find.replacement.set_text("abc"))
  assert_true(find.replace_all())
  assert_eq(editor.markdown().trim(), "a[b](https://a.b)c abc")
  assert_true(editor.undo())
  assert_false(editor.can_undo())
}

///|
test "one is replaced and the next selected, and all in one step with the first style" {
  let (editor, find) = found_in("a **b**a\n\nba b", "ba")
  assert_true(find.replacement.set_text("xyz"))
  // The first press only shows what it would replace.
  assert_true(find.replace_current())
  assert_eq(editor.draw(), "a ‹ba›⏎ba b")
  assert_true(find.replace_current())
  assert_eq(editor.draw(), "a xyz⏎‹ba› b")
  assert_eq(
    @richdoc.write_markdown(editor.doc.document().to_slice()),
    "a **xyz**\n\nba b\n",
  )
  assert_true(editor.undo())
  // What is put in is not a match for the next one.
  assert_true(find.replacement.set_text("baba"))
  editor.pick((0, 2), (0, 4))
  assert_true(find.replace_current())
  assert_eq(editor.draw(), "a baba⏎‹ba› b")
  assert_true(editor.undo())
  editor.pick((1, 4), (1, 4))
  assert_true(find.replace_all())
  assert_eq(editor.draw(), "a baba⏎baba b|")
  assert_true(editor.undo())
  assert_eq(editor.draw(), "a ba⏎ba b|")
  assert_false(editor.can_undo())
  assert_true(editor.redo())
  assert_eq(find.match_count(), 4)
}

///|
test "nothing is found or replaced while text composes, nor replaced where it is locked" {
  let page = RichPage("ab ab", read_only=true)
  let editor = page.editor
  let find = RichFind::new(editor, page.driver.root_scope())
  assert_true(find.query.set_text("ab"))
  assert_true(find.find_next())
  assert_eq(editor.draw(), "‹ab› ab")
  assert_false(find.replace_current() || find.replace_all())
  page.locked.set(false)
  page.click((0, 5))
  editor.host([SetMarkedText(-1, 0, 1, 0, "ㄴ", [])])
  assert_true(editor.doc.is_composing())
  assert_false(find.find_next() || find.find_previous() || find.replace_all())
  assert_false(find.replace_current())
}

///|
test "a peer that writes keeps the matches right and the current one selected" {
  let (editor, find) = found_in("ab\n\nab ab\n\ncd", "ab")
  assert_true(find.find_next() && find.find_next())
  let sent : Array[@richdoc.Edit] = []
  editor.on_edits(edits => sent.append(edits))
  editor.peer((1, 0), peer => peer.insert("ab ", at_ms=0UL))
  assert_eq(editor.draw(), "ab⏎ab ‹ab› ab⏎cd")
  assert_eq(find.match_count(), 4)
  editor.peer((0, 1), peer => peer.insert("x", at_ms=0UL))
  assert_eq(find.match_count(), 3)
  assert_true(find.replacement.set_text("-"))
  assert_true(find.replace_all())
  assert_eq(editor.draw(), "axb⏎- ‹-› -⏎cd")
  assert_eq(sent.length(), 3)
}

///|
test "after any change the matches are those of a new search" {
  let mut seen = 0
  for seed in 0UL..<60UL {
    let rand = @random.Rand::pcg(seed, 7UL)
    let (editor, find) = found_in("tax\n\n\{grid_text(3, 2)}\n\ntt", "[tx]")
    let peer = @richdoc.Editor::new(editor.doc.document(), site=2U)
    editor.on_edits(edits => peer.apply_remote(edits) |> ignore)
    find.find_options(regex=true)
    assert_true(find.replacement.set_text("tx."))
    for turn in 0..<25 {
      match rand.int(limit=8) {
        0 | 1 =>
          if any_change(peer, rand) is Some(update) {
            editor.apply_remote(update.edits) |> ignore
          }
        2 => {
          let was = editor.doc.document()
          if find.match_count() < 100 && find.replace_all() {
            assert_true(editor.undo())
            assert_true(editor.doc.document() == was)
          }
        }
        _ => editor.change(doc => any_change(doc, rand)) |> ignore
      }
      assert_true(editor.doc.document() == peer.document())
      let now = (find.match_count(), find.cost)
      let hits = Map([])
      for id, found in find.found {
        hits[id] = found.0.map(hit => (hit.start, hit.end))
      }
      find.start()
      assert_eq(now, (find.count, find.cost), msg="seed \{seed} turn \{turn}")
      assert_eq(hits.length(), find.found.length())
      for id, found in find.found {
        assert_eq(hits.get(id), Some(found.0.map(hit => (hit.start, hit.end))))
      }
      seen += now.0
    }
  }
  assert_true(seen > 5000)
}

///|
/// A page with the bar below the editor.
fn find_page(markdown : String) -> (RichPage, RichFind) raise {
  let page = RichPage(markdown)
  let { editor, driver, around, .. } = page
  let scope = driver.root_scope()
  let find = RichFind::new(editor, scope)
  Ui::new(driver, scope).rich_find(scope, around, 30UL, find)
  page.frame()
  (page, find)
}

///|
fn RichPage::push(self : RichPage, ev : @signal.KeyInput) -> Unit raise {
  self.driver.push_key(ev) |> ignore
  self.frame()
}

///|
test "the keys work as a host sends them, with a selector and without" {
  for plain in [true, false] {
    let (page, find) = find_page("two\n\none two")
    let { editor, driver, field, .. } = page
    let has_focus = () => driver.scene().focused_id() == field.id()
    page.click((0, 0))
    page.host_key(70U, driver.primary_mod(), chars="f")
    assert_true(find.is_open() && find.query.set_text("two"))
    page.press(@engine.vk_return, @engine.sel_insert_newline, plain)
    assert_eq(editor.draw(), "‹two›⏎one two")
    assert_false(has_focus())
    page.press(@engine.vk_escape, @engine.sel_cancel_operation, plain)
    assert_true(has_focus() && !find.is_open())
    assert_eq(editor.draw(), "‹two›⏎one two")
    // Escape in the document closes it too, but not while text composes there.
    find.open()
    page.frame()
    page.click((1, 1))
    assert_true(has_focus() && find.is_open())
    editor.host([SetMarkedText(-1, 0, 1, 0, "ㄴ", [])])
    page.press(@engine.vk_escape, @engine.sel_cancel_operation, plain)
    assert_true(find.is_open())
    editor.host([InsertText(-1, 0, "ㄴ")])
    page.press(@engine.vk_escape, @engine.sel_cancel_operation, plain)
    assert_true(has_focus() && !find.is_open())
    assert_eq(editor.draw(), "two⏎oㄴ|ne two")
    // Nor is a match selected while a field of the bar composes.
    find.open()
    page.frame()
    assert_true(driver.push_ime_marked("x", session=driver.ime_session()))
    assert_true(find.query.is_composing())
    assert_false(find.find_next() || find.find_previous())
  }
}

///|
test "the keys of the bar leave the focus in it, and Escape gives it back" {
  let (page, find) = find_page("two\n\none two")
  let { editor, driver, .. } = page
  let has_focus = () => driver.scene().focused_id() == page.field.id()
  let open = @signal.KeyInput::chord(driver.primary_mod(), 'f')
  page.click((0, 0))
  page.push(open)
  assert_true(find.is_open() && !has_focus())
  assert_eq(find.query.text(), "")
  page.push(@signal.KeyInput::text("two"))
  assert_eq(find.query.text(), "two")
  // Typing in the bar moves nothing in the document.
  assert_eq(editor.draw(), "|two⏎one two")
  for
    want in [
      "‹two›⏎one two", "two⏎one ‹two›", "‹two›⏎one two",
    ] {
    page.push(@signal.KeyInput::key(@engine.vk_return))
    assert_eq(editor.draw(), want)
    assert_true(find.is_open() && !has_focus())
  }
  // From the editor the same key goes to the bar that shows already.
  page.click((1, 1))
  assert_true(has_focus())
  page.push(open)
  assert_false(has_focus())
  page.push(open)
  assert_true(find.is_open() && !has_focus())
  page.push(@signal.KeyInput::key(@engine.vk_return))
  assert_eq(editor.draw(), "two⏎one ‹two›")
  page.push(@signal.KeyInput::key(@engine.vk_escape))
  assert_true(!find.is_open() && has_focus())
  assert_eq(editor.draw(), "two⏎one ‹two›")
  page.type_text("x")
  assert_eq(editor.draw(), "two⏎one x|")
}

///|
test "matches are marked while the bar shows, the current one more" {
  let (page, find) = find_page("a **b**a c\n\nba")
  let color = Palette::light().warning
  let marks = () => {
    let of = (alpha : Float) => {
      let color = color.with_opacity(alpha)
      page.quads().filter(quad => quad.fill == color).length()
    }
    (of(0.32), of(0.68))
  }
  assert_true(find.query.set_text("ba"))
  assert_eq(marks(), (0, 0))
  let document = page.editor.doc.document()
  find.open()
  page.frame()
  assert_eq(marks(), (2, 0))
  assert_true(find.find_next())
  page.frame()
  assert_eq(marks(), (1, 1))
  page.editor.peer((0, 0), peer => peer.insert("ba ", at_ms=0UL))
  page.frame()
  assert_eq(marks(), (2, 1))
  assert_true(
    page.editor.undo() == false && document != page.editor.doc.document(),
  )
  find.close()
  page.frame()
  assert_eq(marks(), (0, 0))
}

///|
test "closed details open for the current match and for no other" {
  let (page, find) = find_page(details_text + "\n\nin")
  page.click((0, 1))
  page.arrow(1)
  assert_true(find.query.set_text("in"))
  find.open()
  page.frame()
  assert_eq(find.match_count(), 2)
  assert_eq(page.seen(), "ab ▸sum cd in")
  assert_true(find.find_previous())
  page.frame()
  assert_eq(page.seen(), "ab ▸sum cd in")
  assert_true(find.find_previous())
  page.frame()
  assert_eq(page.seen(), "ab ▾sum  in  ner cd in")
  assert_eq(page.editor.draw(), "ab⏎sum⏎‹in›⏎ner⏎cd⏎in")
  // Replacing all of them opens nothing.
  page.click((0, 1))
  page.arrow(1)
  assert_true(find.replacement.set_text("x"))
  assert_true(find.replace_all())
  page.frame()
  assert_eq(page.seen(), "ab ▸sum cd x")
}

///|
test "the current match comes into sight while the focus is in the bar" {
  let lines = Array::makei(200, i => "line \{i}\n\n").join("")
  let (page, find) = find_page(lines)
  find.open()
  page.frame()
  assert_true(find.query.set_text("line 150"))
  assert_true(find.find_next())
  page.frame()
  let (_, y) = page.point((150, 0))
  assert_true(y > 40.0 && y < 440.0)
  assert_true(page.driver.scene().focused_id() != page.field.id())
}

///|
test "an atom placeholder in the replacement cannot delete a match" {
  let (editor, find) = found_in("a a", "a")
  assert_true(find.find_next())
  assert_true(find.replacement.set_text("\u{FFFC}"))
  assert_false(find.replace_current())
  assert_false(find.replace_all())
  assert_eq(editor.draw(), "‹a› a")
}
