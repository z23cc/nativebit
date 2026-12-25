///|
/// Selects from the start of one cell of the first table to the start of another one.
fn Editor::pick_cells(
  self : Editor,
  from : (Int32, Int32),
  to : (Int32, Int32),
) -> Unit {
  let table = self.table()
  self.select({ text: table.cell(from.0, from.1), offset: 0, }, {
    text: table.cell(to.0, to.1),
    offset: 0,
  })
}

///|
/// The table with its rows from the last to the first.
fn flipped(table : Table) -> Table {
  let rows = table.rows.iter().collect()
  rows.rev_in_place()
  Table::of(table.columns.iter().collect(), rows, table.header)
}

///|
test "text typed for a rectangle is of the one who typed it" {
  let pair = table_pair(":d")
  pair.type_in(true, 0, 0, "1")
  pair.b.pick_cells((0, 0), (0, 1))
  pair.typed(false, "100")
  pair.undo()
  pair.check("100:")
  // The text of an input method that begins as the text over it.
  let pair = table_pair(":d")
  pair.a.go_to(0, 0)
  ignore(pair.go(true, editor => editor.compose("n", caret=(1, 1), at_ms=0UL)))
  pair.b.pick_cells((0, 0), (0, 1))
  pair.typed(false, "new")
  ignore(pair.go(true, editor => editor.cancel()))
  pair.check("new:")
}

///|
test "two rectangles that come at once are as they are one by one" {
  for composes in [false, true] {
    for at_once in [true, false] {
      let pair = table_pair(":d/e:")
      pair.a.go_to(0, 0)
      if composes {
        let compose = (editor : Editor) => {
          editor.compose("ni", caret=(2, 2), at_ms=0UL)
        }
        ignore(pair.go(true, compose))
      } else {
        pair.typed(true, "ni")
      }
      let edits = []
      for text in ["", "ni"] {
        pair.b.pick_cells((0, 0), (0, 1))
        guard pair.b.insert(text, at_ms=0UL) is Some(update) else {
          fail("not made")
        }
        if at_once {
          edits.append(update.edits)
        } else {
          assert_true(pair.a.apply_remote(update.edits) is Some(_))
        }
      }
      if at_once {
        assert_true(pair.a.apply_remote(edits) is Some(_))
      }
      assert_true(!pair.a.can_undo() && !pair.a.is_composing())
      pair.check("ni:/e:")
    }
  }
}

///|
test "what a peer wrote in a cell stays its own when that is cleared again" {
  let pair = table_pair("abc:d/e:")
  pair.a.pick_cells((0, 0), (0, 1))
  pair.run(true, Delete)
  pair.undo()
  let at : Pos = { text: pair.b.table().cell(0, 0), offset: 1, }
  pair.b.select(at, at)
  pair.typed(false, "X")
  ignore(pair.go(true, editor => editor.redo()))
  pair.check("X:/e:")
  assert_true(pair.b.can_undo())
  ignore(pair.go(false, editor => editor.undo()))
  pair.check(":/e:")
  pair.undo()
  pair.check("abc:d/e:")
}

///|
test "a rectangle is an edit for each cell that changes" {
  let pair = table_pair("a::c/d:e:")
  pair.a.pick_cells((0, 0), (1, 1))
  let clear = pair.a.run(Delete, at_ms=0UL)
  assert_true(clear is Some({ edits: [_, _, _], .. }))
  assert_eq(pair.a.lines(), "p\n(::c/::)\nq")
  // Nothing is left to do there, and it is one step of the history.
  assert_true(!pair.a.can(Delete) || pair.a.run(Delete, at_ms=0UL) is Some(_))
  ignore(pair.a.undo())
  assert_eq(pair.a.draw(), "p\n(‹a::c/d:›e:)\nq")
}

///|
test "the size that a table comes to counts, and not one on the way to it" {
  let long = Table::new(Array::make(10001, [no_inlines]))
  let pair = table_pair("left:right")
  pair.run(true, SetBody(2UL, Table(long)))
  pair.b.go_to(0, 0)
  pair.run(false, ToggleQuote)
  for _ in 0..<2 {
    pair.undo()
    assert_eq(pair.a.lines(), "p\n> (left:right)\nq")
    ignore(pair.go(true, editor => editor.redo()))
  }
  // Late, over a text in the row that stays.
  let document = Document::new([Block::new(Table(long), id=2UL)])
  let pair : Pair = {
    a: Editor::new(document, site=1U),
    b: Editor::new(document, site=2U),
  }
  let update = pair.a.alter(table => {
    Table::of(table.columns.iter().collect(), [table.rows[0]], table.header)
    .with_column(1)
    .with_text(0, 1, Inlines::new("X"))
  })
  pair.b.go_to(0, 0)
  ignore(pair.b.insert("Y", at_ms=0UL))
  guard update is Some({ edits, .. }) else { fail("not made") }
  assert_true(pair.b.apply_remote(read_edits(write_edits(edits))) is Some(_))
  assert_eq(pair.b.lines(), "(Y:X)")
}

///|
test "the order of rows is of the one who changed it" {
  let late = (f : (Table) -> Table, g : (Table) -> Table) => {
    let pair = table_pair("a/b/c")
    guard pair.a.alter(f) is Some({ edits, .. }) else { fail("not made") }
    ignore(pair.b.alter(g))
    ignore(pair.b.apply_remote(read_edits(write_edits(edits))))
    pair.b.lines().replace_all(old="\n", new=" ")
  }
  let x = Inlines::new("X")
  let turned = (table : Table) => {
    let rows = table.rows.iter().collect()
    rows.push(rows.remove(0))
    Table::of(table.columns.iter().collect(), rows, table.header)
  }
  // Only the one, only the other, and both: then the peer has it, as with all that both change.
  assert_eq(late(flipped, table => table.with_text(0, 0, x)), "p (c/b/X) q")
  assert_eq(late(table => table.with_text(0, 0, x), flipped), "p (c/b/X) q")
  assert_eq(late(flipped, turned), "p (b/c/a) q")
  // New rows of the other come behind the row that they were put behind.
  assert_eq(
    late(flipped, table => table.with_row(1, text="n")),
    "p (c/b/a/n) q",
  )
  assert_eq(
    late(table => table.with_row(1, text="n"), flipped),
    "p (c/b/a/n) q",
  )
  // And in the history.
  let pair = table_pair("a/b")
  pair.alter(true, flipped)
  pair.b.go_to(1, 0)
  pair.run(false, ToggleQuote)
  assert_eq(pair.a.lines(), "p\n> (b/a)\nq")
  pair.undo()
  assert_eq(pair.a.lines(), "p\n> (a/b)\nq")
}

///|
test "a late edit of cells does what is left of it" {
  // `act` in the document of before, after what the peer did.
  let late = (
    act : (Editor) -> Update?,
    peer : (Pair) -> Unit raise,
    expected : String,
  ) => {
    let pair = table_pair("abc:d/e:f")
    guard act(Editor::new(pair.a.document(), site=9U)) is Some(update) else {
      fail("not made")
    }
    peer(pair)
    let edits = read_edits(write_edits(update.edits))
    let got = pair.a.apply_remote(edits) is Some(_)
    assert_eq(pair.b.apply_remote(edits) is Some(_), got)
    pair.check(expected)
    got
  }
  let clears = (editor : Editor) => {
    editor.pick_cells((0, 0), (0, 1))
    editor.run(Delete, at_ms=0UL)
  }
  let types = (at : Int32, text : String) => {
    (pair : Pair) => {
      let pos : Pos = { text: pair.b.table().cell(0, 0), offset: at, }
      pair.b.select(pos, pos)
      pair.typed(false, text)
    }
  }
  let without = (k : Int32) => {
    (pair : Pair) => pair.alter(false, table => table.without_column(k))
  }
  assert_true(late(clears, without(0), "/f"))
  assert_true(late(clears, types(0, "Y"), "Y:/e:f"))
  assert_true(late(clears, types(3, "Y"), "Y:/e:f"))
  // Typing, a style and a paste meet the same.
  let typed = (editor : Editor) => {
    let pos : Pos = { text: editor.table().cell(0, 0), offset: 2, }
    editor.select(pos, pos)
    editor.insert("X", at_ms=0UL)
  }
  assert_true(late(typed, types(0, "Y"), "YabXc:d/e:f"))
  assert_true(!late(typed, without(0), "d/f"))
  let bold = (editor : Editor) => {
    editor.pick_cells((0, 0), (0, 1))
    editor.run(Toggle(Bold), at_ms=0UL)
  }
  assert_true(late(bold, types(0, "Y"), "Yabc:d/e:f"))
  // Both keep their part, the style too.
  let pair = table_pair("abc:d/e:f")
  guard bold(Editor::new(pair.a.document(), site=9U)) is Some({ edits, .. }) else {
    fail("not made")
  }
  types(0, "Y")(pair)
  assert_true(pair.a.apply_remote(edits) is Some(_))
  let texts = pair.a.table().rows[0].texts
  assert_eq(
    [texts[0].style_at(0), texts[0].style_at(1), texts[1].style_at(0)].map(style => {
      style.map(style => style.bold)
    }),
    [Some(false), Some(true), Some(true)],
  )
  let pastes = (editor : Editor) => {
    editor.go_to(1, 1)
    let table = { ..table_of("1:2/3:4"), header: false, }
    let blocks : ReadOnlyArray[Block] = [Block::new(Table(table))]
    editor.run(Paste({ ..no_slice, blocks, }), at_ms=0UL)
  }
  assert_true(
    late(
      pastes,
      pair => pair.alter(false, table => table.without_row(1)),
      "abc:d:/:3:4",
    ),
  )
  assert_true(late(pastes, without(0), "d:/1:2/3:4"))
  // An edit that does not fit the cell that it names is refused.
  let editor = table_pair("abc:d/e:f").a
  guard clears(editor) is Some({ edits: [edit, ..], .. }) else {
    fail("not made")
  }
  let other = table_pair("abc:d/e:f").b
  let to = { text: other.table().cell(0, 0), offset: 9, }
  for
    edit in [
      { ..edit, cell: Some(Inlines::new("abd")), },
      { ..edit, to: At(to), },
      { ..edit, from: At(to), },
      { ..edit, to: End, },
      { ..edit, from: At({ text: 1UL, offset: 0, }), },
    ] {
    assert_true(other.apply_remote([edit]) is None)
  }
}

///|
/// Late edits of rectangles against tables that two others changed. How many were made, and how many
/// cells of theirs stood where nobody else had been.
fn late_cells(seed : UInt64) -> (Int32, Int32) raise {
  let dice = Dice(seed)
  let table = Block::new(Table(dice.table()), id=2UL)
  let document = Document::new([paragraph(1UL, "p"), table, paragraph(3UL, "q")])
  let pair : Pair = {
    a: Editor::new(document, site=1U),
    b: Editor::new(document, site=2U),
  }
  let text = () => Inlines::new(dice.word())
  let mut made = 0
  let mut alone = 0
  for round in 0..<6 {
    let late = Editor::new(
      pair.a.document(),
      site=9U + round.reinterpret_as_uint(),
    )
    guard late.blocks.second() is Some(was) else { break }
    let cell = () => {
      (dice.below(was.rows.length()), dice.below(was.columns.length()))
    }
    late.pick_cells(cell(), cell())
    let update = match dice.below(5) {
      4 => {
        // A late edit of the paragraphs would refuse all of it.
        let places = random_words(dice, late).filter(place => {
          late.cell(place.0.text) is Some(_)
        })
        late.replace_each(places, at_ms=0UL)
      }
      0 => late.run(Delete, at_ms=0UL)
      1 => late.insert(dice.word(), at_ms=0UL)
      2 => late.run(Toggle(Bold), at_ms=0UL)
      _ => {
        let blocks : ReadOnlyArray[Block] = [Block::new(Table(dice.table()))]
        late.run(Paste({ ..no_slice, blocks, }), at_ms=0UL)
      }
    }
    for _ in 0..<(1 + dice.below(3)) {
      clock.val += 1000UL
      let at_ms = clock.val
      ignore(
        pair.go(dice.below(2) == 0, editor => {
          let now = editor.table()
          match dice.below(7) {
            6 => editor.replace_each(random_words(dice, editor), at_ms~)
            0 | 1 => {
              editor.go_to(
                dice.below(now.rows.length()),
                dice.below(now.columns.length()),
              )
              editor.insert(dice.word(), at_ms~)
            }
            2 => editor.undo()
            _ =>
              editor.run(SetBody(2UL, Table(dice.changed(now, text))), at_ms~)
          }
        }),
      )
    }
    guard update is Some({ edits, .. }) && late.blocks.second() is Some(mine) else {
      continue
    }
    guard pair.a.blocks.second() is Some(now) else { break }
    let edits = read_edits(write_edits(edits))
    let got = pair.a.apply_remote(edits) is Some(_)
    assert_eq(pair.b.apply_remote(edits) is Some(_), got)
    assert_eq(pair.a.document(), pair.b.document())
    for one in [pair.a, pair.b] {
      check_blocks(one.blocks)
      check_selection(one)
      check_history(one)
    }
    guard pair.a.blocks.second() is Some(after) else { fail("no table") }
    made += if got { 1 } else { 0 }
    // The rows and the columns are those of one edit of the whole table.
    let whole = Table::merged(was, mine, now)
    assert_eq(after.names(), whole.names())
    let (was, mine, now) = (Lines(was), Lines(mine), Lines(now))
    for row in after.rows {
      for k, column in after.columns {
        let of = (lines : Lines) => {
          lines.text(row.id, column.id).unwrap_or(no_inlines)
        }
        if of(now) == of(was) {
          if row.texts[k] != of(mine) {
            fail("seed \{seed}: \{write_edits(edits)}")
          }
          alone += if of(mine) == of(was) { 0 } else { 1 }
        } else if !edits
          .iter()
          .any(edit => {
            edit.from is At(pos) && pos.text == cell_name(row.id, column.id)
          }) {
          assert_eq(row.texts[k], of(now))
        }
      }
    }
  }
  (made, alone)
}

///|
test "late edits of cells leave what they do not touch and lose nothing else" {
  let mut all = (0, 0)
  for seed in 0..<150 {
    let one = late_cells(seed.to_uint64() + 50000UL)
    all = (all.0 + one.0, all.1 + one.1)
  }
  assert_true(all.0 > 300 && all.1 > 400)
}

///|
test "two who change other words of one cell at once keep what both did" {
  let html = "<table><tr><td><b>cat</b> dog <i>cat</i> dog</td><td>x</td></tr></table>"
  // Another one that stands in the cell for each `@` has a name.
  let cell = (editor : Editor) => editor.table().cell(0, 0)
  let words = (editor : Editor, word : String, new : String) => {
    let text = cell(editor)
    let was = editor.text(text).unwrap().text()
    let places : Array[(Pos, Pos, String)] = []
    let mut at = 0
    while was[at:].find(word) is Some(i) {
      at += i + word.length()
      places.push(
        ({ text, offset: at - word.length(), }, { text, offset: at, }, new),
      )
    }
    editor.replace_each(places, at_ms=0UL)
  }
  // Both ways round, with an atom between the words, and with more words than are compared.
  let long = " cat".repeat(200)
  for
    case in [
      ("", "fox hen fox hen", true),
      ("@", "fox\u{FFFC} hen fox hen", true),
      (long, "fox\{" fox".repeat(200)} hen fox hen", false),
    ] {
    let (more, expected, is_kept) = case
    let start = Editor::new(read_html(html).document)
    let at : Pos = { text: cell(start), offset: 3, }
    start.select(at, at)
    if more == "@" {
      let amy : Atom = Mention({ kind: "user", id: "1", label: "Amy", })
      assert_true(start.now(InsertAtom(amy)))
    } else {
      ignore(start.insert(more, at_ms=0UL))
    }
    for cats_first in [true, false] {
      let document = start.document()
      let pair = {
        a: Editor::new(document, site=1U),
        b: Editor::new(document, site=2U),
      }
      let cats = words(pair.a, "cat", "fox").unwrap().edits
      let dogs = words(pair.b, "dog", "hen").unwrap().edits
      let other = Editor::new(document, site=3U)
      let (batches, same) = if cats_first {
        ([cats, dogs], pair.a)
      } else {
        ([dogs, cats], pair.b)
      }
      for edits in batches {
        assert_true(other.apply_remote(edits) is Some(_))
      }
      assert_true(pair.a.apply_remote(dogs) is Some(_))
      assert_true(pair.b.apply_remote(cats) is Some(_))
      let texts = [other, pair.a, pair.b].map(editor => {
        editor.text(cell(editor)).unwrap()
      })
      if is_kept {
        assert_eq(texts.map(text => text.text()), Array::make(3, expected))
        assert_true(texts[0].style_at(0).unwrap().bold)
      }
      // Those who get all in one order come to the same in any case.
      assert_eq(other.document(), same.document())
    }
  }
}

///|
test "a step for a cell says what became of its words and leads to the new text" {
  let dice = Dice(5UL)
  let plain = (ops : Array[Op], of : (Op) -> Piece?) => {
    Inlines::concat(
      ops.filter_map(op => {
        of(op).map(piece => {
          match piece {
            Text(text) => text
            Mark(_) => abort("a mark in a cell")
          }
        })
      }),
    )
  }
  for _ in 0..<2000 {
    let parts = Array::makei(dice.below(5), _ => dice.inlines())
    let was = Inlines::concat(parts)
    let now = Inlines::concat(
      parts.map(part => {
        match dice.below(4) {
          0 => dice.inlines()
          1 => part.restyled(0, part.length(), _ => dice.style())
          _ => part
        }
      }),
    )
    let ops = text_step(1UL, was, now).delta.unwrap().ops
    assert_eq(plain(ops, op => op.before()), was)
    assert_eq(plain(ops, op => op.after()), now)
  }
  // Another style is no other text.
  let bold = Inlines::new("b", style={ ..plain_style, bold: true, })
  let was = Inlines::concat([Inlines::new("a b c b "), bold, Inlines::new(" x")])
  let step = text_step(1UL, was, Inlines::new("a z c b b y"))
  let kinds = step.delta.unwrap().ops.map(op => {
    match op {
      Keep(_) => "keep"
      Change(_, _) => "change"
      Del(_) => "del"
      Ins(_) => "ins"
    }
  })
  assert_eq(kinds.filter(kind => kind == "change").length(), 1)
  assert_eq(kinds.filter(kind => kind == "del").length(), 2)
}

///|
test "the texts of a paste are of who pasted them, also in new cells" {
  let pair = table_pair("a")
  pair.a.pick_cells((0, 0), (0, 0))
  let table = { ..table_of("A:B/C:D"), header: false, }
  let blocks : ReadOnlyArray[Block] = [Block::new(Table(table))]
  pair.run(true, Paste({ ..no_slice, blocks, }))
  pair.check("A:B/C:D")
  let at : Pos = { text: pair.b.table().cell(1, 1), offset: 1, }
  pair.b.select(at, at)
  pair.typed(false, "X")
  pair.undo()
  pair.check("a:/:X")
  ignore(pair.go(false, editor => editor.undo()))
  pair.check("a:/:")
}

///|
test "a command with a range in a cell takes out that text only" {
  for from in [1, 2] {
    let editor = table_pair("keep/q").a
    let text = editor.table().cell(0, 0)
    let range : (Pos, Pos) = ({ text, offset: from, }, { text, offset: 2, })
    let left = if from == 1 { "k|ep" } else { "ke|ep" }
    for
      one in [
        (ToggleQuote, "> "),
        (ToggleList(Bullet), "- "),
        (SetBody(1UL, Divider), ""),
      ] {
      let (command, mark) : (Command, String) = one
      assert_true(editor.run(command, range~, at_ms=0UL) is Some(_))
      let drawn = editor.draw()
      assert_true(drawn.contains("\n\{mark}(\{left}/q)\n"))
      ignore(editor.undo())
      assert_eq(editor.lines(), "p\n(keep/q)\nq")
    }
  }
}

///|
test "a range of a host that leaves its cell is refused" {
  let editor = table_pair("keep:b/c:d").a
  let cell = (row : Int32, column : Int32, offset : Int32) => {
    ({ text: editor.table().cell(row, column), offset, } : Pos)
  }
  let before : Pos = { text: 1UL, offset: 1, }
  let after : Pos = { text: 3UL, offset: 0, }
  let was = state_of(editor)
  for
    range in [
      (cell(0, 0, 2), after),
      (after, cell(0, 0, 2)),
      (before, cell(0, 0, 2)),
      (cell(0, 0, 2), before),
      (cell(0, 0, 0), cell(1, 1, 1)),
    ] {
    assert_true(editor.insert("X", range~, at_ms=0UL) is None)
    assert_true(editor.replace([range], "X", at_ms=0UL) is None)
    assert_true(
      editor.replace([(before, before), range], "X", at_ms=0UL) is None,
    )
    assert_true(editor.replace([range], "X", compose=(1, 1), at_ms=0UL) is None)
    for command in ([ToggleQuote, Toggle(Bold), HardBreak] : Array[Command]) {
      assert_true(editor.run(command, range~, at_ms=0UL) is None)
    }
    assert_eq(state_of(editor), was)
  }
  // Around the table it takes that with it.
  assert_true(editor.insert("X", range=(before, after), at_ms=0UL) is Some(_))
  assert_eq(editor.lines(), "pXq")
}

///|
test "a rectangle is copied without the cells around it" {
  let editor = table_pair("a:b:c/d:e:f/g:h:i").a
  editor.pick_cells((2, 2), (1, 1))
  let slice = editor.copy()
  assert_eq(write_text(slice), "e\tf\nh\ti")
  for text in [write_html(slice), write_markdown(slice)] {
    assert_true(text.contains("e") && text.contains("i"))
    for c in ["a", "b", "c", "d", "g"] {
      assert_true(!text.contains(">\{c}<") && !text.contains("\{c}\t"))
    }
  }
  guard slice.blocks is [{ body: Table(table), .. }] else { fail("no table") }
  assert_true(!table.header)
  editor.pick_cells((0, 0), (1, 0))
  assert_true(
    editor.copy().blocks is [{ body: Table({ header: true, columns, .. }), .. }] &&
    columns.length() == 1,
  )
}

///|
test "can says what run does with a cell" {
  let slice = (blocks : ReadOnlyArray[Block]) => Paste({ ..no_slice, blocks, })
  let commands : Array[Command] = [
    Enter,
    HardBreak,
    Backspace,
    Delete,
    SelectAll,
    Toggle(Bold),
    SetColor(Some(Tone(Red))),
    SetHighlight(None),
    SetLink(None),
    SetLink(Link::new("https://a.b")),
    SetKind(Paragraph),
    SetKind(Heading(H2)),
    SetKind(Code("")),
    ToggleList(Task),
    ToggleQuote,
    SetChecked(2UL, 9UL, true),
    Indent,
    Outdent,
    MoveUp,
    MoveDown,
    MoveTo(2UL, End),
    InsertAtom(Mention({ kind: "u", id: "1", label: "@bo", })),
    InsertBlock(Divider),
    InsertBlock(Table(table_of("x:y"))),
    SetBody(2UL, Divider),
    Paste(Slice::text(Inlines::new("x"))),
    slice([paragraph(8UL, "x"), paragraph(9UL, "y")]),
    slice([Block::new(Table(table_of("x:y")))]),
    slice([Block::new(Divider)]),
    ..[
      TableCommand::AddRow(after=true),
      AddRow(after=false),
      AddColumn(after=true),
      AddColumn(after=false),
      DeleteRows,
      DeleteColumns,
      ToggleHeader,
      SetAlign(Some(Center)),
      SetAlign(None),
      SetWidth(2UL, 5UL, Some(90)),
      SetWidth(9UL, 5UL, Some(90)),
      NextCell,
      PreviousCell,
    ].map(command => Command::Table(command)),
  ]
  let editor = table_pair("abc:d/:e").a
  let pick = (from : (Int32, Int32, Int32), to : (Int32, Int32, Int32)) => {
    let table = editor.table()
    editor.select({ text: table.cell(from.0, from.1), offset: from.2, }, {
      text: table.cell(to.0, to.1),
      offset: to.2,
    })
  }
  for
    place in [
      ((0, 0, 1), (0, 0, 1)),
      ((0, 0, 0), (0, 0, 0)),
      ((1, 0, 0), (1, 0, 0)),
      ((0, 0, 1), (0, 0, 2)),
      ((0, 0, 0), (0, 0, 3)),
      ((0, 0, 1), (1, 0, 0)),
      ((0, 0, 0), (1, 1, 1)),
    ] {
    for command in commands {
      pick(place.0, place.1)
      let was = state_of(editor)
      let can = editor.can(command)
      assert_eq(state_of(editor), was)
      let did = editor.now(command)
      if can != did {
        fail("\{@debug.to_string(command)}: can is \{can}")
      }
      check_blocks(editor.blocks)
      while editor.can_undo() {
        ignore(editor.undo())
      }
      assert_eq(editor.lines(), "p\n(abc:d/:e)\nq")
    }
  }
}
