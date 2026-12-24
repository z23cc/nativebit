///|
/// Markdown of a table whose cells say where they are.
fn grid_text(rows : Int32, columns : Int32) -> String {
  let line = (r : Int32) => {
    "| \{Array::makei(columns, k => "r\{r}c\{k}").join(" | ")} |"
  }
  let lines = Array::makei(rows, line)
  lines.insert(1, "|\{" --- |".repeat(columns)}")
  lines.join("\n")
}

///|
/// What is selected in the table: the row and the column of a caret and its offset, or of a text,
/// the corners of cells, or the block outside of a table.
fn RichEditor::spot(self : RichEditor) -> String {
  let doc = self.doc
  match doc.selection() {
    Atom(id) => "all of \{doc.index_of(id).unwrap()}"
    Range(a, b) =>
      match (doc.cell(a.text), doc.cell(b.text)) {
        (Some((_, r, c)), Some((_, s, d))) if a.text == b.text => {
          assert_true_of((r, c) == (s, d))
          if a == b {
            "\{r},\{c}|\{a.offset}"
          } else {
            "\{r},\{c}:\{a.offset}-\{b.offset}"
          }
        }
        (Some((_, r, c)), Some((_, s, d))) => "[\{r},\{c} \{s},\{d}]"
        _ => {
          let at = (pos : @richdoc.Pos) => {
            "#\{doc.index_of(pos.text).unwrap()}|\{pos.offset}"
          }
          if a == b {
            at(a)
          } else {
            "\{at(a)}-\{at(b)}"
          }
        }
      }
  }
}

///|
fn assert_true_of(holds : Bool) -> Unit {
  guard! holds
}

///|
fn RichEditor::in_table(
  self : RichEditor,
  row : Int32,
  column : Int32,
  offset : Int32,
) -> @richdoc.Pos {
  let doc = self.doc
  for i in 0..<doc.count() {
    if doc.block(i) is Some({ body: Table(table), .. }) {
      return { text: table.cell(row, column), offset, }
    }
  }
  abort("no table")
}

///|
/// Whether a block is in closed details and not their summary: the one before it is in them too.
fn is_hidden(
  doc : @richdoc.Editor,
  i : Int32,
  is_closed : (UInt64) -> Bool,
) -> Bool {
  guard doc.block(i - 1) is Some(before) && doc.block(i) is Some(block) else {
    return false
  }
  block.levels
  .iter()
  .any(level => {
    level is Fold(id) &&
    is_closed(id) &&
    before.levels.iter().any(level => level is Fold(other) && other == id)
  })
}

///|
/// The names of the rows, as a view that knows nothing but the document has them.
fn keys_of(
  doc : @richdoc.Editor,
  is_closed : (UInt64) -> Bool,
) -> Array[UInt64] {
  let out = []
  for i in 0..<doc.count() {
    let block = doc.block(i).unwrap()
    if is_hidden(doc, i, is_closed) {
      continue
    }
    if block.body is Table(table) {
      for row in table.rows {
        out.push(part_key(block.id, row.id))
      }
    } else {
      out.push(block.id)
    }
  }
  out
}

///|
/// One change of any kind at any place.
fn any_change(doc : @richdoc.Editor, rand : @random.Rand) -> @richdoc.Update? {
  let texts = texts_of(doc)
  let any = () => {
    let text = texts[rand.int(limit=texts.length())]
    let most = doc.text(text).map_or(1, text => text.length())
    ({ text, offset: rand.int(limit=most + 1), } : @richdoc.Pos)
  }
  let from = any()
  doc.select(from, if rand.int(limit=3) == 0 { any() } else { from })
  let table = (rows : Int32, columns : Int32) => {
    @richdoc.Table::new(
      Array::makei(rows, _ => {
        Array::makei(columns, _ => @richdoc.Inlines::new("x"))
      }),
    )
  }
  let after = rand.boolean()
  let command : @richdoc.Command = match rand.int(limit=20) {
    0 => Enter
    1 => Backspace
    2 => Delete
    3 => Table(AddRow(after~))
    4 => Table(AddColumn(after~))
    5 => Table(DeleteRows)
    6 => Table(DeleteColumns)
    7 => Table(NextCell)
    8 => MoveUp
    9 => MoveDown
    10 | 11 =>
      InsertBlock(Table(table(1 + rand.int(limit=4), 1 + rand.int(limit=3))))
    12 =>
      Paste(
        @richdoc.Document::new([
          @richdoc.Block::new(Table(table(2, 2))),
          @richdoc.Block::new(Paragraph(@richdoc.Inlines::new("p"))),
        ]).to_slice(),
      )
    13 => Paste(@richdoc.read_text("a\n\nb\n\nc").to_slice())
    14 => return doc.undo()
    15 => return doc.redo()
    16 => SetKind(Heading(H1))
    17 | 18 => ToggleDetails
    _ => return doc.insert("t", at_ms=0UL)
  }
  doc.run(command, at_ms=0UL)
}

///|
test "the rows of the list follow every change of the document" {
  let mut hidden = 0
  for seed in 0UL..<150UL {
    let rand = @random.Rand::pcg(seed, 7UL)
    let start = @richdoc.read_markdown("a\n\n\{grid_text(3, 2)}\n\nb").document
    let doc = @richdoc.Editor::new(start, site=1U)
    let peer = @richdoc.Editor::new(start, site=2U)
    let layer = RichLayer(doc)
    let is_closed = id => layer.is_closed(id)
    let mut rows = keys_of(doc, is_closed)
    for turn in 0..<30 {
      // In half of them nothing is ever closed, which goes another way.
      if seed % 2UL == 1UL && rand.int(limit=3) == 0 {
        let block = doc.block(rand.int(limit=doc.count())).unwrap()
        for level in block.levels {
          if level is Fold(id) {
            layer.turn(id)
          }
        }
      }
      let update = if rand.int(limit=4) == 0 {
        any_change(peer, rand).bind(update => doc.apply_remote(update.edits))
      } else {
        let update = any_change(doc, rand)
        if update is Some(update) {
          peer.apply_remote(update.edits) |> ignore
        }
        update
      }
      let was = rows.length()
      let mut now : Array[UInt64?] = rows.map(key => Some(key))
      for splice in layer.follow(update) {
        let (at, gone, come) = splice
        now = [..now[:at], ..Array::make(come, None), ..now[at + gone:]]
      }
      rows = keys_of(doc, is_closed)
      if now.length() != rows.length() {
        fail("seed \{seed} turn \{turn}: \{was} rows gave \{now.length()}")
      }
      for i, key in now {
        if key is Some(key) && key != rows[i] {
          fail("seed \{seed} turn \{turn}: row \{i} is another one")
        }
      }
      // All places, both ways.
      assert_eq(layer.row_at(doc.count()), rows.length())
      for i, key in rows {
        assert_eq(layer.key(i), key)
      }
      let texts = texts_of(doc, is_closed~)
      assert_eq(layer.text_at(doc.count()), texts.length())
      for i, id in texts {
        assert_eq(layer.id(i), id)
        assert_eq(layer.index_of(id), Some(i))
        let (from, to) = layer.beside(i)
        assert_true(from <= i && i < to)
        assert_eq(layer.row_of_text(from), layer.row_of_text(i))
      }
      hidden += texts_of(doc).length() - texts.length()
    }
  }
  assert_true(hidden > 500)
}

///|
test "typing in a cell keeps every row, and a new row keeps the others" {
  let doc = @richdoc.Editor::new(
    @richdoc.read_markdown(grid_text(5, 3)).document,
  )
  let layer = RichLayer(doc)
  let at = (row, column) => {
    guard doc.block(0) is Some({ body: Table(table), .. }) else {
      abort("no table")
    }
    ({ text: table.cell(row, column), offset: 0, } : @richdoc.Pos)
  }
  doc.select(at(2, 1), at(2, 1))
  assert_eq(layer.follow(doc.insert("x", at_ms=0UL)), [])
  let update = doc.run(Table(AddRow(after=true)), at_ms=0UL)
  assert_eq(layer.follow(update), [(3, 0, 1)])
  assert_eq(layer.follow(doc.undo()), [(3, 1, 0)])
  let update = doc.run(Table(AddColumn(after=false)), at_ms=0UL)
  assert_eq(layer.follow(update), [])
}

///|
test "arrows, Tab and lines go through the cells and leave at the edges" {
  let page = RichPage("ab\n\n\{grid_text(2, 2)}\n\ncd")
  let editor = page.editor
  let (left, right) = (@engine.sel_move_left, @engine.sel_move_right)
  let (up, down) = (@engine.sel_move_up, @engine.sel_move_down)
  let spots = (keys : Array[UInt32]) => {
    keys.map(key => {
      page.keys([key])
      editor.spot()
    })
  }
  page.click((0, 2))
  assert_eq(spots([right]), ["0,0|0"])
  assert_eq(spots([left, right]), ["#0|2", "0,0|0"])
  editor.select(editor.in_table(0, 0, 4), editor.in_table(0, 0, 4)) |> ignore
  assert_eq(spots([right, left]), ["0,1|0", "0,0|4"])
  // Up and Down stay in the column.
  assert_eq(spots([down, up]), ["1,0|4", "0,0|4"])
  editor.select(editor.in_table(0, 1, 1), editor.in_table(0, 1, 1)) |> ignore
  assert_eq(spots([down]), ["1,1|1"])
  assert_eq(spots([down]).length(), 1)
  assert_true(editor.spot() is ['#', '2', '|', ..])
  assert_eq(spots([up]).length(), 1)
  assert_true(editor.spot() is ['1', ',', ..])
  // Tab selects the text of a cell. The last one gets a row.
  let (tab, back) = (@engine.sel_insert_tab, @engine.sel_insert_backtab)
  editor.select(editor.in_table(0, 1, 1), editor.in_table(0, 1, 1)) |> ignore
  assert_eq(spots([tab, tab, tab]), ["1,0:0-4", "1,1:0-4", "2,0|0"])
  assert_eq(spots([back, back]), ["1,1:0-4", "1,0:0-4"])
  assert_true(editor.undo())
}

///|
test "without anything behind it a table is selected, and Enter adds a line" {
  let page = RichPage(grid_text(2, 2))
  let editor = page.editor
  let (left, right) = (@engine.sel_move_left, @engine.sel_move_right)
  let (up, down) = (@engine.sel_move_up, @engine.sel_move_down)
  page.click((0, 0))
  let edges : Array[((Int32, Int32, Int32), UInt32)] = [
    ((1, 1, 4), right),
    ((1, 1, 4), down),
    ((1, 0, 4), down),
    ((0, 0, 0), left),
    ((0, 0, 0), up),
  ]
  for edge in edges {
    let ((row, column, offset), key) = edge
    let at = editor.in_table(row, column, offset)
    editor.select(at, at) |> ignore
    page.frame()
    let mut steps = 0
    while !(editor.doc.selection() is Atom(_)) && steps < 3 {
      page.keys([key])
      steps += 1
    }
    assert_eq(editor.spot(), "all of 0")
  }
  page.keys([@engine.sel_insert_newline])
  assert_eq(editor.spot(), "#1|0")
}

///|
test "Shift and the arrows select cells, within the table" {
  let page = RichPage("ab\n\n\{grid_text(3, 3)}\n\ncd")
  let editor = page.editor
  let right = @engine.sel_move_right_and_modify_selection
  let left = @engine.sel_move_left_and_modify_selection
  let down = @engine.sel_move_down_and_modify_selection
  let up = @engine.sel_move_up_and_modify_selection
  let at = editor.in_table(1, 1, 4)
  page.click((0, 0))
  editor.select(at, at) |> ignore
  let spots = (keys : Array[UInt32]) => {
    keys.map(key => {
      page.keys([key])
      editor.spot()
    })
  }
  assert_eq(spots([right, down, down, left, left, left]), [
    "[1,1 1,2]", "[1,1 2,2]", "[1,1 2,2]", "[1,1 2,1]", "[1,1 2,0]", "[1,1 2,0]",
  ])
  // Back at the cell that it began in.
  assert_eq(spots([right, up]), ["[1,1 2,1]", "1,1:0-4"])
  assert_eq(spots([down, @engine.sel_move_right]).length(), 2)
  // Cells are drawn as selected, and nothing in their texts is.
  editor.select(editor.in_table(1, 0, 0), editor.in_table(2, 1, 0)) |> ignore
  page.frame()
  assert_true(editor.view.unwrap().caret() is None)
  page.keys([@engine.sel_delete_backward])
  guard editor.doc.block(1) is Some({ body: Table(table), .. }) else {
    fail("no table")
  }
  assert_eq(table.plain_text(), "r0c0\tr0c1\tr0c2\n\t\tr1c2\n\t\tr2c2")
}

///|
test "a drag selects text in a cell, cells, and the table once it leaves it" {
  let page = RichPage("ab\n\n\{grid_text(4, 2)}\n\ncd")
  let editor = page.editor
  page.now_ns += 10000000000UL
  page.pointer((3, 1), Down)
  assert_eq(editor.spot(), "1,0|1")
  page.pointer((3, 3), Move)
  assert_eq(editor.spot(), "1,0:1-3")
  page.pointer((8, 2), Move)
  assert_eq(editor.spot(), "[1,0 3,1]")
  page.pointer((9, 1), Move)
  assert_eq(editor.spot(), "#1|0-#2|1")
  page.pointer((4, 2), Move)
  assert_eq(editor.spot(), "[1,0 1,1]")
  page.pointer((3, 2), Move)
  assert_eq(editor.spot(), "1,0:1-2")
  page.pointer((3, 2), Up)
  // Shift and a press go from the anchor.
  page.click((6, 1), mods=@engine.mod_shift)
  assert_eq(editor.spot(), "[1,0 2,1]")
}

///|
test "the list for blocks puts a table in, and in a cell it has what is possible there" {
  let page = menu_page("")
  let { editor, .. } = page
  let enter = () => {
    page.press(@engine.vk_return, @engine.sel_insert_newline, false)
  }
  page.click((0, 0))
  page.type_each("/tab")
  assert_eq(page.listed(), "Insert: Table*")
  enter()
  assert_eq(editor.spot(), "0,0|0")
  // Enter is a line break there, and a mention is as good as elsewhere.
  page.type_each("a")
  enter()
  page.type_each("b /")
  // Only what can be done with the whole table.
  assert_eq(
    page.listed(),
    "Insert: Bulleted list* Numbered list To-do list Quote Details",
  )
  page.keys([@engine.sel_delete_backward])
  page.type_each("@bo")
  assert_eq(page.listed(), "People: Bob*")
  enter()
  guard editor.doc.text(editor.in_table(0, 0, 0).text) is Some(text) else {
    fail("no cell")
  }
  assert_eq(text.plain_text(), "a\nb Bob")
}

///|
test "what is composed in a cell stays there, and typing over cells is one step" {
  let page = RichPage("ab\n\n\{grid_text(3, 2)}")
  let { editor, .. } = page
  page.click((3, 4))
  assert_eq(editor.spot(), "1,0|4")
  editor.host([SetMarkedText(-1, 0, 2, 0, "ni", [])])
  page.frame()
  let caret = editor.view.unwrap().caret().unwrap()
  assert_eq((caret.text, caret.edit.marked_start), (page.node(3), 4))
  editor.host([InsertText(-1, 0, "你")])
  page.frame()
  assert_eq(editor.spot(), "1,0|5")
  let was = editor.document()
  editor.select(editor.in_table(1, 0, 0), editor.in_table(2, 1, 0)) |> ignore
  page.frame()
  page.type_text("x")
  assert_eq(lines_of(editor.doc), ["ab", "r0c0", "r0c1", "x", "", "", ""])
  assert_true(editor.undo())
  assert_eq(editor.document(), was)
}

///|
test "a caret in a cell of a right-to-left page goes by what is seen" {
  let page = RichPage("ab\n\n\{grid_text(3, 3)}")
  page.driver.bind_direction(page.field.scope(), () => Rtl)
  page.frame()
  let { editor, .. } = page
  let at = page.lefts(0)[0].1
  assert_true(page.lefts(1)[0].1 < at)
  page.click((4, 1))
  let left = @engine.sel_move_left_and_modify_selection
  editor.select(editor.in_table(1, 0, 0), editor.in_table(1, 1, 0)) |> ignore
  page.keys([left])
  assert_eq(editor.spot(), "[1,0 1,2]")
}

///|
/// The nodes that an assistive technology has: the role of each, that of its parent, its two numbers,
/// its label and its height.
fn RichPage::told(
  self : RichPage,
) -> Array[(Int32, Int32, (Int32, Int32), String, Float)] {
  let packet = self.driver.encode_ax_packet_v7(1U).unwrap()
  // As in `RichPage::listed`.
  let at = off => {
    for i in 0..<4; n = 0 {
      continue n | (packet[off + i].to_int() << (8 * i))
    } nobreak {
      n
    }
  }
  Array::makei(at(16), i => {
    let node = 32 + i * 72
    let from = at(20) + at(node + 32)
    let label = Array::makei(at(node + 36), i => {
      let unit = packet[from + 2 * i].to_int() |
        (packet[from + 2 * i + 1].to_int() << 8)
      unit.unsafe_to_char()
    })
    let parent = at(node + 8)
    (
      at(node + 12),
      if parent < 0 {
        -1
      } else {
        at(32 + parent * 72 + 12)
      },
      (at(node + 60), at(node + 64)),
      String::from_array(label),
      Float::reinterpret_from_int(at(node + 28)),
    )
  })
}

///|
test "a screen reader has the table with its rows and cells, wherever it is scrolled to" {
  let page = RichPage("ab\n\n\{grid_text(40, 3)}\n\ncd", height=200.0)
  let (table, row, header, cell) = (38, 39, 40, 42)
  let mut last = 0
  for _ in 0..<10 {
    let nodes = page.told()
    let of = (role : Int32) => nodes.filter(node => node.0 == role)
    // No row of the list, which would count those of the table, and no box without a meaning.
    assert_eq(of(7).length(), 0)
    assert_true(of(1).length() < 5)
    assert_eq(of(table).map(node => node.2), [(40, 3)])
    let rows = of(row)
    assert_true(rows.length() > 4)
    assert_true(rows.iter().all(node => node.1 == table))
    let sum = rows.fold(init=(0.0 : Float), (sum, node) => sum + node.4)
    assert_true((sum - of(table)[0].4).abs() < 0.1)
    // Each cell is in a row, under its own place, and none became a group.
    let cells = [..of(header), ..of(cell)]
    assert_eq(cells.length(), rows.length() * 3)
    for node in cells {
      let (_, parent, (r, c), label, _) = node
      assert_eq(parent, row)
      assert_eq(label, "r\{r - 1}c\{c - 1}")
      assert_eq(node.0 == header, r == 1)
    }
    last = rows[rows.length() - 1].2.0
    page.driver.push_scroll(100.0, 100.0, 0.0, 150.0) |> ignore
    page.driver.frame_ext(page.shaper, viewport_w=480.0, viewport_h=640.0)
    |> ignore
  }
  assert_eq(last, 40)
}

///|
test "a key in a cell measures the texts of its row, however many there are" {
  let counts = [(40, 5), (400, 5), (40, 30)].map(size => {
    let page = RichPage(grid_text(size.0, size.1), height=400.0)
    let { editor, driver, .. } = page
    page.click((0, 0))
    let at = editor.in_table(3, 1, 4)
    editor.select(at, at) |> ignore
    page.frame()
    page.type_text("x")
    driver.scene().reset_measure_cache_stats()
    page.type_text("x")
    driver.scene().measure_cache_stats().1
  })
  assert_eq(counts, [counts[0], counts[0], counts[0]])
  assert_true(counts[0] > 0 && counts[0] < 60)
}

///|
/// The left edge of a cell in each row of the table that has nodes, by its row.
fn RichPage::lefts(self : RichPage, column : Int32) -> Array[(Int32, Float)] {
  let { doc, view, .. } = self.editor
  let out = []
  for id, node in view.unwrap().rows.leaves {
    if doc.cell(id) is Some((_, row, at)) && at == column {
      out.push((row, self.driver.scene().abs_rect(node).unwrap().x))
    }
  }
  out.sort()
  out
}

///|
test "all rows of a wide table scroll sideways as one, and so do those that come later" {
  for is_rtl in [false, true] {
    let page = RichPage(grid_text(60, 8), height=200.0)
    if is_rtl {
      page.driver.bind_direction(page.field.scope(), () => Rtl)
      page.frame()
    }
    let at = page.lefts(1)
    let start = at[0].1
    assert_true(at.length() > 4)
    assert_true(at.iter().all(row => row.1 == start))
    let by : Float = if is_rtl { -90.0 } else { 90.0 }
    page.driver.push_scroll(100.0, 100.0, by, 0.0) |> ignore
    page.frame()
    let moved = page.lefts(1)
    assert_true(moved.iter().all(row => row.1 == start - by))
    // The rows that come into sight are there with the first frame that has them.
    let mut last = moved[moved.length() - 1].0
    for _ in 0..<8 {
      page.driver.push_scroll(100.0, 100.0, 0.0, 250.0) |> ignore
      page.driver.frame_ext(page.shaper, viewport_w=480.0, viewport_h=640.0)
      |> ignore
      let now = page.lefts(1)
      assert_true(now.iter().all(row => row.1 == start - by))
      last = now[now.length() - 1].0
    }
    assert_true(last > 40)
  }
}

///|
test "a drag of the line after a cell makes its column wider in every row, as one step" {
  for is_rtl in [false, true] {
    let page = RichPage(grid_text(5, 3))
    if is_rtl {
      page.driver.bind_direction(page.field.scope(), () => Rtl)
      page.frame()
    }
    let { editor, .. } = page
    editor.select(editor.in_table(4, 2, 1), editor.in_table(4, 2, 1)) |> ignore
    page.frame()
    let caret = editor.spot()
    let rect = (column : Int32) => {
      let node = page.editor.view.unwrap().rows.leaves[editor.in_table(
          2, column, 0,
        ).text]
      page.driver.scene().abs_rect(node).unwrap()
    }
    // The text of a cell has 12 on each side, and what grows is that.
    let width = () => (rect(0).w + 24.0).round()
    let widths = () => {
      guard editor.doc.block(0).unwrap().body is Table(table) else { return [] }
      table.columns.iter().map(column => column.width).collect()
    }
    let before = width()
    let out : Float = if is_rtl { -1.0 } else { 1.0 }
    let x = if is_rtl { rect(0).x - 12.5 } else { rect(1).x - 12.5 }
    let y = rect(0).y + 5.0
    let push = (by : Float, phase) => {
      page.driver.push_pointer(x + by * out, y, phase, now_ns=page.now_ns)
      page.frame()
    }
    push(0.0, Down)
    push(30.0, Move)
    assert_eq(width(), before + 30.0)
    let at = page.lefts(1)
    assert_true(at.length() == 5 && at.iter().all(row => row.1 == at[0].1))
    // It is only seen until the release, and nothing is left of it when the drag ends otherwise.
    assert_eq(widths(), [None, None, None])
    push(30.0, Cancel)
    assert_eq(width(), before)
    push(0.0, Down)
    push(-400.0, Move)
    assert_eq(width(), 48.0)
    push(0.0, Move)
    push(0.0, Up)
    assert_eq(widths(), [None, None, None])
    assert_false(editor.can_undo())
    push(0.0, Down)
    push(10.0, Move)
    push(40.0, Move)
    push(40.0, Up)
    assert_eq(width(), before + 40.0)
    assert_eq(widths(), [Some((before + 40.0).to_int()), None, None])
    assert_eq(editor.spot(), caret)
    assert_true(editor.undo())
    assert_false(editor.can_undo())
    page.frame()
    assert_eq(width(), before)
    // The column goes while it is dragged.
    push(0.0, Down)
    push(20.0, Move)
    editor.select(editor.in_table(0, 0, 0), editor.in_table(0, 0, 0)) |> ignore
    assert_true(editor.run(Table(DeleteColumns)))
    page.frame()
    push(40.0, Up)
    assert_eq(widths(), [None, None])
    let grid = editor.view.unwrap().rows.grids.values().collect()[0]
    assert_true(grid.resized.peek() is None)
    // Who can only read selects there instead.
    page.locked.set(true)
    page.frame()
    let x = rect(0).x + (if is_rtl { -12.0 } else { rect(0).w + 11.0 })
    page.driver.push_pointer(x, y, Down, now_ns=page.now_ns)
    page.driver.push_pointer(x + 60.0 * out, y, Move, now_ns=page.now_ns)
    page.driver.push_pointer(x + 60.0 * out, y, Up, now_ns=page.now_ns)
    assert_eq(widths(), [None, None])
    assert_eq(editor.spot(), "[2,0 2,1]")
    // The lines that come back are those of the columns that are there now.
    page.locked.set(false)
    page.frame()
    editor.select(editor.in_table(0, 0, 0), editor.in_table(0, 0, 0)) |> ignore
    for _ in 0..<2 {
      assert_true(editor.run(Table(AddColumn(after=false))))
      page.frame()
    }
    page.locked.set(true)
    page.frame()
    page.locked.set(false)
    page.frame()
    let last = rect(2)
    let ids = () => {
      guard editor.doc.block(0).unwrap().body is Table(table) else { return [] }
      table.columns.iter().map(column => (column.id, column.width)).collect()
    }
    let third = ids()[2].0
    let x = if is_rtl { last.x - 12.5 } else { last.x + last.w + 11.5 }
    page.driver.push_pointer(x, y, Down, now_ns=page.now_ns)
    page.driver.push_pointer(x - 20.0 * out, y, Move, now_ns=page.now_ns)
    page.driver.push_pointer(x - 20.0 * out, y, Up, now_ns=page.now_ns)
    assert_eq(
      ids().filter(column => column.1 is Some(_)).map(column => column.0),
      [third],
    )
  }
}
