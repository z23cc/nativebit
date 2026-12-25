///|
/// The first of the editors that `table_pair` makes, after a check of all that has to hold.
fn Editor::check_table(self : Editor, expected : String) -> Unit raise {
  check_blocks(self.blocks)
  check_selection(self)
  assert_eq(self.draw(), "p\n\{expected}\nq")
}

///|
test "rows and columns come and go beside the selected cells" {
  let pair = table_pair("a:b:c/d:e:f/g:h:i")
  let run = (
    command : TableCommand,
    from : (Int32, Int32),
    to : (Int32, Int32),
    expected : String,
  ) => {
    pair.a.pick_cells(from, to)
    pair.run(true, Table(command))
    pair.a.check_table(expected)
    pair.undo()
    assert_eq(pair.b.lines(), "p\n(a:b:c/d:e:f/g:h:i)\nq")
  }
  let one = (1, 1)
  run(AddRow(after=true), one, one, "(a:b:c/d:|e:f/::/g:h:i)")
  run(AddRow(after=false), one, one, "(a:b:c/::/d:|e:f/g:h:i)")
  run(AddColumn(after=true), one, one, "(a:b::c/d:|e::f/g:h::i)")
  run(AddColumn(after=false), one, one, "(a::b:c/d::|e:f/g::h:i)")
  run(DeleteRows, one, one, "(a:b:c/g:|h:i)")
  run(DeleteColumns, one, one, "(a:c/d:|f/g:i)")
  // The caret goes to the last one that is left.
  run(DeleteRows, (2, 2), (1, 1), "(a:|b:c)")
  run(DeleteColumns, (2, 2), (1, 1), "(a/|d/g)")
  run(AddRow(after=true), (2, 2), (1, 1), "(a:b:c/d:›e:f/g:h:‹i/::)")
  run(AddRow(after=false), (2, 2), (1, 1), "(a:b:c/::/d:›e:f/g:h:‹i)")
  run(AddColumn(after=true), (2, 2), (1, 1), "(a:b:c:/d:›e:f:/g:h:‹i:)")
  // With the last row or column the table goes.
  for
    one in (
      [(DeleteRows, (0, 1), (2, 1)), (DeleteColumns, (1, 2), (1, 0))] :
      Array[(TableCommand, (Int32, Int32), (Int32, Int32))]) {
    pair.a.pick_cells(one.1, one.2)
    pair.run(true, Table(one.0))
    assert_eq(pair.a.draw(), "p|\nq")
    pair.undo()
    assert_eq(pair.b.lines(), "p\n(a:b:c/d:e:f/g:h:i)\nq")
  }
  // So it does when all of its cells are deleted, and in the end a paragraph is left.
  pair.a.pick_cells((0, 0), (2, 2))
  let editor = Editor::new({ blocks: [pair.a.blocks.list[1]], })
  editor.pick_cells((0, 0), (2, 2))
  assert_true(editor.now(Backspace))
  assert_eq(editor.draw(), "|")
  ignore(editor.undo())
  assert_eq(editor.lines(), "(a:b:c/d:e:f/g:h:i)")
  editor.insert("x", at_ms=0UL) |> ignore
  assert_eq(editor.draw(), "(x|::/::/::)")
}

///|
test "the header, the columns and their widths" {
  let editor = table_pair("a:b:c/d:e:f").a
  let ids = editor.table().column_ids()
  let columns = () => {
    editor.table().columns.iter().map(one => (one.align, one.width)).collect()
  }
  editor.pick_cells((1, 2), (0, 1))
  assert_true(editor.now(Table(ToggleHeader)))
  assert_true(!editor.table().header)
  assert_true(editor.now(Table(SetAlign(Some(Right)))))
  assert_true(!editor.now(Table(SetAlign(Some(Right)))))
  // Dragging a border works without a selection in the table.
  let place : Pos = { text: 1UL, offset: 0, }
  editor.select(place, place)
  assert_true(editor.now(Table(SetWidth(2UL, ids[1], Some(120)))))
  assert_eq(columns(), [
    (None, None),
    (Some(Align::Right), Some(120)),
    (Some(Right), None),
  ])
  let was = state_of(editor)
  for
    command in (
      [
        SetWidth(2UL, 99UL, Some(1)),
        SetWidth(1UL, ids[1], Some(1)),
        SetWidth(99UL, ids[1], None),
        AddRow(after=true),
        DeleteColumns,
        ToggleHeader,
        NextCell,
      ] : Array[TableCommand]) {
    assert_true(!editor.now(Table(command)) && !editor.can(Table(command)))
  }
  assert_eq(state_of(editor), was)
  // Nothing that is no width gets in.
  assert_true(editor.now(Table(SetWidth(2UL, ids[1], Some(-7)))))
  assert_eq(columns()[1].1, None)
}

///|
test "from cell to cell" {
  let editor = table_pair("a:bc/:d").a
  let go = (command : TableCommand, expected : String) => {
    assert_true(editor.can(Table(command)))
    assert_true(editor.now(Table(command)))
    editor.check_table(expected)
  }
  editor.go_to(0, 0)
  assert_true(!editor.can(Table(PreviousCell)))
  go(NextCell, "(a:‹bc›/:d)")
  go(NextCell, "(a:bc/|:d)")
  go(NextCell, "(a:bc/:‹d›)")
  assert_true(!editor.can_undo())
  // Under the lock too, but there it adds no row.
  editor.lock(true)
  assert_true(!editor.can(Table(NextCell)) && !editor.now(Table(NextCell)))
  go(PreviousCell, "(a:bc/|:d)")
  go(NextCell, "(a:bc/:‹d›)")
  editor.lock(false)
  go(NextCell, "(a:bc/:d/|:)")
  ignore(editor.undo())
  editor.check_table("(a:bc/:‹d›)")
  // From a rectangle it goes on behind it or before it.
  editor.pick_cells((1, 1), (0, 1))
  go(PreviousCell, "(‹a›:bc/:d)")
}

///|
test "a table that is as large as it can be does not grow" {
  let size = (high : Int32, wide : Int32) => {
    let table = Table::new(Array::make(high, Array::make(wide, no_inlines)))
    let editor = Editor::new(Document::new([Block::new(Table(table))]))
    editor.go_to(high - 1, wide - 1)
    let can = (command : TableCommand) => editor.can(Table(command))
    (can(AddRow(after=true)), can(AddColumn(after=false)), can(NextCell))
  }
  assert_eq(size(2, 64), (true, false, true))
  assert_eq(size(312, 64), (false, false, false))
  assert_eq(size(20000, 1), (false, false, false))
  assert_eq(size(10000, 1), (true, true, true))
  // A paste is all of it or nothing.
  let editor = table_pair("a:b/c:d").a
  let wide = Table::new([Array::make(64, no_inlines)])
  let high = Table::new(Array::make(10000, [no_inlines, no_inlines]))
  editor.go_to(0, 1)
  for table in [wide, high] {
    let slice = { ..no_slice, blocks: [Block::new(Table(table))], }
    assert_eq(editor.can(Paste(slice)), false)
    assert_eq(editor.now(Paste(slice)), false)
  }
  editor.go_to(0, 0)
  assert_true(
    editor.can(Paste({ ..no_slice, blocks: [Block::new(Table(wide))], })),
  )
}

///|
test "styles and links are of the selected cells" {
  let editor = table_pair("a:b/c:/:d").a
  let bold = () => {
    editor.table().rows
    .iter()
    .map(row => {
      row.texts
      .iter()
      .map(text => {
        if text.style_at(0) is Some({ bold: true, .. }) {
          "B"
        } else {
          "."
        }
      })
      .join("")
    })
    .join("/")
  }
  editor.pick_cells((1, 1), (0, 0))
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(bold(), "BB/B./..")
  assert_eq(editor.draw(), "p\n(›a:b/c:‹/:d)\nq")
  // All of the text has it now, whatever cell is empty.
  assert_true(editor.style().bold)
  editor.pick_cells((1, 1), (2, 0))
  assert_true(!editor.style().bold)
  editor.pick_cells((1, 1), (0, 0))
  let link = Link::new("https://a.b")
  assert_true(editor.now(SetLink(link)))
  assert_eq(editor.style().link, link)
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(bold(), "../../..")
  ignore(editor.undo())
  // With all of the document it is all of the table.
  assert_true(editor.now(SelectAll))
  assert_true(!editor.style().bold)
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(bold(), "BB/B./.B")
  assert_true(editor.style().bold)
}

///|
test "a table goes into the cells from the caret on" {
  let paste = (at : (Int32, Int32), text : String) => {
    let pair = table_pair("a:b/c:d")
    pair.a.go_to(at.0, at.1)
    let table = { ..table_of(text), header: false, }
    let blocks : ReadOnlyArray[Block] = [Block::new(Table(table))]
    pair.run(true, Paste({ ..no_slice, blocks, }))
    check_blocks(pair.a.blocks)
    let drawn = pair.a.draw()
    pair.undo()
    assert_eq(pair.b.lines(), "p\n(a:b/c:d)\nq")
    drawn[3:drawn.length() - 3].to_owned()
  }
  assert_eq(paste((0, 0), "1:2"), "1:2|/c:d")
  assert_eq(paste((1, 1), "1:2:3/4:5:6"), "a:b::/c:1:2:3/:4:5:6|")
  assert_eq(paste((0, 1), "1/2/3"), "a:1/c:2/:3|")
  // What a spreadsheet copies of one cell is its text.
  assert_eq(paste((0, 1), "1"), "a:b1|/c:d")
  // A rectangle that was copied, over another one.
  let pair = table_pair("a:b:c/d:e:f")
  pair.a.pick_cells((0, 0), (1, 1))
  let slice = pair.a.copy()
  pair.a.pick_cells((1, 2), (0, 1))
  pair.run(true, Paste(slice))
  assert_eq(pair.b.lines(), "p\n(a:a:b/d:d:e)\nq")
  // Text in place of one.
  pair.a.pick_cells((0, 0), (1, 1))
  pair.run(
    true,
    Paste({ ..no_slice, blocks: [paragraph(8UL, "x"), paragraph(9UL, "y")], }),
  )
  assert_eq(pair.a.draw(), "p\n(x\ny|::b/::e)\nq")
  // Outside of it a rectangle is a table of its own.
  pair.a.pick((2, 1), (2, 1))
  pair.run(true, Paste(slice))
  assert_eq(pair.b.lines(), "p\n(x\ny::b/::e)\nq\n(a:b/d:e)")
}

///|
test "a new table has the caret in its first cell" {
  let editor = played("ab")
  assert_true(editor.now(InsertBlock(Table(table_of(":/:")))))
  assert_eq(editor.draw(), "ab\n(|:/:)")
  editor.play("x")
  assert_true(editor.now(Table(NextCell)))
  editor.play("y")
  assert_eq(editor.draw(), "ab\n(x:y|/:)")
}

///|
test "full width paste shares every immutable row of texts" {
  let pair = table_pair("a:b/c:d")
  pair.a.go_to(0, 0)
  let table = table_of("w:x/y:z")
  let blocks : ReadOnlyArray[Block] = [Block::new(Table(table))]
  pair.run(true, Paste({ ..no_slice, blocks, }))
  let now = pair.a.table()
  for i, row in table.rows {
    assert_true(physical_equal(now.rows[i].texts, row.texts))
  }
  pair.undo()
  assert_eq(pair.a.lines(), "p\n(a:b/c:d)\nq")
}
