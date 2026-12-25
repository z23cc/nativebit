///|
/// A document as the one line that an edit reads: the opening mark of a block, then its units. This
/// is how the tests say what an edit is to do, without `apply` and `map`.
#derive(Eq, Debug)
priv enum Cell {
  Open(Block)
  Unit(Int32, Style, Atom?)
}

///|
fn cells(blocks : ArrayView[Block]) -> Array[Cell] {
  let out = []
  for block in blocks {
    out.push(Cell::Open(block.mark()))
    if block.body.inlines() is Some(text) {
      out.append(units(text))
    }
  }
  out
}

///|
fn units(text : Inlines) -> Array[Cell] {
  let out = []
  for run in text.runs {
    for i in run.start..<run.end {
      out.push(Unit(text.text.code_unit_at(i).to_int(), run.style, run.atom))
    }
  }
  out
}

///|
fn slice_cells(slice : Slice) -> Array[Cell] {
  let out = units(slice.head)
  out.append(cells(slice.blocks[:]))
  out
}

///|
/// Where the opening mark of block `i` is in the line.
fn open_at(blocks : ArrayView[Block], i : Int32) -> Int32 {
  cells(blocks[:i]).length()
}

///|
fn index_of(blocks : ArrayView[Block], id : UInt64) -> Int32 raise {
  guard blocks.search_by(b => b.id == id) is Some(i) else {
    fail("no block \{id}")
  }
  i
}

///|
fn gap_at(blocks : ArrayView[Block], gap : Gap) -> Int32 raise {
  match gap {
    End => cells(blocks).length()
    Before(id) => open_at(blocks, index_of(blocks, id))
    At(pos) => pos_at(blocks, pos)
  }
}

///|
fn pos_at(blocks : ArrayView[Block], pos : Pos) -> Int32 raise {
  let i = index_of(blocks, pos.text)
  assert_true(pos.offset >= 0 && pos.offset <= blocks[i].extent())
  open_at(blocks, i) +
  (if blocks[i].body.is_text() { 1 } else { 0 }) +
  pos.offset
}

///|
fn random_gap(dice : Dice, blocks : Blocks) -> Gap {
  match dice.below(5) {
    0 => blocks.boundary(dice.below(blocks.list.length() + 1))
    _ => {
      let pos = dice.pos(blocks)
      if blocks.cells.contains(pos.text) {
        At(pos)
      } else {
        blocks.gap(pos).unwrap_or(End)
      }
    }
  }
}

///|
fn random_slice(dice : Dice, blocks : Blocks, from : Gap) -> Slice {
  let head = if from is At(_) || dice.below(8) == 0 {
    dice.inlines()
  } else {
    no_inlines
  }
  let come = if dice.below(2) == 0 { [] } else { dice.blocks(dice.below(3)) }
  // Some of the blocks that are there again, which is right when they are removed.
  if dice.below(3) == 0 {
    let at = dice.below(blocks.list.length())
    let to = (at + dice.below(3)).min(blocks.list.length())
    come.append(blocks.list[at:to].iter().collect())
  }
  { ..no_slice, head, blocks: ReadOnlyArray::from_array(come), }
}

///|
test "an edit does to the line what it says, and its inverse takes it back" {
  let dice = Dice(1UL)
  let mut made = 0
  let mut in_cell = 0
  for _ in 0..<6000 {
    let document = dice.document(1 + dice.below(6))
    let blocks = Blocks(document)
    let from = random_gap(dice, blocks)
    let to = if from is At({ text, offset, }) && blocks.cells.contains(text) {
      At({ text, offset: offset + dice.below(3), })
    } else if dice.below(4) == 0 {
      from
    } else {
      random_gap(dice, blocks)
    }
    let inserted = random_slice(dice, blocks, from)
    let old = blocks.list.copy()
    guard blocks.fit(from, to, inserted) is Some(edit) else {
      assert_eq(blocks.list, old)
      continue
    }
    made += 1
    if edit.from is At(pos) && blocks.cells.contains(pos.text) {
      in_cell += 1
      check_in_cell(blocks, edit, pos)
      continue
    }
    let start = gap_at(old, edit.from)
    let end = gap_at(old, edit.to)
    let line = cells(old)
    assert_eq(slice_cells(edit.removed), line[start:end].iter().collect())
    let splice = blocks.apply(edit)
    check_blocks(blocks)
    let come = slice_cells(edit.inserted)
    let expected = line[:start].iter().collect()
    expected.append(come)
    expected.append(line[end:].iter().collect())
    assert_eq(cells(blocks.list), expected)
    // The splice says what happened to the list.
    let list = old[:splice.at].iter().collect()
    assert_eq(
      old[splice.at:splice.at + splice.gone.length()].iter().collect(),
      splice.gone,
    )
    list.append(splice.come)
    list.append(old[splice.at + splice.gone.length():].iter().collect())
    assert_eq(list, blocks.list)
    check_mapping(dice, edit, old, blocks, start, end, come.length())
    check_kept(edit, old, blocks.list)
    let back = edit.inverse()
    let fit = must_fit(blocks, back.from, back.to, back.inserted)
    assert_eq({ ..fit, near: back.near, }, back)
    ignore(blocks.apply(fit))
    assert_eq(blocks.list, old)
    check_blocks(blocks)
  }
  // Else the test would look at nothing.
  assert_true(made > 2000)
  assert_true(in_cell > 100)
}

///|
/// Makes an edit in a cell and takes it back. It changes the units of that text and nothing else.
fn check_in_cell(blocks : Blocks, edit : Edit, pos : Pos) -> Unit raise {
  let old = blocks.list.copy()
  guard blocks.text(pos.text) is Some(text) && edit.to is At(to) else {
    fail("no text")
  }
  assert_eq(to.text, pos.text)
  let expected = units(text)[:pos.offset].iter().collect()
  expected.append(units(edit.inserted.head))
  expected.append(units(text)[to.offset:].iter().collect())
  blocks.make(edit)
  check_blocks(blocks)
  assert_eq(units(blocks.text(pos.text).unwrap()), expected)
  for i, block in old {
    guard blocks.list[i].body is Table(now) && block.body is Table(was) else {
      assert_eq(blocks.list[i], block)
      continue
    }
    for k, name in was.names() {
      assert_eq(now.names()[k], name)
      if name != pos.text {
        let (row, column) = was.find(name).unwrap()
        assert_eq(now.text(row, column), was.text(row, column))
      }
    }
  }
  blocks.make(edit.inverse())
  assert_eq(blocks.list, old)
}

///|
/// A place outside of what was removed is still between the same two units. Another one that kept
/// its text is where it was in it, and any other is somewhere in what came.
fn check_mapping(
  dice : Dice,
  edit : Edit,
  old : Array[Block],
  blocks : Blocks,
  start : Int32,
  end : Int32,
  come : Int32,
) -> Unit raise {
  let grow = come - (end - start)
  for _ in 0..<8 {
    let i = dice.below(old.length())
    let block = old[i]
    let pos : Pos = {
      text: block.id,
      offset: align_down(block.body.raw_text(), dice.below(block.extent() + 1)),
    }
    let pos = if block.body.is_text() {
      pos
    } else {
      { ..pos, offset: dice.below(2), }
    }
    let at = pos_at(old, pos)
    let open = open_at(old, i)
    for after in [false, true] {
      let now = edit.map(pos, after~)
      let there = pos_at(blocks.list, now)
      let new = blocks.list[index_of(blocks.list, now.text)]
      if !block.body.is_text() && (open < start || open >= end) {
        assert_eq(now, pos)
      } else if at < start {
        assert_eq(there, at)
      } else if at > end {
        assert_eq(there, at + grow)
      } else if edit.removed.blocks.iter().find_first(b => b.id == pos.text)
        is Some(a) &&
        edit.inserted.blocks.iter().find_first(b => b.id == pos.text) is Some(b) &&
        a.body.raw_text() == b.body.raw_text() &&
        a.body.is_text() == b.body.is_text() {
        assert_eq(now, pos)
      } else if start == end && edit.from is At(_) && edit.to is At(_) {
        assert_eq(there, if after { start + come } else { start })
      } else {
        // The start of the block that is there now is one behind its mark.
        assert_true(there >= start && there <= start + come + 1)
        if edit.from == At(pos) {
          assert_eq(there, start)
        }
        if edit.to == At(pos) {
          assert_eq(there, start + come)
        }
      }
      assert_eq(align_down(new.body.raw_text(), now.offset), now.offset) catch {
        e => if new.body.is_text() { raise e }
      }
    }
  }
}

///|
/// What an edit says is kept is the same text there, in one place, and all that is outside of the
/// edit is kept.
fn check_kept(
  edit : Edit,
  old : Array[Block],
  now : Array[Block],
) -> Unit raise {
  let kept = edit.kept()
  let taken : Map[(UInt64, Int32), Unit] = Map([])
  let mut lost = 0
  for block in old {
    let mut at = 0
    for part in kept.find(block.id, 0, block.extent()) {
      let (from, to, pos) = part
      assert_true(from >= at && to > from && to <= block.extent())
      lost += from - at
      at = to
      let there = now[index_of(now, pos.text)]
      assert_true(there.body.is_text() == block.body.is_text())
      assert_true(pos.offset + to - from <= there.extent())
      for i in 0..<(to - from) {
        // A place beside it stays there.
        let beside = (at : Int32, after : Bool) => {
          edit.map({ text: block.id, offset: from + at, }, after~)
        }
        // At its start and end the edit says where it is.
        let is_edge = (at : Int32) => {
          let gap = At({ text: block.id, offset: from + at, })
          gap == edit.from || gap == edit.to
        }
        if !is_edge(i) {
          assert_eq(beside(i, true), { ..pos, offset: pos.offset + i, })
        }
        if !is_edge(i + 1) {
          let behind = { ..pos, offset: pos.offset + i + 1, }
          assert_eq(beside(i + 1, false), behind)
        }
        let unit = (pos.text, pos.offset + i)
        assert_true(!taken.contains(unit))
        taken[unit] = ()
        if block.body.is_text() {
          assert_eq(
            block.body.raw_text().code_unit_at(from + i),
            there.body.raw_text().code_unit_at(pos.offset + i),
          )
        }
      }
    }
    lost += block.extent() - at
  }
  let removed = edit.removed.blocks
    .iter()
    .fold(init=edit.removed.head.length(), (n, block) => n + block.extent())
  assert_true(lost <= removed)
}

///|
/// All texts of so many letters, or fewer.
fn short_texts(length : Int32) -> Array[String] {
  let out = [""]
  let mut from = 0
  for _ in 0..<length {
    let to = out.length()
    for i in from..<to {
      out.push("\{out[i]}a")
      out.push("\{out[i]}b")
    }
    from = to
  }
  out
}

///|
test "places keep their order in an edit" {
  let in_order = (was : (String, String?), now : (String, String?)) => {
    let list = [paragraph(1UL, was.0)]
    if was.1 is Some(text) {
      list.push(paragraph(2UL, text))
    }
    let blocks = Blocks(Document::new(list))
    let last = list[list.length() - 1]
    let edit = must_fit(
      blocks,
      At({ text: 1UL, offset: 0, }),
      At({ text: last.id, offset: last.extent(), }),
      {
        ..no_slice,
        head: Inlines::new(now.0),
        blocks: match now.1 {
          Some(text) => [paragraph(3UL, text)]
          None => []
        },
      },
    )
    let places : Array[Pos] = []
    for block in list {
      for offset in 0..<=block.extent() {
        places.push({ text: block.id, offset, })
      }
    }
    ignore(blocks.apply(edit))
    let mut before = (0, 0)
    let mut before_after = (0, 0)
    for pos in places {
      let at = (after : Bool) => {
        let now = edit.map(pos, after~)
        (index_of(blocks.list, now.text), now.offset)
      }
      let (a, b) = (at(false), at(true))
      let what = "\{was.0}/\{was.1.unwrap_or("-")} -> \{now.0}/\{now.1.unwrap_or("-")} at \{pos.text}:\{pos.offset}"
      assert_true(before <= a && before_after <= b && a <= b, msg=what)
      before = a
      before_after = b
    }
  }
  let texts = short_texts(5)
  for was in texts {
    for now in texts {
      in_order((was, None), (now, None))
    }
  }
  let texts = short_texts(2)
  let ends = [None, ..texts.map(text => Some(text))]
  for a in texts {
    for b in ends {
      for c in texts {
        for d in ends {
          in_order((a, b), (c, d))
        }
      }
    }
  }
}

///|
test "a place in a block that went whole goes where its neighbours meet" {
  // From code over a picture and a paragraph into text that comes to the code without its mark.
  let bold = { ..plain_style, bold: true, }
  let blocks = Blocks(
    Document::new([
      Block::new(Code("", "abc"), id=1UL),
      Block::new(Divider, id=2UL),
      paragraph(3UL, "gone"),
      Block::new(Paragraph(Inlines::new("defg", style=bold)), id=4UL),
    ]),
  )
  let edit = must_fit(
    blocks,
    At({ text: 1UL, offset: 1, }),
    At({ text: 4UL, offset: 4, }),
    Slice::text(Inlines::new("fg")),
  )
  let join : Pos = { text: 1UL, offset: 1, }
  for
    pos in (
      [
        { text: 1UL, offset: 2, },
        { text: 2UL, offset: 0, },
        { text: 2UL, offset: 1, },
        { text: 3UL, offset: 2, },
        { text: 4UL, offset: 1, },
      ] : Array[Pos]) {
    assert_eq(edit.map(pos, after=false), join)
    assert_eq(edit.map(pos, after=true), join)
  }
}

///|
fn paragraph(id : UInt64, text : String, levels~ : Array[Level] = []) -> Block {
  Block::new(Paragraph(Inlines::new(text)), levels~, id~)
}

///|
fn must_fit(
  blocks : Blocks,
  from : Gap,
  to : Gap,
  inserted : Slice,
) -> Edit raise {
  guard blocks.fit(from, to, inserted) is Some(edit) else { fail("refused") }
  edit
}

///|
test "an edit that no document could take is refused" {
  let blocks = Blocks(
    Document::new([
      paragraph(1UL, "one"),
      Block::new(Divider, id=2UL),
      paragraph(3UL, "three"),
    ]),
  )
  let one : Array[(Gap, Gap, Slice)] = [
    (Before(9UL), End, no_slice),
    (At({ text: 1UL, offset: 4, }), End, no_slice),
    (At({ text: 2UL, offset: 0, }), End, no_slice),
    (Before(3UL), Before(1UL), no_slice),
    (At({ text: 1UL, offset: 2, }), At({ text: 1UL, offset: 1, }), no_slice),
    (End, End, { ..no_slice, blocks: [paragraph(1UL, "twice")], }),
    (End, End, { ..no_slice, blocks: [paragraph(0UL, "no id")], }),
    (
      End,
      End,
      { ..no_slice, blocks: [paragraph(7UL, ""), paragraph(7UL, "")], },
    ),
    (End, End, Slice::text(Inlines::new("no block to hold it"))),
  ]
  for case in one {
    assert_true(blocks.fit(case.0, case.1, case.2) is None)
  }
}

///|
test "what comes into code is plain, and nothing comes into an atom" {
  let bold = Inlines::new("bold", style={ ..plain_style, bold: true, })
  let blocks = Blocks(
    Document::new([
      Block::new(Code("mbt", "let"), id=1UL),
      Block::new(Paragraph(bold), id=2UL),
    ]),
  )
  // Joining the two takes the style off, and taking it back brings it back.
  let edit = must_fit(
    blocks,
    At({ text: 1UL, offset: 3, }),
    At({ text: 2UL, offset: 0, }),
    no_slice,
  )
  ignore(blocks.apply(edit))
  assert_eq(blocks.list.length(), 1)
  assert_eq(blocks.list[0].body, Code("mbt", "letbold"))
  ignore(blocks.apply(edit.inverse()))
  assert_eq(blocks.list[1].body, Paragraph(bold))
  // A divider in the middle of a text parts it.
  ignore(
    blocks.apply(
      must_fit(
        blocks,
        At({ text: 1UL, offset: 1, }),
        At({ text: 2UL, offset: 2, }),
        { ..no_slice, blocks: [Block::new(Divider, id=5UL)], },
      ),
    ),
  )
  assert_eq(blocks.list.map(b => b.body), [
    Code("mbt", "l"),
    Divider,
    Paragraph(Inlines::new("ld", style={ ..plain_style, bold: true, })),
  ])
}

///|
test "the last block of a document goes to an empty paragraph" {
  let blocks = Blocks(Document::new([Block::new(Divider, id=4UL)]))
  ignore(blocks.apply(must_fit(blocks, Before(4UL), End, no_slice)))
  assert_eq(blocks.list, [paragraph(4UL, "")])
}

///|
test "levels, heads and numbers" {
  let item = (id : UInt64, marker : Marker) => Level::Item(id, marker)
  let one = Marker::Ordered(1)
  let blocks = Blocks(
    Document::new([
      paragraph(1UL, "", levels=[item(20UL, one)]),
      paragraph(2UL, "", levels=[item(20UL, one), item(21UL, Bullet)]),
      paragraph(3UL, "", levels=[item(20UL, one)]),
      paragraph(4UL, "", levels=[item(22UL, one)]),
      paragraph(5UL, "", levels=[item(23UL, Ordered(5))]),
      paragraph(6UL, "", levels=[item(24UL, Bullet)]),
      paragraph(7UL, "", levels=[item(25UL, one)]),
      paragraph(8UL, ""),
      paragraph(9UL, "", levels=[item(26UL, one)]),
    ]),
  )
  let out = blocks.outline(0, 9)
  let last = (levels : Array[OutlineLevel]) => {
    match levels.last() {
      Some(level) => (level.first, level.number)
      None => (false, -1)
    }
  }
  assert_eq(out.map(last), [
    (true, 1),
    (true, 0),
    (false, 1),
    (true, 2),
    (true, 5),
    (true, 0),
    (true, 1),
    (false, -1),
    (true, 1),
  ])
  // A part of it is what the whole says there.
  for from in 0..<9 {
    for to in from..<=9 {
      assert_eq(blocks.outline(from, to), out[from:to].iter().collect())
    }
  }
}

///|
test "the head of an item says what its marker is" {
  // Two peers ticked and split an item at the same time.
  let blocks = Blocks(
    Document::new([
      paragraph(1UL, "head", levels=[Item(20UL, Task(true))]),
      paragraph(2UL, "more", levels=[Item(20UL, Task(false))]),
    ]),
  )
  let task = (i : Int32) => blocks.outline(i, i + 1)[0][0]
  assert_eq(task(1).level, Item(20UL, Task(true)))
  assert_true(!task(1).first)
  ignore(blocks.apply(must_fit(blocks, Before(1UL), Before(2UL), no_slice)))
  assert_eq(task(0).level, Item(20UL, Task(false)))
  assert_true(task(0).first)
}

///|
test "two stretches of one item are one again when what parts them goes" {
  let levels : Array[Level] = [Item(20UL, Ordered(1))]
  let blocks = Blocks(
    Document::new([
      paragraph(1UL, "a", levels~),
      paragraph(2UL, "between"),
      paragraph(3UL, "b", levels~),
    ]),
  )
  let heads = () => {
    blocks
    .outline(0, blocks.list.length())
    .map(l => l.map(l => (l.first, l.number)))
  }
  assert_eq(heads(), [[(true, 1)], [], [(true, 1)]])
  ignore(blocks.apply(must_fit(blocks, Before(2UL), Before(3UL), no_slice)))
  assert_eq(heads(), [[(true, 1)], [(false, 1)]])
}

///|
test "repeated outline reads resume near the selected list item" {
  let blocks = Blocks(
    Document::new(
      Array::makei(4096, i => {
        paragraph(i.to_uint64() + 1UL, "item", levels=[
          Item(i.to_uint64() + 5000UL, Ordered(1)),
        ])
      }),
    ),
  )
  let first = blocks.outline(4095, 4096)
  assert_eq(first[0][0].number, 4096)
  first[0].clear()
  assert_eq(4096 - blocks.outline_start(4095), 64)
  assert_eq(blocks.outline(4095, 4096)[0][0].number, 4096)
  ignore(blocks.apply(must_fit(blocks, Before(1UL), Before(2UL), no_slice)))
  assert_eq(blocks.outline(4094, 4095)[0][0].number, 4095)
}
