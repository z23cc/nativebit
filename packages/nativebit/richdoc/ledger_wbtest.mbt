///|
/// Who brought each character into a document that two write, and who took it out. Every character
/// that somebody writes is another one.
priv struct Ledger {
  mut serial : Int32
  /// Who wrote it first, `None` for the document that both began with.
  wrote : Map[Char, Bool]
  /// Who did it last: whether the first one of the two.
  came_by : Map[Char, Bool]
  gone_by : Map[Char, Bool]
  /// The characters of labels. A mention is one character and comes back whole, also when it was
  /// text in code for a while and lost a part there.
  labels : Map[Char, Unit]
}

///|
fn Ledger::Ledger() -> Ledger {
  {
    serial: 0,
    wrote: Map([]),
    came_by: Map([]),
    gone_by: Map([]),
    labels: Map([]),
  }
}

///|
fn Ledger::label(self : Ledger, n : Int32) -> String {
  let label = self.text(n)
  for c in label {
    self.labels[c] = ()
  }
  label
}

///|
/// `n` characters that are nowhere else, some of two units.
fn Ledger::text(self : Ledger, n : Int32) -> String {
  let out = StringBuilder()
  for _ in 0..<n {
    self.serial += 1
    let base = if self.serial % 5 == 0 { 0x20000 } else { 0x4E00 }
    out.write_char((base + self.serial).unsafe_to_char())
  }
  out.to_string()
}

///|
/// The body with other characters.
fn Ledger::renewed(self : Ledger, dice : Dice, body : Body) -> Body {
  let inlines = (text : Inlines) => {
    Inlines::concat(
      text.runs
      .iter()
      .map(run => {
        match run.atom {
          Some(Mention(mention)) =>
            Inlines::atom(
              Mention({ ..mention, label: self.label(1 + dice.below(3)), }),
              style=run.style,
            )
          Some(atom) => Inlines::atom(atom, style=run.style)
          None => Inlines::new(self.text(1 + dice.below(4)), style=run.style)
        }
      })
      .collect(),
    )
  }
  match body {
    Paragraph(text) => Paragraph(inlines(text))
    Heading(level, text) => Heading(level, inlines(text))
    Code(language, _) =>
      Code(
        language,
        self.text(dice.below(4)) + dice.pick(["", "\n"]) + self.text(1),
      )
    Table(table) => {
      let rows = table.rows
        .iter()
        .map(row => {
          let texts = row.texts.iter().map(inlines)
          { ..row, texts: ReadOnlyArray::from_iter(texts), }
        })
      Table(
        Table::of(table.columns.iter().collect(), rows.collect(), table.header),
      )
    }
    _ => body
  }
}

///|
fn Ledger::blocks(self : Ledger, dice : Dice, count : Int32) -> Array[Block] {
  dice
  .blocks(count)
  .map(block => { ..block, body: self.renewed(dice, block.body), })
}

///|
/// The characters of the document that somebody wrote for the test.
fn tracked(editor : Editor) -> Map[Char, Unit] {
  let out : Map[Char, Unit] = Map([])
  for block in editor.blocks.list {
    for c in block.body.shown_text() {
      if c >= '\u{4E00}' {
        out[c] = ()
      }
    }
  }
  out
}

///|
/// What one of the two did between two documents. `back` says that it was undo, redo or the end of a
/// composition without its text, which only gives back or takes away what the same one did before.
fn Ledger::note(
  self : Ledger,
  was : Map[Char, Unit],
  now : Map[Char, Unit],
  by_a : Bool,
  back : Bool,
) -> Unit raise {
  for c in was.keys() {
    if !now.contains(c) {
      if back && self.came_by.get(c) != Some(by_a) {
        fail("takes away \{c}, which the other one brought")
      }
      self.gone_by[c] = by_a
    }
  }
  for c in now.keys() {
    if !was.contains(c) {
      if back {
        if self.gone_by.get(c) != Some(by_a) && !self.labels.contains(c) {
          fail("brings back \{c}, which the other one took away")
        }
      } else if self.wrote.contains(c) {
        fail("writes \{c} again")
      } else {
        self.wrote[c] = by_a
      }
      self.came_by[c] = by_a
    }
  }
}

///|
/// What a person might do, and whether it is one of the ways back.
fn Ledger::action(
  self : Ledger,
  dice : Dice,
  editor : Editor,
) -> (String, Bool, (Editor) -> Update?) {
  let at_ms = clock.val
  match dice.below(24) {
    0 | 1 | 2 | 3 | 4 => {
      let text = dice.pick(["", "", "", "**", "- ", "# ", "\n", "\u{301}"]) +
        self.text(1 + dice.below(3)) +
        dice.pick(["", "", "", "**"])
      ("insert \{text}", false, editor => editor.insert(text, at_ms~))
    }
    5 | 6 => {
      // A letter that an accent after it goes with.
      let text = self.text(1 + dice.below(3)) + dice.pick(["", "", "e"])
      let caret = (0, dice.below(text.length() + 1))
      ("compose \{text}", false, editor => editor.compose(text, caret~, at_ms~))
    }
    7 => {
      let text = if dice.below(3) == 0 { None } else { Some(self.text(2)) }
      if editor.is_composing() {
        (
          "commit \{text.unwrap_or("")}",
          false,
          editor => editor.commit(text, at_ms~),
        )
      } else {
        ("cancel", true, editor => editor.cancel())
      }
    }
    8 | 9 | 10 | 11 | 12 => ("undo", true, editor => editor.undo())
    13 | 14 => ("redo", true, editor => editor.redo())
    _ => {
      let text = () => {
        if dice.below(3) == 0 {
          no_inlines
        } else {
          Inlines::new(self.text(1 + dice.below(3)))
        }
      }
      let command = match random_command(dice, editor, text~) {
        InsertAtom(_) =>
          InsertAtom(Mention({ kind: "u", id: "1", label: self.label(2), }))
        InsertBlock(body) => InsertBlock(self.renewed(dice, body))
        SetBody(id, Table(_)) as command if editor.blocks.find(id) is Some(i) &&
          editor.blocks.list[i].body is Table(_) => command
        SetBody(id, body) => SetBody(id, self.renewed(dice, body))
        Paste(_) => {
          let head = if dice.below(2) == 0 {
            no_inlines
          } else {
            Inlines::new(self.text(2))
          }
          let blocks = self.blocks(dice, dice.below(4))
          if dice.below(3) == 0 {
            // Into cells, when the selection is in some.
            let table = self.renewed(dice, Table(dice.table()))
            return (
              "paste a table",
              false,
              editor => {
                let blocks : ReadOnlyArray[Block] = [Block::new(table)]
                editor.run(Paste({ ..no_slice, blocks, }), at_ms~)
              },
            )
          }
          Paste({ ..no_slice, head, blocks: ReadOnlyArray::from_array(blocks), })
        }
        command => command
      }
      let back = command is Backspace && editor.state.rule
      (
        "\{@debug.to_string(command)}",
        back,
        editor => editor.run(command, at_ms~),
      )
    }
  }
}

///|
/// Every step of the history is one of the document that the steps before it lead to.
fn check_history(editor : Editor) -> Unit raise {
  for entries in [editor.undos, editor.redos] {
    let blocks = editor.blocks.copy()
    if editor.state.compose is Some(composing) {
      composing.entry.steps.each(step => follow_step(blocks, step))
    }
    for entry in entries.rev() {
      entry.steps.each(step => follow_step(blocks, step))
    }
  }
}

///|
/// One run of two editors. What went wrong, with the last things that were done.
fn two_writers(seed : UInt64, steps : Int32) -> (Int32, Int32) raise {
  let dice = Dice(seed)
  let ledger = Ledger()
  let document = Document::new(ledger.blocks(dice, 1 + dice.below(4)))
  let pair : Pair = {
    a: Editor::new(document, site=1U),
    b: Editor::new(document, site=2U),
  }
  let mirrors = [Mirror(pair.a), Mirror(pair.b)]
  let mut before = pair.a.draw()
  let mut done = 0
  let mut ended = 0
  for _ in 0..<steps {
    clock.val += if dice.below(3) == 0 { 1000UL } else { 10UL }
    let by_a = dice.below(2) == 0
    let editor = if by_a { pair.a } else { pair.b }
    if dice.below(3) != 0 {
      random_select(dice, editor)
    }
    let (name, back, f) = ledger.action(dice, editor)
    let was = tracked(editor)
    let mut own : Update? = None
    let who = if by_a { "a" } else { "b" }
    try {
      let got = pair.go(by_a, editor => {
        own = f(editor)
        own
      })
      ledger.note(was, tracked(editor), by_a, back)
      let (mine, other) = if by_a { (0, 1) } else { (1, 0) }
      if own is Some(update) {
        done += 1
        mirrors[mine].follow(editor, update)
      }
      if got is Some(got) {
        if got.composition_ended {
          ended += 1
        }
        mirrors[other].follow(if by_a { pair.b } else { pair.a }, got)
      }
      for one in [pair.a, pair.b] {
        check_blocks(one.blocks)
        check_selection(one)
        check_history(one)
      }
    } catch {
      error =>
        fail(
          "seed \{seed}, \{who} \{name}: \{error}\n--- before\n\{before}\n--- a\n\{pair.a.draw()}\n--- b\n\{pair.b.draw()}",
        )
    }
    before = "(a)\n\{pair.a.draw()}\n(b)\n\{pair.b.draw()}"
    if pair.a.count() > 40 {
      break
    }
  }
  // And then all that each did is taken back.
  for by_a in [true, false] {
    let editor = if by_a { pair.a } else { pair.b }
    while editor.can_undo() {
      let was = tracked(editor)
      let before = editor.draw()
      ignore(pair.go(by_a, editor => editor.undo()))
      ledger.note(was, tracked(editor), by_a, true) catch {
        error =>
          fail(
            "seed \{seed}, all undone: \{error}\n--- before\n\{before}\n--- after\n\{editor.draw()}",
          )
      }
    }
  }
  (done, ended)
}

///|
test "two who write take back only what each did" {
  let mut done = 0
  let mut ended = 0
  for seed in 0..<60 {
    let one = two_writers(seed.to_uint64() + 5000UL, 150)
    done += one.0
    ended += one.1
  }
  assert_true(done > 4000)
  assert_true(ended > 20)
}
