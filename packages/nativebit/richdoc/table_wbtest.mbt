///|
/// The table that `draw` shows as `(a:b/c:d)`, without ids.
fn table_of(text : String) -> Table {
  Table::new(
    text
    .split("/")
    .map(row => {
      row.split(":").map(text => Inlines::new(text.to_owned())).collect()
    })
    .collect(),
  )
}

///|
/// A paragraph "p", the table and a paragraph "q", for two who write. They have done nothing so far.
fn table_pair(text : String) -> Pair {
  let document = Document::new([
    paragraph(1UL, "p"),
    Block::new(Table(table_of(text)), id=2UL),
    paragraph(3UL, "q"),
  ])
  { a: Editor::new(document, site=1U), b: Editor::new(document, site=2U), }
}

///|
/// The first table of the document.
fn Editor::table(self : Editor) -> Table {
  for block in self.blocks.list {
    if block.body is Table(table) {
      return table
    }
  }
  abort("no table")
}

///|
/// The caret at the end of a cell of the first table.
fn Editor::go_to(self : Editor, row : Int32, column : Int32) -> Unit {
  let table = self.table()
  let pos : Pos = {
    text: table.cell(row, column),
    offset: table.rows[row].texts[column].length(),
  }
  self.select(pos, pos)
}

///|
fn Table::with_row(self : Table, at : Int32, text~ : String = "") -> Table {
  let rows = self.rows.iter().collect()
  rows.insert(at, { id: 0UL, texts: [Inlines::new(text)], })
  Table::of(self.columns.iter().collect(), rows, self.header)
}

///|
fn Table::without_row(self : Table, at : Int32) -> Table {
  let rows = self.rows.iter().collect()
  ignore(rows.remove(at))
  Table::of(self.columns.iter().collect(), rows, self.header)
}

///|
fn Table::with_column(self : Table, at : Int32) -> Table {
  let columns = self.columns.iter().collect()
  columns.insert(at, { id: 0UL, align: None, width: None, })
  let rows = self.rows
    .iter()
    .map(row => {
      let texts = row.texts.iter().collect()
      texts.insert(at, no_inlines)
      { ..row, texts: ReadOnlyArray::from_array(texts), }
    })
  Table::of(columns, rows.collect(), self.header)
}

///|
fn Table::without_column(self : Table, at : Int32) -> Table {
  let columns = self.columns.iter().collect()
  ignore(columns.remove(at))
  let rows = self.rows
    .iter()
    .map(row => {
      let texts = row.texts.iter().collect()
      ignore(texts.remove(at))
      { ..row, texts: ReadOnlyArray::from_array(texts), }
    })
  Table::of(columns, rows.collect(), self.header)
}

///|
/// Gives the first table another shape, as a command does.
fn Editor::alter(self : Editor, f : (Table) -> Table) -> Update? {
  clock.val += 1000UL
  let table = self.table()
  guard self.blocks.holder(table.cell(0, 0)) is Some(i) else { return None }
  let id = self.blocks.list[i].id
  self.run(SetBody(id, Table(f(table))), at_ms=clock.val)
}

///|
fn Pair::alter(self : Pair, by_a : Bool, f : (Table) -> Table) -> Unit raise {
  ignore(self.go(by_a, editor => editor.alter(f)))
}

///|
fn Pair::type_in(
  self : Pair,
  by_a : Bool,
  row : Int32,
  column : Int32,
  text : String,
) -> Unit raise {
  (if by_a { self.a } else { self.b }).go_to(row, column)
  self.typed(by_a, text)
}

///|
/// The table as both have it.
fn Pair::check(self : Pair, expected : String) -> Unit raise {
  for editor in [self.a, self.b] {
    check_blocks(editor.blocks)
    check_selection(editor)
    check_history(editor)
    assert_eq(editor.lines(), "p\n(\{expected})\nq")
  }
}

///|
test "undo in a table leaves what a peer did" {
  // Two bring a row and a column that cross.
  let pair = table_pair("a:b/c:d")
  pair.alter(true, table => table.with_column(2))
  pair.alter(false, table => table.with_row(2))
  pair.undo()
  pair.check("a:b/c:d/:")
  ignore(pair.go(true, editor => editor.redo()))
  pair.check("a:b:/c:d:/::")
  // A column in which the peer wrote stays, and so does all text of the peer.
  let pair = table_pair("a:b/c:d")
  pair.alter(true, table => table.with_column(2))
  pair.alter(false, table => table.with_row(2))
  pair.type_in(false, 2, 2, "x")
  pair.undo()
  pair.check("a:b:/c:d:/::x")
  // What was taken away comes back with empty cells where the peer brought something.
  let pair = table_pair("a:b/c:d")
  pair.alter(true, table => table.without_column(1))
  pair.alter(false, table => table.with_row(2))
  pair.undo()
  pair.check("a:b/c:d/:")
  let pair = table_pair("a:b/c:d")
  pair.alter(true, table => table.without_row(1))
  pair.alter(false, table => table.with_column(2))
  pair.undo()
  pair.check("a:b:/c:d:")
  // The one that the peer took away does not come back with the other one.
  let pair = table_pair("a:b/c:d/e:f")
  pair.alter(true, table => table.without_row(2))
  pair.alter(false, table => table.without_row(1))
  pair.undo()
  pair.check("a:b/e:f")
  // The last column stays.
  let pair = table_pair("a:b")
  pair.alter(true, table => table.with_column(2))
  pair.alter(false, table => table.without_column(0).without_column(0))
  pair.undo()
  pair.check("")
  // A column that went, came back and got a text of the peer.
  let pair = table_pair("a:b/c:d")
  pair.alter(true, table => table.without_column(1))
  pair.undo()
  pair.type_in(false, 1, 1, "x")
  ignore(pair.go(true, editor => editor.redo()))
  pair.check("a:b/c:dx")
  // Another look of one column by both: that of the peer counts, the rest goes.
  let look = (width : Int32?, align : Align?) => {
    (table : Table) => {
      let { id, .. } = table.columns[0]
      let columns = [{ id, width, align, }, table.columns[1]]
      Table::of(columns, table.rows.iter().collect(), table.header)
    }
  }
  let pair = table_pair("a:b")
  pair.alter(true, look(Some(80), Some(Center)))
  pair.alter(false, look(Some(90), Some(Center)))
  pair.undo()
  let { width, align, .. } = pair.b.table().columns[0]
  assert_eq((width, align), (Some(90), None))
}

///|
test "undo in a cell after a peer changed the table" {
  // The step is gone with its row, so the one before it is taken back.
  let pair = table_pair("a:b/c:d")
  pair.type_in(true, 0, 0, "1")
  pair.type_in(true, 1, 0, "2")
  pair.alter(false, table => table.without_row(1))
  pair.undo()
  pair.check("a:b")
  // It is for one cell, wherever that is now, and leaves what the peer wrote there.
  let pair = table_pair("a:b/c:d")
  pair.type_in(true, 1, 0, "2")
  pair.alter(false, table => table.with_row(0).with_column(0))
  pair.type_in(false, 2, 1, "x")
  let update = pair.go(true, editor => {
    let update = editor.undo()
    if update is Some({ edits: [edit], .. }) {
      assert_true(edit.from is At(_) && edit.removed.blocks.is_empty()) catch {
        _ => return None
      }
    }
    update
  })
  assert_true(update is Some(_))
  pair.check("::/:a:b/:cx:d")
  // A table that a peer wrote in stays, and one that moved goes back with the text.
  let pair = table_pair("a")
  let whole = (editor : Editor) => {
    let id = editor.blocks.list[1].id
    editor.select({ text: id, offset: 0, }, { text: id, offset: 1, })
  }
  whole(pair.a)
  pair.run(true, InsertBlock(Table(table_of("n:m"))))
  pair.b.select({ text: 1UL, offset: 0, }, { text: 1UL, offset: 0, })
  let cell : Pos = {
    text: match pair.b.blocks.list[2].body {
      Table(table) => table.cell(0, 1)
      _ => 0UL
    },
    offset: 1,
  }
  pair.b.select(cell, cell)
  pair.typed(false, "x")
  pair.undo()
  assert_eq(pair.a.lines(), "p\n(a)\n(n:mx)\nq")
  let pair = table_pair("a:b")
  whole(pair.a)
  pair.run(true, MoveUp)
  pair.type_in(false, 0, 1, "x")
  pair.undo()
  pair.check("a:bx")
}

///|
test "what a peer wrote in a cell and took away does not come back" {
  let clear = (pair : Pair) => {
    let table = pair.a.table()
    pair.a.select({ text: table.cell(0, 0), offset: 0, }, {
      text: table.cell(0, 1),
      offset: 0,
    })
    pair.run(true, Delete)
    pair.check(":/e:")
  }
  let write = (pair : Pair, offset : Int32, text : String) => {
    let at : Pos = { text: pair.b.table().cell(0, 0), offset, }
    pair.b.select(at, at)
    pair.typed(false, text)
  }
  let redo = (pair : Pair) => ignore(pair.go(true, editor => editor.redo()))
  // It wrote in the text that the step takes away.
  let pair = table_pair("abc:d/e:")
  clear(pair)
  pair.undo()
  write(pair, 2, "xy")
  write(pair, 1, "z")
  redo(pair)
  pair.check("zxy:/e:")
  pair.undo()
  pair.check("azbxyc:d/e:")
  pair.b.select({ text: pair.b.table().cell(0, 0), offset: 3, }, {
    text: pair.b.table().cell(0, 0),
    offset: 5,
  })
  pair.run(false, Delete)
  redo(pair)
  pair.check("z:/e:")
  pair.undo()
  pair.check("azbc:d/e:")
  // And in the cell that it left empty.
  let pair = table_pair("abc:d/e:")
  clear(pair)
  write(pair, 0, "abx")
  pair.run(false, Backspace)
  pair.undo()
  pair.check("ababc:d/e:")
  pair.run(false, Backspace)
  pair.run(false, Backspace)
  redo(pair)
  pair.check(":/e:")
}

///|
test "no undo makes a table too large" {
  let wide = (n : Int32) => Array::make(n, "").join(":")
  let pair = table_pair(wide(64))
  pair.alter(true, table => table.without_column(0))
  pair.alter(false, table => table.with_column(63))
  assert_eq(pair.a.table().columns.length(), 64)
  assert_true(pair.a.undo() is None)
  pair.check(wide(64))
  // 20000 cells: a column of the one and rows of the other.
  let old = Table::new(Array::make(9999, [no_inlines]), columns=[
    { id: 1UL, align: None, width: None, },
  ])
  let old = Document::new([Block::new(Table(old))])
  guard old.blocks[0].body is Table(old) else { fail("no table") }
  let serial = Ref(50000UL)
  let named = (table : Table) => {
    table.named(
      () => {
        serial.val += 1UL
        serial.val
      },
      id => id != 0UL,
      _ => true,
    )
  }
  let mine = named(old.with_column(1))
  let theirs = named(old.with_row(0).with_row(0).with_row(0))
  let both = Table::merged(old, mine, theirs)
  assert_eq((both.columns.length(), both.rows.length()), (1, 10002))
  let both = Table::merged(old, theirs, mine)
  assert_eq((both.columns.length(), both.rows.length()), (2, 10000))
}

///|
test "a composition in a cell while a peer changes the table" {
  let compose = (pair : Pair, text : String) => {
    let caret = (text.length(), text.length())
    pair.go(true, editor => editor.compose(text, caret~, at_ms=clock.val))
  }
  // Another row does not touch it.
  let pair = table_pair("a:b/c:d")
  pair.a.go_to(1, 1)
  ignore(compose(pair, "ni"))
  pair.alter(false, table => table.without_row(0))
  assert_true(pair.a.is_composing())
  ignore(compose(pair, "你"))
  pair.check("c:d你")
  ignore(pair.go(true, editor => editor.commit(None, at_ms=clock.val)))
  pair.undo()
  pair.check("c:d")
  // Its own row takes it along, and the caret goes to the nearest cell.
  let pair = table_pair("a:b/c:d")
  pair.a.go_to(1, 1)
  ignore(compose(pair, "ni"))
  guard pair.go(false, editor => editor.alter(table => table.without_row(1)))
    is Some(got) else {
    fail("not made")
  }
  assert_true(got.composition_ended && !pair.a.is_composing())
  assert_eq(pair.a.draw(), "p\n(a:|b)\nq")
  pair.check("a:b")
  // What the input method sends now is typed there, and it can be taken back.
  ignore(compose(pair, "nih"))
  pair.check("a:nihb")
  ignore(pair.go(true, editor => editor.cancel()))
  pair.check("a:b")
  // And so does its table.
  let pair = table_pair("a:b/c:d")
  pair.a.go_to(1, 1)
  ignore(compose(pair, "ni"))
  pair.b.select({ text: 2UL, offset: 0, }, { text: 2UL, offset: 1, })
  guard pair.go(false, editor => editor.run(Delete, at_ms=0UL)) is Some(got) else {
    fail("not made")
  }
  assert_true(got.composition_ended)
  assert_eq(pair.a.draw(), "p\n|q")
  check_history(pair.a)
}

///|
test "a cell takes text and nothing else" {
  let editor = table_pair("a:b/c:d").a
  let check = (expected : String) => {
    check_blocks(editor.blocks)
    check_selection(editor)
    assert_eq(editor.draw(), "p\n(\{expected})\nq")
  }
  editor.go_to(0, 1)
  editor.play("- # **x**⏎y")
  check("a:b- # x\ny|/c:d")
  assert_eq(editor.style(), plain_style)
  editor.play("←←")
  assert_true(editor.style().bold)
  assert_eq(editor.index_of(editor.table().cell(0, 1)), Some(1))
  // Nothing goes over the edge of the cell.
  editor.go_to(1, 0)
  editor.play("←⌫")
  check("a:b- # x\ny/|c:d")
  editor.play("→⌦")
  check("a:b- # x\ny/c|:d")
  for
    command in (
      [SetKind(Heading(H1)), SetKind(Code("")), InsertBlock(Divider)] :
      Array[Command]) {
    let was = state_of(editor)
    assert_true(!editor.can(command) && !editor.now(command))
    assert_eq(state_of(editor), was)
  }
  // Blocks come in as lines, with what is in their texts.
  let bold = Inlines::new("x", style={ ..plain_style, bold: true, })
  let blocks : ReadOnlyArray[Block] = [
    Block::new(Heading(H1, bold)),
    Block::new(Divider),
    Block::new(Picture(Picture::new("p.png", alt="p"))),
    Block::new(Code("", "y\nz")),
  ]
  assert_true(
    editor.now(Paste({ ..no_slice, head: Inlines::new("h"), blocks, })),
  )
  check("a:b- # x\ny/ch\nx\n\n\u{FFFC}\ny\nz|:d")
  assert_true(editor.table().text(1, 0).unwrap().style_at(3).unwrap().bold)
  ignore(editor.undo())
  // What is for blocks takes the table.
  assert_true(editor.now(ToggleList(Bullet)))
  assert_eq(editor.draw(), "p\n- (a:b- # x\ny/c|:d)\nq")
  ignore(editor.undo())
  // Typing is one step in a cell too.
  let cell = editor.table().cell(1, 1)
  editor.select({ text: cell, offset: 0, }, { text: cell, offset: 1, })
  assert_eq(editor.copy(), Slice::text(Inlines::new("d")))
  assert_eq(editor.selected_in(cell), Some((0, 1)))
  assert_eq(editor.selected_in(2UL), None)
  let at_ms = clock.val + 9000UL
  ignore(editor.insert("n", at_ms~))
  ignore(editor.insert("e", at_ms~))
  check("a:b- # x\ny/c:ne|")
  ignore(editor.undo())
  check("a:b- # x\ny/c:‹d›")
  // A correction in another cell than that of the caret.
  let range : (Pos, Pos) = (
    { text: cell, offset: 0, },
    { text: cell, offset: 1, },
  )
  editor.go_to(1, 0)
  ignore(editor.insert("D", range~, at_ms~))
  check("a:b- # x\ny/c|:D")
}

///|
test "between two cells is a rectangle, and the whole table when one end is outside" {
  let editor = table_pair("a:b:c/d:e:f/g:h:i").a
  let place = (row : Int32, column : Int32) => {
    ({ text: editor.table().cell(row, column), offset: 0, } : Pos)
  }
  let check = (expected : String) => {
    check_blocks(editor.blocks)
    check_selection(editor)
    assert_eq(editor.draw(), "p\n(\{expected})\nq")
  }
  // `‹` is the anchor.
  editor.select(place(2, 1), place(1, 0))
  check("a:b:c/›d:e:f/g:‹h:i")
  editor.play("⌫")
  check("a:b:c/|::f/::i")
  ignore(editor.undo())
  editor.play("x")
  check("a:b:c/x|::f/::i")
  ignore(editor.undo())
  // An input method starts there too.
  ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
  ignore(editor.compose("你", caret=(1, 1), at_ms=0UL))
  check("a:b:c/你|::f/::i")
  ignore(editor.cancel())
  check("a:b:c/›d:e:f/g:‹h:i")
  // From outside into the table, both ways.
  let outside : Pos = { text: 3UL, offset: 1, }
  editor.select(outside, place(1, 1))
  assert_eq(editor.draw(), "p\n‹(a:b:c/d:e:f/g:h:i)\nq›")
  editor.select(place(1, 1), { text: 1UL, offset: 0, })
  assert_eq(editor.draw(), "‹p\n(a:b:c/d:e:f/g:h:i)›\nq")
  // Text of a host for two cells is refused, and so is it for all between them.
  for
    places in [
      [(place(0, 0), place(1, 1))],
      [(outside, outside), (place(0, 0), place(0, 0))],
    ] {
    assert_true(editor.replace(places, "x", at_ms=0UL) is None)
  }
  let range = (place(0, 0), place(1, 1))
  assert_true(editor.insert("x", range~, at_ms=0UL) is None)
}

///|
/// The number that `mixed` makes this one of.
fn unmixed(n : UInt64) -> UInt64 {
  let n = n ^ (n >> 31) ^ (n >> 62)
  let n = n * 0x319642B2D24D8EC3UL
  let n = n ^ (n >> 27) ^ (n >> 54)
  let n = n * 0x96DE1B173F119089UL
  let n = n ^ (n >> 30) ^ (n >> 60)
  n - 0x9E3779B97F4A7C15UL
}

///|
test "a cell with a name that is there is only refused from outside" {
  for n in [0UL, 1UL, 77UL, 0xFFFFFFFFFFFFFFFFUL] {
    assert_eq(unmixed(mixed(n)), n)
  }
  // Somebody made a document in which the cells of the next row or column have the id of a block.
  let taken = 5UL
  let next = (3UL << 32) + 1UL
  let table = (column : UInt64, row : UInt64) => {
    Table::of(
      [{ id: column, align: None, width: None, }],
      [{ id: row, texts: [Inlines::new("a")], }],
      false,
    )
  }
  let open = (table : Table) => {
    let blocks = [
      paragraph(taken, "p"),
      Block::new(Table(table), id=2UL),
      paragraph(3UL, "q"),
    ]
    Editor::new(Document::new(blocks), site=3U)
  }
  let bad_column = unmixed(taken) - mixed(next)
  let bad_row = unmixed(unmixed(taken) - next)
  assert_eq(cell_name(next, bad_column), taken)
  assert_eq(cell_name(bad_row, next), taken)
  let editor = open(table(bad_column, 1UL))
  assert_true(editor.alter(table => table.with_row(1)) is Some(_))
  assert_eq(editor.lines(), "p\n(a/)\nq")
  check_blocks(editor.blocks)
  let editor = open(table(1UL, bad_row))
  assert_true(editor.alter(table => table.with_column(1)) is Some(_))
  assert_eq(editor.lines(), "p\n(a:)\nq")
  check_blocks(editor.blocks)
  // The next block has the id of a cell.
  let editor = open(table(unmixed(next) - mixed(1UL), 1UL))
  editor.pick((0, 1), (0, 1))
  editor.play("⏎")
  assert_eq(editor.lines(), "p\n\n(a)\nq")
  check_blocks(editor.blocks)
  // A document that says so itself gets other ids, a file and an edit with it are refused.
  let bad = table(bad_column, next)
  check_blocks(open(bad).blocks)
  let blocks = [paragraph(taken, "p"), Block::new(Table(bad), id=2UL)]
  let document : Document = { blocks: ReadOnlyArray::from_array(blocks), }
  let refused = try read_json(write_json(document)) catch {
    Invalid(_) => true
    TooLarge => false
  } noraise {
    _ => false
  }
  assert_true(refused)
  let editor = open(table(1UL, 1UL))
  let come = { ..no_slice, blocks: [Block::new(Table(bad), id=9UL)], }
  assert_true(editor.blocks.fit(End, End, come) is None)
}

///|
test "an edit of a table says each row once" {
  let pair = table_pair("one:two/three:four")
  guard pair.a.alter(table => table.with_row(1)) is Some({ edits, .. }) else {
    fail("not made")
  }
  // The rows that it leaves alone are only named.
  let json = write_edits(edits)
  assert_true(!json.contains("three"))
  let back = read_edits(json)
  // A server that reads it and writes it again sends the same.
  assert_eq(write_edits(back), json)
  assert_true(pair.b.apply_remote(back) is Some(_))
  assert_eq(pair.b.lines(), "p\n(one:two/:/three:four)\nq")
  assert_eq(pair.b.document(), pair.a.document())
  // One that goes away or changes is told, for a peer may have written in it.
  let changes : Array[((Table) -> Table, String, String)] = [
    (table => table.without_row(0), "one", "three"),
    (table => table.with_text(2, 0, Inlines::new("x")), "three", "one"),
    (flipped, "rows", "one"),
  ]
  for one in changes {
    let (f, told, kept) = one
    guard pair.a.alter(f) is Some({ edits, .. }) else { fail("not made") }
    let json = write_edits(edits)
    assert_true(json.contains(told) && !json.contains(kept))
    assert_true(pair.b.apply_remote(read_edits(json)) is Some(_))
    assert_eq(pair.b.document(), pair.a.document())
    ignore(pair.go(true, editor => editor.undo()))
  }
  // With other columns all rows are told.
  guard pair.a.alter(table => table.with_column(0)) is Some({ edits, .. }) else {
    fail("not made")
  }
  let back = read_edits(write_edits(edits))
  assert_eq(back[0].inserted, edits[0].inserted)
  assert_eq(back[0].removed, edits[0].removed)
}

///|
test "JSON that is no table is an error" {
  let read = (columns : String, rows : String, limit : Int32) => {
    let json = "{\"version\":1,\"blocks\":[{\"id\":\"1\",\"kind\":\"table\",\"columns\":[\{columns}],\"rows\":[\{rows}]}]}"
    try read_json(json, max_blocks=limit) catch {
      Invalid(why) => why
      TooLarge => "too large"
    } noraise {
      document => Editor::new(document).lines()
    }
  }
  let column = "{\"id\":\"7\"}"
  let row = "{\"id\":\"8\",\"cells\":[[{\"text\":\"a\"}]]}"
  assert_eq(read(column, row, 2), "(a)")
  assert_eq(read(column, row, 1), "too large")
  assert_eq(read("", row, 9), "table: no row or no column")
  assert_eq(read(column, "", 9), "table: no row or no column")
  assert_eq(
    read("\{column},{\"id\":\"9\"}", row, 9),
    "rows: 8 has not a cell for each column",
  )
  assert_eq(read(column, "\"8\"", 9), "rows: 8 was not in the table")
  assert_true(read(column, "\{row},\{row}", 9).has_prefix("table: two"))
  assert_true(read("\{column},\{column}", row, 9).has_prefix("rows: 8"))
  // No edit could name the cell with the name 0.
  let zero = "{\"id\":\"\{unmixed(0UL) - mixed(8UL)}\"}"
  assert_true(read(zero, row, 9).has_prefix("table: two"))
  assert_true(
    read("{\"id\":\"7\",\"align\":\"up\"}", row, 9).has_prefix("align"),
  )
  assert_true(read("{\"id\":\"7\",\"width\":0}", row, 9).has_prefix("width"))
  let many = (n : Int32, one : (Int32) -> String) => {
    Array::makei(n, one).join(",")
  }
  assert_eq(
    read(many(65, i => "{\"id\":\"\{i + 1}\"}"), row, 99999),
    "too large",
  )
  assert_eq(read(column, many(20001, _ => row), 99999), "too large")
}

///|
test "a table of any size is made within the limits" {
  let size = (table : Table) => (table.columns.length(), table.rows.length())
  assert_eq(size(Table::new([])), (1, 1))
  assert_eq(size(Table::new([[], [no_inlines, no_inlines], []])), (2, 3))
  assert_eq(size(Table::new([Array::make(70, no_inlines)])), (64, 1))
  assert_eq(size(Table::new(Array::make(30000, [no_inlines]))), (1, 20000))
}

///|
test "an edit of a table and the text before it over one of a cell" {
  let text = (text : String) => Inlines::new(text)
  let blocks = Blocks(table_pair("a:b").a.document())
  let table = Editor::new({ blocks: ReadOnlyArray::from_array(blocks.list), }).table()
  let come = (table : Table) => {
    ..no_slice,
    head: text("P"),
    blocks: [Block::new(Table(table), id=2UL)],
  }
  let theirs = must_fit(
    blocks,
    At({ text: 1UL, offset: 0, }),
    Before(3UL),
    come(table.with_text(0, 0, text("A"))),
  )
  let start : Pos = { text: table.cell(0, 1), offset: 0, }
  let mine = must_fit(blocks, At(start), At(start), Slice::text(text("x")))
  let one = blocks.copy()
  follow_step(one, Step(mine))
  let other = blocks.copy()
  follow_step(other, Step(theirs))
  let (mine, theirs) = transform(Step(mine), Step(theirs))
  theirs.each(step => follow_step(one, step))
  if mine is Some(mine) {
    follow_step(other, mine)
  }
  assert_eq(one.list, other.list)
  assert_eq(one.list[0].body, Paragraph(text("P")))
}

///|
test "steps in the history share what they do not change" {
  let pair = table_pair("a:b/c:d")
  for n in 0..<3 {
    pair.alter(true, table => table.with_row(n))
  }
  let last = pair.a.table().rows.length() - 1
  pair.type_in(false, last, 0, "x")
  pair.type_in(false, last - 1, 1, "y")
  pair.check(":/:/:/a:by/cx:d")
  let tables = []
  let rows = []
  for entry in pair.a.undos {
    for slice in [entry.steps[0].edit.removed, entry.steps[0].edit.inserted] {
      guard slice.table(2UL) is Some(table) else { fail("no table") }
      if !tables.iter().any(one => physical_equal(one, table)) {
        tables.push(table)
      }
      for row in table.rows {
        if !rows.iter().any(one => physical_equal(one, row)) {
          rows.push(row)
        }
      }
    }
  }
  assert_eq((tables.length(), rows.length()), (4, 5))
  pair.undo()
  pair.undo()
  pair.undo()
  pair.check("a:by/cx:d")
  // The same row where its columns have changed places.
  let pair = table_pair("a:a/c:d")
  pair.alter(true, table => {
    let columns = [table.columns[1], table.columns[0]]
    Table::of(columns, table.rows.iter().collect(), table.header)
  })
  pair.type_in(false, 0, 0, "x")
  pair.undo()
  pair.check("a:ax/c:d")
}

///|
test "an edit of a table that is not late does what it says" {
  let pair = table_pair("a:b/c:d")
  // Rows and columns in another order.
  pair.alter(true, table => {
    let rows = table.rows
      .iter()
      .map(row => {
        ..row,
        texts: ReadOnlyArray::from_iter(row.texts.rev_iter()),
      })
    Table::of(
      table.columns.rev_iter().collect(),
      rows.collect().rev(),
      table.header,
    )
  })
  pair.check("d:c/b:a")
  pair.undo()
  pair.check("a:b/c:d")
  // A long table becomes a short and wide one.
  let long = Table::new(Array::make(20000, [no_inlines]))
  pair.alter(true, _ => long)
  pair.alter(true, table => {
    let columns = Array::makei(3, k => {
      if k == 0 {
        table.columns[0]
      } else {
        { id: 0UL, align: None, width: None, }
      }
    })
    Table::of(columns, [table.rows[0]], false)
  })
  pair.check("::")
}

///|
test "a late edit of a table and what is around it" {
  // What a third one does in the document of before, after what the peer did. Whether it is made.
  let late = (
    act : (Editor, Array[Edit]) -> Unit,
    change : (Pair) -> Unit raise,
    expected : String,
  ) => {
    let pair = table_pair("a:b/c:d")
    let edits = []
    act(Editor::new(pair.a.document(), site=9U), edits)
    change(pair)
    let edits = read_edits(write_edits(edits))
    let got = pair.a.apply_remote(edits) is Some(_)
    assert_eq(pair.b.apply_remote(edits) is Some(_), got)
    for editor in [pair.a, pair.b] {
      check_blocks(editor.blocks)
      check_selection(editor)
      check_history(editor)
      assert_eq(editor.lines(), expected)
    }
    got
  }
  let keep = (edits : Array[Edit], update : Update?) => {
    if update is Some({ edits: made, .. }) {
      edits.append(made)
    }
  }
  let run = (editor : Editor, edits : Array[Edit], id : UInt64, command) => {
    editor.select({ text: id, offset: 0, }, { text: id, offset: 0, })
    keep(edits, editor.run(command, at_ms=9000UL))
  }
  let types = (pair : Pair) => pair.type_in(false, 0, 0, "x")
  // A paragraph goes over the table, from both sides.
  assert_true(
    late(
      (editor, edits) => run(editor, edits, 3UL, MoveUp),
      types,
      "p\nq\n(ax:b/c:d)",
    ),
  )
  assert_true(
    late(
      (editor, edits) => run(editor, edits, 1UL, MoveDown),
      types,
      "(ax:b/c:d)\np\nq",
    ),
  )
  // The table goes into a quote and gets a row.
  assert_true(
    late(
      (editor, edits) => {
        run(editor, edits, editor.table().cell(0, 0), ToggleQuote)
      },
      pair => pair.alter(false, table => table.with_row(2)),
      "p\n> (a:b/c:d/:)\nq",
    ),
  )
  // One edit has nothing left to do, and the other one has.
  let without_row = (editor : Editor, edits : Array[Edit]) => {
    keep(edits, editor.alter(table => table.without_row(1)))
  }
  let removes = (pair : Pair) => {
    pair.alter(false, table => table.without_row(1))
  }
  assert_true(
    late(
      (editor, edits) => {
        without_row(editor, edits)
        run(editor, edits, 3UL, HardBreak)
      },
      removes,
      "p\n(a:b)\n↵q",
    ),
  )
  assert_true(!late(without_row, removes, "p\n(a:b)\nq"))
  // A table in which somebody wrote since is not deleted, as a paragraph is not.
  let delete = (editor : Editor, edits : Array[Edit]) => {
    editor.select({ text: 2UL, offset: 0, }, { text: 2UL, offset: 1, })
    keep(edits, editor.run(Delete, at_ms=9000UL))
  }
  assert_true(late(delete, _ => (), "p\nq"))
  assert_true(!late(delete, types, "p\n(ax:b/c:d)\nq"))
}

///|
test "a batch with an edit that is refused leaves a table as it was" {
  let pair = table_pair("a:b/c:d")
  pair.a.go_to(1, 1)
  let was = (state_of(pair.a), pair.a.draw())
  let edits = []
  let keep = (update : Update?) => {
    if update is Some({ edits: made, .. }) {
      edits.append(made)
    }
  }
  pair.b.go_to(1, 1)
  keep(pair.b.insert("x", at_ms=0UL))
  keep(pair.b.alter(table => table.with_row(0)))
  pair.b.go_to(0, 0)
  keep(pair.b.insert("y", at_ms=5000UL))
  assert_eq(edits.length(), 3)
  let gone : Pos = { text: 99UL, offset: 0, }
  edits.push({ ..edits[0], from: At(gone), to: At(gone), cell: None, })
  assert_true(pair.a.apply_remote(edits) is None)
  assert_eq((state_of(pair.a), pair.a.draw()), was)
  check_blocks(pair.a.blocks)
  check_selection(pair.a)
  ignore(edits.pop())
  assert_true(pair.a.apply_remote(edits) is Some(_))
  assert_eq(pair.a.draw(), "p\n(y:/a:b/c:d|x)\nq")
  check_blocks(pair.a.blocks)
}

///|
/// The table with the id 2.
fn Blocks::second(self : Blocks) -> Table? {
  guard self.find(2UL) is Some(i) && self.list[i].body is Table(table) else {
    return None
  }
  Some(table)
}

///|
/// Two who write in one order, and a third one whose edit of the table was made for an older
/// document. How many of its edits were made, had nothing left to do, and met no table.
fn late_writer(seed : UInt64) -> (Int32, Int32, Int32) raise {
  let dice = Dice(seed)
  let table = Block::new(Table(dice.table()), id=2UL)
  let document = Document::new([paragraph(1UL, "p"), table, paragraph(3UL, "q")])
  let pair : Pair = {
    a: Editor::new(document, site=1U),
    b: Editor::new(document, site=2U),
  }
  let text = () => Inlines::new(dice.word())
  let mut made = 0
  let mut idle = 0
  let mut gone = 0
  let mut before = pair.a.draw()
  for round in 0..<10 {
    let late = Editor::new(
      pair.a.document(),
      site=9U + round.reinterpret_as_uint(),
    )
    guard late.blocks.second() is Some(was) else {
      // It comes back with undo.
      ignore(pair.go(true, editor => editor.undo()))
      ignore(pair.go(false, editor => editor.undo()))
      continue
    }
    let command = SetBody(2UL, Table(dice.changed(was, text)))
    let update = late.run(command, at_ms=0UL)
    for _ in 0..<(1 + dice.below(4)) {
      let by_a = dice.below(2) == 0
      clock.val += 1000UL
      let at_ms = clock.val
      ignore(
        pair.go(by_a, editor => {
          random_select(dice, editor)
          match dice.below(12) {
            0 | 1 | 2 | 3 => editor.insert(dice.word(), at_ms~)
            4 | 5 => editor.undo()
            6 => editor.redo()
            7 => editor.compose(dice.word(), caret=(0, 0), at_ms~)
            8 if dice.below(3) == 0 => {
              editor.select({ text: 2UL, offset: 0, }, { text: 2UL, offset: 1, })
              editor.run(Delete, at_ms~)
            }
            _ =>
              if editor.blocks.second() is Some(table) {
                let body = Body::Table(dice.changed(table, text))
                editor.run(SetBody(2UL, body), at_ms~)
              } else {
                editor.run(random_command(dice, editor), at_ms~)
              }
          }
        }),
      )
    }
    guard update is Some({ edits: [edit], .. }) else { continue }
    let now = pair.a.blocks.second()
    // With nothing to merge it with it is what it was made as.
    if edit.inserted.table(2UL) is Some(new) {
      assert_eq(Table::merged(was, new, was), new)
      assert_eq(Table::merged(was, was, new), new)
    }
    let expected = match (edit.inserted.table(2UL), now) {
      // It is not late.
      (Some(new), Some(now)) if now == was => Some(new)
      (Some(new), Some(now)) => Some(Table::merged(was, new, now))
      _ => None
    }
    let edits = read_edits(write_edits([edit]))
    try {
      let got = pair.a.apply_remote(edits) is Some(_)
      assert_eq(pair.b.apply_remote(edits) is Some(_), got)
      assert_eq(pair.a.document(), pair.b.document())
      if expected is None {
        assert_true(!got)
        gone += 1
      } else if expected == now {
        assert_true(!got)
        idle += 1
      } else {
        assert_true(got)
        assert_eq(pair.a.blocks.second(), expected)
        made += 1
      }
      for one in [pair.a, pair.b] {
        check_blocks(one.blocks)
        check_selection(one)
        check_history(one)
      }
    } catch {
      error =>
        fail(
          "seed \{seed}: \{error}\n\{short(edit)}\n--- before\n\{before}\n--- a\n\{pair.a.draw()}\n--- b\n\{pair.b.draw()}",
        )
    }
    before = pair.a.draw()
  }
  for by_a in [true, false] {
    while (if by_a { pair.a } else { pair.b }).can_undo() {
      ignore(pair.go(by_a, editor => editor.undo()))
      check_blocks(pair.a.blocks)
    }
  }
  (made, idle, gone)
}

///|
test "a late change of a table is made in all places or in none" {
  let mut all = (0, 0, 0)
  for seed in 0..<100 {
    let one = late_writer(seed.to_uint64() + 30000UL)
    all = (all.0 + one.0, all.1 + one.1, all.2 + one.2)
  }
  assert_true(all.0 > 150 && all.1 > 20 && all.2 > 150)
}
