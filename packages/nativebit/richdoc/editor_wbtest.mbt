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
    guard blocks.find(pos.text) is Some(i) else { fail("no block") }
    let block = blocks.list[i]
    assert_true(pos.offset >= 0 && pos.offset <= block.extent())
    assert_true(!splits_pair(block.body.raw_text(), pos.offset))
    i
  }
  match editor.state.selection {
    Atom(id) =>
      assert_true(blocks.find(id) is Some(i) && !blocks.list[i].body.is_text())
    Range(a, b) => {
      let i = check(a)
      ignore(check(b))
      if a == b {
        assert_true(blocks.list[i].body.is_text())
      }
    }
  }
}

///|
fn random_command(dice : Dice, editor : Editor) -> Command {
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
    18 => ToggleQuote
    19 => SetChecked(dice.pick(editor.blocks.list).id, dice.below(2) == 0)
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
    29 => SetBody(dice.pick(editor.blocks.list).id, dice.body())
    _ =>
      if dice.below(2) == 0 {
        Paste(editor.copy())
      } else {
        Paste({
          head: dice.inlines(),
          blocks: ReadOnlyArray::from_array(dice.blocks(dice.below(4))),
        })
      }
  }
}

///|
fn random_select(dice : Dice, editor : Editor) -> Unit {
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
test "thousands of random commands" {
  let mut refused = 0
  let mut undone = 0
  for seed in 0..<12 {
    let dice = Dice(seed.to_uint64() + 100UL)
    let editor = Editor::new(dice.document(1 + dice.below(5)), site=3U)
    let mirror = Mirror(editor)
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
      let update = match dice.below(12) {
        0 | 1 | 2 => editor.insert(dice.word(), at_ms~)
        3 => {
          let range = (dice.pos(editor.blocks), dice.pos(editor.blocks))
          editor.insert(dice.word(), range~, at_ms~)
        }
        4 => {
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
          assert_eq((command, can), (command, update is Some(_)))
          if rule {
            ignore(history.pop())
          }
          update
        }
      }
      check_blocks(editor.blocks)
      check_selection(editor)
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
}
