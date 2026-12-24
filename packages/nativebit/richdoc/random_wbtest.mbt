///|
/// Documents and slices from a seed, small enough that edits often meet.
priv struct Dice {
  rand : @random.Rand
  mut serial : UInt64
  /// Whether documents have tables.
  tables : Bool
}

///|
fn Dice::Dice(seed : UInt64, tables~ : Bool = true) -> Dice {
  // Ids of a site that no editor of these tests has.
  { rand: @random.Rand::pcg(seed, 7UL), serial: 9UL << 32, tables, }
}

///|
fn Dice::below(self : Dice, n : Int32) -> Int32 {
  self.rand.int(limit=n)
}

///|
fn[A] Dice::pick(self : Dice, from : Array[A]) -> A {
  from[self.below(from.length())]
}

///|
fn Dice::id(self : Dice) -> UInt64 {
  self.serial += 1UL
  self.serial
}

///|
fn Dice::style(self : Dice) -> Style {
  let mut style = plain_style
  if self.below(2) == 0 {
    return style
  }
  for mark in ([Bold, Italic, Underline, Strike, Code] : Array[Mark]) {
    if self.below(4) == 0 {
      style = style.with_mark(mark, true)
    }
  }
  if self.below(5) == 0 {
    style = { ..style, link: Link::new("https://example.com/a", title=""), }
  }
  if self.below(6) == 0 {
    style = { ..style, color: Some(Tone(Red)), }
  }
  if self.below(6) == 0 {
    style = {
      ..style,
      highlight: Some(Rgb({ r: b'\x10', g: b'\xF0', b: b'\x80', })),
    }
  }
  style
}

///|
fn Dice::word(self : Dice) -> String {
  self.pick([
    "a", "b ", "word", " two words ", "中文", "e\u{301}", "👩‍👩‍👧",
    "🇫🇷🇩🇪", "👍🏽", "\n", "**", "`", "# ", "- ", "1. ", "x*y_z",
    "가", "\t", ">", "&amp;", "<b>", "~~", "[a](b)", "\\", "|",
  ])
}

///|
fn Dice::inlines(self : Dice) -> Inlines {
  let out = InlinesBuilder()
  for _ in 0..<self.below(4) {
    if self.below(6) == 0 {
      let atom : Atom = if self.below(2) == 0 {
        Mention({ kind: "user", id: "7", label: "@ann", })
      } else {
        Picture(Picture::new("https://example.com/p.png", alt="pic"))
      }
      out.add(Inlines::atom(atom, style=self.style()), 0, 1)
    } else {
      out.add_text(self.word(), self.style())
    }
  }
  out.done()
}

///|
fn Dice::column(self : Dice) -> Column {
  {
    id: self.id(),
    align: self.pick([None, Some(Center), Some(Right)]),
    width: self.pick([None, Some(80)]),
  }
}

///|
fn Dice::table(self : Dice) -> Table {
  let wide = 1 + self.below(3)
  let rows = Array::makei(1 + self.below(3), _ => {
    id: self.id(),
    texts: ReadOnlyArray::from_array(Array::makei(wide, _ => self.inlines())),
  })
  Table::of(Array::makei(wide, _ => self.column()), rows, self.below(2) == 0)
}

///|
/// The table after something that a command can do to it.
fn Dice::changed(self : Dice, table : Table, text : () -> Inlines) -> Table {
  let columns = table.columns.iter().collect()
  let rows = table.rows.iter().collect()
  let i = self.below(rows.length())
  let k = self.below(columns.length())
  let each_row = (f : (Array[Inlines]) -> Unit) => {
    for i, row in rows {
      let texts = row.texts.iter().collect()
      f(texts)
      rows[i] = { ..row, texts: ReadOnlyArray::from_array(texts), }
    }
  }
  match self.below(12) {
    9 => rows.insert(self.below(rows.length()), rows.remove(i))
    10 => {
      let to = self.below(columns.length())
      columns.insert(to, columns.remove(k))
      each_row(texts => texts.insert(to, texts.remove(k)))
    }
    // Another table with one column and one row of this one.
    11 => {
      let new = self.table()
      let columns = [columns[k], ..new.columns.iter()]
      let kept = rows[i].texts[k]
      let rows = [rows[i], ..new.rows.iter()].mapi((i, row) => {
        let texts = columns.mapi((k, _) => {
          if i + k == 0 {
            kept
          } else {
            text()
          }
        })
        { ..row, texts: ReadOnlyArray::from_array(texts), }
      })
      return Table::of(columns, rows, new.header)
    }
    0 | 1 => {
      let filled = self.below(2) == 0
      let texts = columns.map(_ => if filled { text() } else { no_inlines })
      rows.insert(i + self.below(2), {
        id: self.id(),
        texts: ReadOnlyArray::from_array(texts),
      })
    }
    2 | 3 => {
      let k = k + self.below(2)
      columns.insert(k, self.column())
      let filled = self.below(2) == 0
      each_row(texts => {
        texts.insert(k, if filled { text() } else { no_inlines })
      })
    }
    4 | 5 => if rows.length() > 1 { ignore(rows.remove(i)) }
    6 | 7 =>
      if columns.length() > 1 {
        ignore(columns.remove(k))
        each_row(texts => ignore(texts.remove(k)))
      }
    _ => {
      columns[k] = { ..self.column(), id: columns[k].id, }
      return Table::of(columns, rows, self.below(2) == 0).with_text(
        i,
        k,
        text(),
      )
    }
  }
  Table::of(columns, rows, table.header)
}

///|
fn Dice::body(self : Dice) -> Body {
  if self.tables && self.below(6) == 0 {
    return Table(self.table())
  }
  match self.below(12) {
    0 | 1 => Heading(HeadingLevel::of(self.below(6) + 1), self.inlines())
    2 | 3 => Code(self.pick(["", "mbt"]), self.inlines().plain_text())
    4 => Divider
    5 => Picture(Picture::new("https://example.com/q.png", width=40))
    6 => Custom({ kind: "chart", data: "{}", text: "a chart", })
    _ => Paragraph(self.inlines())
  }
}

///|
fn Dice::marker(self : Dice) -> Marker {
  match self.below(4) {
    0 => Ordered(self.pick([1, 3]))
    1 => Task(self.below(2) == 0)
    _ => Bullet
  }
}

///|
/// Blocks that often go on in the containers of the one before.
fn Dice::blocks(self : Dice, count : Int32) -> Array[Block] {
  let out : Array[Block] = []
  let mut levels : Array[Level] = []
  for _ in 0..<count {
    levels = levels[:self.below(levels.length() + 1)].iter().collect()
    while levels.length() < 5 && self.below(2) == 0 {
      levels.push(
        match self.below(5) {
          0 => Quote(self.id())
          1 => Fold(self.id())
          _ => Item(self.id(), self.marker())
        },
      )
    }
    out.push(Block::new(self.body(), levels~, id=self.id()))
  }
  out
}

///|
fn Dice::document(self : Dice, count : Int32) -> Document {
  Document::new(self.blocks(count))
}

///|
/// A place of the document, sometimes one that is not.
fn Dice::pos(self : Dice, blocks : Blocks) -> Pos {
  let block = self.pick(blocks.list)
  if block.body is Table(table) && self.below(4) != 0 {
    let name = self.pick(table.names())
    let length = blocks.text(name).map_or(0, text => text.length())
    return { text: name, offset: self.below(length + 2) - self.below(2), }
  }
  { text: block.id, offset: self.below(block.extent() + 2) - self.below(2), }
}

///|
/// What must hold for the blocks of an editor after anything that happened to them.
fn check_blocks(blocks : Blocks) -> Unit raise {
  assert_true(!blocks.list.is_empty())
  assert_eq(blocks.index.length(), blocks.list.length())
  let mut cells = 0
  for i, block in blocks.list {
    assert_eq(blocks.find(block.id), Some(i))
    assert_true(block.id != 0UL)
    assert_true(block.levels.length() <= max_levels)
    match block.body {
      Paragraph(text) | Heading(_, text) => check_inlines(text)
      Code(_, code) => assert_eq(clean(code), code)
      Table(table) => {
        assert_true(table.columns.length() is (1..<=64))
        assert_true(!table.rows.is_empty())
        assert_true(table.columns.iter().all(column => column.id != 0UL))
        for r, row in table.rows {
          assert_true(row.id != 0UL)
          assert_eq(row.texts.length(), table.columns.length())
          for c, text in row.texts {
            check_inlines(text)
            assert_eq(
              blocks.cells.get(table.cell(r, c)),
              Some((block.id, r, c)),
            )
            cells += 1
          }
        }
      }
      _ => ()
    }
  }
  // So no two of them have one name either.
  assert_eq(blocks.cells.length(), cells)
}

///|
/// The one form that a text has.
fn check_inlines(text : Inlines) -> Unit raise {
  let mut at = 0
  let mut before : Run? = None
  for run in text.runs {
    assert_eq(run.start, at)
    assert_true(run.end > run.start)
    assert_true(!splits_pair(text.text, run.end))
    if run.atom is Some(_) {
      assert_eq(text.text[run.start:run.end].to_owned(), "\u{FFFC}")
      assert_eq(run.end, run.start + 1)
    } else {
      let part = text.text[run.start:run.end].to_owned()
      assert_eq(clean(part), part)
      if before is Some(before) && before.atom is None {
        assert_true(before.style != run.style)
      }
    }
    at = run.end
    before = Some(run)
  }
  assert_eq(at, text.text.length())
}
