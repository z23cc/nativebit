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
