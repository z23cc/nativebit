///|
/// The rows of a view that knows only what an `Update` says.
priv struct Mirror {
  mut rows : Array[(Block, Array[OutlineLevel])]
}

///|
fn Mirror::Mirror(editor : Editor) -> Mirror {
  { rows: rows_of(editor), }
}

///|
fn rows_of(editor : Editor) -> Array[(Block, Array[OutlineLevel])] {
  let outline = editor.outline(0, editor.count())
  editor.blocks.list.mapi((i, block) => (block, outline[i]))
}

///|
/// Follows the update, and is then what the editor has.
fn Mirror::follow(
  self : Mirror,
  editor : Editor,
  update : Update,
) -> Unit raise {
  // The edits carry each place to one that is in the document.
  let check = (text : UInt64, extent : Int32) => {
    for offset in 0..<=extent {
      for after in [false, true] {
        let pos = update.edits.fold(init={ text, offset, }, (pos, edit) => {
          edit.map(pos, after~)
        })
        let extent = match editor.blocks.text(pos.text) {
          Some(text) => Some(text.length())
          None => editor.blocks.find(pos.text).map(_ => 1)
        }
        assert_true(
          extent is Some(extent) && pos.offset >= 0 && pos.offset <= extent,
          msg="\{text}:\{offset} is at \{pos.text}:\{pos.offset}",
        )
      }
    }
  }
  for row in self.rows {
    check(row.0.id, row.0.extent())
    if row.0.body is Table(table) {
      for name in table.names() {
        let (row, column) = table.find(name).unwrap()
        check(name, table.text(row, column).unwrap().length())
      }
    }
  }
  let rows : Array[(Block, Array[OutlineLevel])?] = self.rows.map(row => {
    Some(row)
  })
  for splice in update.splices {
    let (at, gone, come) = splice
    let after = rows[at + gone:].iter().collect()
    rows.truncate(at)
    for _ in 0..<come {
      rows.push(None)
    }
    rows.append(after)
  }
  assert_eq(rows.length(), editor.count())
  let changed : Map[UInt64, Unit] = Map([])
  for id in update.changed {
    changed[id] = ()
    assert_true(editor.index_of(id) is Some(_))
  }
  let next = []
  for i, row in rows {
    let outline = () => editor.outline(i, i + 1)[0]
    match row {
      None => next.push((editor.blocks.list[i], outline()))
      Some((block, levels)) => {
        let block = if changed.contains(block.id) {
          editor.blocks.list[i]
        } else {
          block
        }
        let levels = if update.context is Some((from, to)) &&
          i >= from &&
          i < to {
          outline()
        } else {
          levels
        }
        next.push((block, levels))
      }
    }
  }
  self.rows = next
  assert_eq(self.rows, rows_of(editor))
}

///|
fn check_selection(editor : Editor) -> Unit raise {
  let blocks = editor.blocks
  let check = (pos : Pos) => {
    guard blocks.holder(pos.text) is Some(i) else { fail("no block") }
    match blocks.text(pos.text) {
      Some(text) => {
        assert_true(pos.offset >= 0 && pos.offset <= text.length())
        assert_true(!splits_pair(text.text, pos.offset))
      }
      None => assert_true(pos.offset is (0 | 1))
    }
    i
  }
  assert_true(editor.whole is None)
  match editor.state.selection {
    Atom(id) =>
      assert_true(blocks.find(id) is Some(i) && !blocks.list[i].body.is_text())
    Range(a, b) => {
      let i = check(a)
      ignore(check(b))
      if a == b {
        assert_true(blocks.text(a.text) is Some(_))
      }
      // Both ends are in one table or none is in one.
      let cell = (pos : Pos) => blocks.cells.get(pos.text).map(cell => cell.0)
      assert_eq(cell(a), cell(b))
      ignore(i)
    }
  }
  assert_eq(blocks.settled(editor.state.selection), editor.state.selection)
  if editor.composition() is Some((from, to)) {
    assert_eq(check(from), check(to))
    assert_true(from.offset <= to.offset)
  }
}

///|
/// Up to three stretches that do not overlap, in any order.
fn random_places(dice : Dice, blocks : Blocks) -> Array[(Pos, Pos)] {
  let ends = []
  for _ in 0..<(2 + dice.below(2) * 2 + dice.below(2) * 2) {
    let pos = dice.pos(blocks)
    let i = blocks.find(pos.text).unwrap_or(0)
    ends.push((i, blocks.settle_pos(i, pos, Exact).offset))
  }
  ends.sort()
  let pos = (at : (Int32, Int32)) => {
    ({ text: blocks.list[at.0].id, offset: at.1, } : Pos)
  }
  let out = []
  for i = 0; i < ends.length(); i = i + 2 {
    // Between two that touch would be a third edit at one place.
    if i > 0 && ends[i] == ends[i - 1] {
      continue
    }
    out.push((pos(ends[i]), pos(ends[i + 1])))
  }
  let first = dice.below(out.length())
  out.swap(0, first)
  out
}

///|
/// The units of all text in the blocks. What is in `places` is left out, and `text` comes at the
/// first of them.
fn units_of(
  blocks : Blocks,
  places : Array[(Pos, Pos)],
  text : String,
) -> Array[Int32] {
  let out = []
  let put = () => {
    for i in 0..<text.length() {
      out.push(text.code_unit_at(i).to_int())
    }
  }
  let order = (pos : Pos) => (blocks.find(pos.text).unwrap_or(0), pos.offset)
  for i, block in blocks.list {
    let raw = if block.body.is_text() { block.body.raw_text() } else { "" }
    let first = places
      .get(0)
      .bind(place => {
        if place.0.text == block.id {
          Some(place.0.offset.min(raw.length()))
        } else {
          None
        }
      })
    for at in 0..<=raw.length() {
      if first == Some(at) {
        put()
      }
      let gone = places
        .iter()
        .any(place => order(place.0) <= (i, at) && (i, at) < order(place.1))
      if at < raw.length() && !gone {
        out.push(raw.code_unit_at(at).to_int())
      }
    }
  }
  out
}

///|
test "what a host puts in takes exactly the places it is for" {
  let dice = Dice(77UL)
  let mut apart = 0
  for turn in 0..<4000 {
    let editor = Editor::new(dice.document(1 + dice.below(5)), site=3U)
    random_select(dice, editor)
    let composes = dice.below(4) == 0
    if composes {
      ignore(editor.compose("ni", caret=(1, 1), at_ms=0UL))
    }
    let places = random_places(dice, editor.blocks)
    if places.length() > 1 {
      apart += 1
    }
    let text = dice.pick(["", "x", "two words", "\u{301}", "🌈"])
    let expected = units_of(editor.blocks, places, text)
    let has_code = editor.blocks.list.iter().any(b => b.body is Code(_, _))
    let compose = if dice.below(3) == 0 {
      Some((0, dice.below(3)))
    } else {
      None
    }
    let was = (editor.blocks.list.copy(), editor.selection())
    let mirror = Mirror(editor)
    let peer = Editor::new(editor.document(), site=4U)
    guard editor.replace(places, text, compose?, at_ms=10UL) is Some(update) else {
      fail("refused")
    }
    mirror.follow(editor, update)
    check_blocks(editor.blocks)
    check_selection(editor)
    assert_eq(editor.is_composing(), compose is Some(_) && !text.is_empty())
    // Code has the labels of atoms, which is not what this is about.
    if !has_code {
      assert_eq(units_of(editor.blocks, [], ""), expected)
    }
    guard update.placed is Some((start, made)) else { fail("no place") }
    assert_eq(made, update.edits.length())
    let i = editor.blocks.find(start.text).unwrap()
    let end = start.offset + text.length()
    assert_eq(
      editor.blocks.list[i].body.raw_text()[start.offset:end].to_owned(),
      text,
    )
    let now = editor.selection()
    if compose is None {
      let caret : Pos = { ..start, offset: end, }
      assert_eq(now, editor.blocks.settled(Range(caret, caret)))
    }
    if !update.edits.is_empty() {
      assert_true(peer.apply_remote(update.edits) is Some(_))
      assert_eq(peer.document(), editor.document())
      // It is one step, and a composition before it is another.
      editor.end_compose()
      let entries = editor.undos.length()
      if entries > 0 {
        let after = editor.blocks.list.copy()
        ignore(editor.undo())
        assert_eq((turn, editor.blocks.list.copy()), (turn, was.0))
        assert_eq(editor.selection(), was.1)
        if compose is None {
          ignore(editor.redo())
          assert_eq(editor.blocks.list, after)
          assert_eq(editor.selection(), now)
        }
      }
    }
  }
  assert_true(apart > 1000)
}

///|
fn random_command(
  dice : Dice,
  editor : Editor,
  text~ : () -> Inlines = () => dice.inlines(),
) -> Command {
  if dice.below(6) == 0 {
    // What changes a table.
    let tables = editor.blocks.list.filter(block => block.body is Table(_))
    if !tables.is_empty() && dice.pick(tables) is { id, body: Table(table), .. } {
      return if dice.below(2) == 0 {
        SetBody(id, Table(dice.changed(table, text)))
      } else {
        Table(
          dice.pick([
            AddRow(after=dice.below(2) == 0),
            AddColumn(after=dice.below(2) == 0),
            DeleteRows,
            DeleteColumns,
            ToggleHeader,
            SetAlign(Some(Center)),
            SetWidth(id, dice.pick(table.column_ids()), Some(1 + dice.below(9))),
            NextCell,
            PreviousCell,
          ]),
        )
      }
    }
  }
  let ink = () => {
    dice.pick([None, Some(Ink::Tone(Blue)), Some(Rgb({ r: 1, g: 2, b: 3, }))])
  }
  match dice.below(30) {
    0 | 1 | 2 => Enter
    3 => HardBreak
    4 | 5 | 6 => Backspace
    7 | 8 => Delete
    9 => if dice.below(8) == 0 { SelectAll } else { Indent }
    10 | 11 => Toggle(dice.pick([Bold, Italic, Underline, Strike, Code]))
    12 => SetColor(ink())
    13 => SetHighlight(ink())
    14 => SetLink(dice.pick([None, Link::new("https://a.b/c", title="t")]))
    15 => SetKind(dice.pick([Paragraph, Heading(H1), Heading(H3), Code("x")]))
    16 | 17 => ToggleList(dice.pick([Bullet, Ordered, Task]))
    18 => if dice.below(2) == 0 { ToggleQuote } else { ToggleDetails }
    19 => {
      let { id, levels, .. } = dice.pick(editor.blocks.list)
      let item = dice.pick([0UL, ..levels.iter().map(level => level.id())])
      SetChecked(id, item, dice.below(2) == 0)
    }
    20 | 21 => Indent
    22 => Outdent
    23 => MoveUp
    24 => MoveDown
    25 => InsertAtom(Mention({ kind: "u", id: "1", label: "@bo", }))
    26 => InsertBlock(dice.body())
    28 => {
      let gap = editor.blocks.boundary(dice.below(editor.count() + 1))
      MoveTo(dice.pick(editor.blocks.list).id, gap)
    }
    29 => {
      let body = match dice.body() {
        Table(table) => {
          let rows = table.rows
            .iter()
            .map(row => {
              let texts = row.texts.iter().map(_ => text())
              { ..row, texts: ReadOnlyArray::from_iter(texts), }
            })
          Body::Table({ ..table, rows: ReadOnlyArray::from_iter(rows), })
        }
        body => body
      }
      SetBody(dice.pick(editor.blocks.list).id, body)
    }
    _ =>
      if dice.below(2) == 0 {
        Paste(editor.copy())
      } else {
        Paste({
          head: dice.inlines(),
          blocks: ReadOnlyArray::from_array(dice.blocks(dice.below(4))),
          closed: dice.below(2) == 0,
        })
      }
  }
}

///|
fn random_select(dice : Dice, editor : Editor) -> Unit {
  let tables = editor.blocks.list.filter(block => block.body is Table(_))
  if !tables.is_empty() &&
    dice.below(4) == 0 &&
    dice.pick(tables).body is Table(table) {
    // Most often a rectangle.
    let names = table.names()
    editor.select({ text: dice.pick(names), offset: 0, }, {
      text: dice.pick(names),
      offset: 1,
    })
    return
  }
  let a = dice.pos(editor.blocks)
  let b = if dice.below(3) == 0 { a } else { dice.pos(editor.blocks) }
  editor.select(a, b)
}

///|
/// Everything that a refused change must leave alone.
fn state_of(
  editor : Editor,
) -> (Array[Block], Selection, Style?, UInt64, Bool, Bool, Array[Int32]) {
  let { selection, pending, ids, open, rule, .. } = editor.state
  (
    editor.blocks.list.copy(),
    selection,
    pending,
    ids.last,
    open,
    rule,
    [
      editor.undos.length(),
      editor.redos.length(),
      editor.undos.last().map_or(0, entry => entry.steps.length()),
    ],
  )
}

///|
/// Some places for `replace_each`, in blocks and in cells.
fn random_words(dice : Dice, editor : Editor) -> Array[(Pos, Pos, String)] {
  let out = []
  let add = (text : UInt64, inlines : Inlines) => {
    let mut from = 0
    while from < inlines.length() {
      let to = @graphemes.next_boundary(inlines.text(), from)
      if dice.below(3) == 0 {
        let word = if dice.below(3) == 0 { "" } else { dice.word() }
        out.push(({ text, offset: from, }, { text, offset: to, }, word))
      }
      from = to
    }
  }
  for block in editor.blocks.list {
    if block.body is Table(table) {
      for r, row in table.rows {
        for c, text in row.texts {
          add(table.cell(r, c), text)
        }
      }
    } else if block.body.inlines() is Some(text) {
      add(block.id, text)
    }
  }
  out
}

///|
test "no random step makes an edit under the lock" {
  let mut composed = 0
  let mut selected = 0
  for seed in 0..<12 {
    let dice = Dice(seed.to_uint64() + 300UL)
    let editor = Editor::new(dice.document(1 + dice.below(5)), site=3U)
    for _ in 0..<100 {
      // The document goes on between the locks, so that there is something to undo and to redo.
      random_select(dice, editor)
      match dice.below(4) {
        0 => ignore(editor.undo())
        1 => ignore(editor.compose(dice.word(), caret=(0, 1), at_ms=0UL))
        2 => ignore(editor.insert("# ", at_ms=0UL))
        _ => ignore(editor.run(random_command(dice, editor), at_ms=0UL))
      }
      let was = editor.blocks.list.copy()
      let undos = editor.can_undo()
      let composing = editor.is_composing()
      editor.lock(true)
      let range = (dice.pos(editor.blocks), dice.pos(editor.blocks))
      let command = if dice.below(8) == 0 {
        SelectAll
      } else {
        random_command(dice, editor)
      }
      let can = editor.can(command)
      let update = match dice.below(10) {
        0 => editor.undo()
        1 => editor.redo()
        2 => editor.commit(dice.pick([None, Some("# "), Some("")]), at_ms=0UL)
        3 => editor.cancel()
        4 => editor.compose(dice.word(), caret=(0, 0), at_ms=0UL)
        5 => editor.insert(dice.word(), range~, at_ms=0UL)
        6 =>
          if dice.below(2) == 0 {
            editor.replace([range], dice.word(), at_ms=0UL)
          } else {
            editor.replace_each(random_words(dice, editor), at_ms=0UL)
          }
        7 => editor.run(command, range~, at_ms=0UL)
        _ => {
          let update = editor.run(command, at_ms=0UL)
          assert_eq((command, can), (command, update is Some(_)))
          assert_true(
            !can || command is (SelectAll | Table(NextCell | PreviousCell)),
          )
          update
        }
      }
      assert_eq(editor.blocks.list, was)
      if update is Some(update) {
        assert_eq(update.edits.length(), 0)
        selected += 1
        if composing && !editor.is_composing() {
          composed += 1
        }
      }
      check_selection(editor)
      assert_true(!editor.can_undo() && !editor.can_redo())
      editor.lock(false)
      assert_true(editor.can_undo() || !undos)
    }
  }
  assert_true(composed > 20)
  assert_true(selected > 100)
}

///|
test "thousands of random commands" {
  let mut refused = 0
  let mut undone = 0
  let mut refusals = 0
  for seed in 0..<12 {
    let dice = Dice(seed.to_uint64() + 100UL)
    let editor = Editor::new(dice.document(1 + dice.below(5)), site=3U)
    let mirror = Mirror(editor)
    let limited = seed % 3 == 2
    if limited {
      editor.limit(Some(12))
    }
    // The document and the selection before each step that is in the history.
    let history : Array[(Array[Block], Selection)] = []
    let mut at_ms = 0UL
    for _ in 0..<700 {
      // Long pauses only, so that each step is one.
      at_ms += 1000UL
      if dice.below(3) == 0 {
        random_select(dice, editor)
        check_selection(editor)
      }
      let was = state_of(editor)
      let entries = editor.undos.length()
      let before = (was.0, was.1)
      let most = editor.counts().characters.max(12)
      let mut undoes = false
      let update = match dice.below(12) {
        0 | 1 => editor.insert(dice.word(), at_ms~)
        2 => editor.replace_each(random_words(dice, editor), at_ms~)
        3 => {
          let range = (dice.pos(editor.blocks), dice.pos(editor.blocks))
          editor.insert(dice.word(), range~, at_ms~)
        }
        4 => {
          undoes = true
          let update = editor.undo()
          if history.pop() is Some((blocks, selection)) && entries > 0 {
            undone += 1
            assert_eq(editor.blocks.list, blocks)
            assert_eq(editor.selection(), selection)
            guard update is Some(update) else { fail("nothing undone") }
            mirror.follow(editor, update)
            // There and back again.
            guard editor.redo() is Some(update) else { fail("no redo") }
            mirror.follow(editor, update)
            assert_eq(editor.blocks.list, was.0)
            let update = editor.undo()
            assert_eq(editor.blocks.list, blocks)
            update
          } else {
            update
          }
        }
        _ => {
          let command = random_command(dice, editor)
          let can = editor.can(command)
          assert_eq(state_of(editor), was)
          let rule = command is Backspace && editor.state.rule
          let update = editor.run(command, at_ms~)
          if limited && can && update is None {
            // `can` does not know what the command would add.
            refusals += 1
            let free = Editor::new(editor.document(), site=9U)
            free.state = { ..free.state, selection: was.1, }
            assert_true(free.run(command, at_ms~) is Some(_))
            assert_true(free.counts().characters > most)
          } else {
            assert_eq((command, can), (command, update is Some(_)))
          }
          undoes = rule
          if rule {
            ignore(history.pop())
          }
          update
        }
      }
      check_blocks(editor.blocks)
      check_selection(editor)
      assert_eq(editor.counts(), counted(editor.document()))
      assert_true(!limited || undoes || editor.counts().characters <= most)
      match update {
        Some(update) => {
          mirror.follow(editor, update)
          assert_eq(update.selection, editor.selection())
          if editor.undos.length() > entries {
            history.push(before)
          }
          if editor.undos.length() > entries + 1 {
            // A rule is a step after the one that typed it.
            guard editor.undo() is Some(back) else { fail("no rule") }
            mirror.follow(editor, back)
            history.push((editor.blocks.list.copy(), editor.selection()))
            guard editor.redo() is Some(again) else { fail("no rule") }
            mirror.follow(editor, again)
          }
        }
        None => {
          refused += 1
          assert_eq(state_of(editor), was)
        }
      }
      assert_eq(editor.undos.length(), history.length())
      // Neither a long history nor a large document tests more.
      if history.length() > 150 || editor.count() > 60 {
        if editor.count() > 60 {
          editor.pick((3, 0), (editor.count() - 1, 0))
          ignore(editor.run(Delete, at_ms~))
          mirror.rows = rows_of(editor)
        }
        history.clear()
        editor.undos.clear()
      }
    }
  }
  assert_true(refused > 100)
  assert_true(undone > 100)
  assert_true(refusals > 10)
}
