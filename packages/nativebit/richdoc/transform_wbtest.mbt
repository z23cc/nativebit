///|
/// An edit of any kind that a step or a peer can make.
fn random_edit(dice : Dice, blocks : Blocks) -> Edit? {
  let list = blocks.list
  match dice.below(7) {
    // Text in a cell.
    6 => {
      let names = blocks.cells.keys().collect()
      guard !names.is_empty() else { return None }
      let text = dice.pick(names)
      let length = blocks.text(text).unwrap().length()
      let a = dice.below(length + 1)
      let b = dice.below(length + 1)
      blocks.fit(
        At({ text, offset: a.min(b), }),
        At({ text, offset: a.max(b), }),
        Slice::text(dice.inlines()),
      )
    }
    0 => {
      // Two groups of blocks change places.
      let from = dice.below(list.length())
      let to = (from + 2 + dice.below(3)).min(list.length())
      guard to - from >= 2 else { return None }
      let middle = from + 1 + dice.below(to - from - 1)
      let blocks_now = [..list[middle:to], ..list[from:middle]]
      blocks.fit(Before(list[from].id), blocks.boundary(to), {
        ..no_slice,
        blocks: ReadOnlyArray::from_array(blocks_now),
      })
    }
    1 => {
      // Some blocks get another kind, another style or other levels.
      let from = dice.below(list.length())
      let to = (from + 1 + dice.below(3)).min(list.length())
      let now = list[from:to]
        .iter()
        .map(block => {
          let body : Body = match (block.body, dice.below(3)) {
            (Paragraph(text) | Heading(_, text), 0) => Heading(H2, text)
            (Paragraph(text) | Heading(_, text), 1) =>
              Code("x", text.plain_text())
            (Paragraph(text), _) => {
              let mark = dice.pick([Mark::Bold, Italic])
              let at = align_down(text.text, dice.below(text.length() + 1))
              Paragraph(
                text.restyled(at, text.length(), style => {
                  style.with_mark(mark, !style.has(mark))
                }),
              )
            }
            (Table(table), _) =>
              Table(dice.changed(table, () => dice.inlines()))
            (body, _) => body
          }
          let levels : ReadOnlyArray[Level] = if dice.below(3) == 0 {
            [Quote(dice.id())]
          } else {
            block.levels
          }
          { ..block, levels, body, }
        })
        .collect()
      blocks.fit(Before(list[from].id), blocks.boundary(to), {
        ..no_slice,
        blocks: ReadOnlyArray::from_array(now),
      })
    }
    2 => {
      let at = random_gap(dice, blocks)
      blocks.fit(at, at, random_slice(dice, blocks, at))
    }
    _ => {
      let from = random_gap(dice, blocks)
      let to = random_gap(dice, blocks)
      let slice = random_slice(dice, blocks, from)
      blocks.fit(from, to, if dice.below(3) == 0 { no_slice } else { slice })
    }
  }
}

///|
/// An edit in one line: a mark is the last digits of its id, with "/" and the number of its levels.
fn short(edit : Edit) -> String {
  let gap = (gap : Gap) => {
    match gap {
      Before(id) => "<\{id % 1000UL}"
      At(pos) => "\{pos.text % 1000UL}:\{pos.offset}"
      End => "end"
    }
  }
  let slice = (slice : Slice) => {
    slice
    .pieces()
    .map(piece => {
      match piece {
        Mark(block) => {
          let kind = match block.body {
            Paragraph(_) => "P"
            Heading(_, _) => "H"
            Code(_, _) => "C"
            Table(table) => {
              let ids = (ids : Iter[UInt64]) => {
                ids.map(id => "\{id % 1000UL}").join(",")
              }
              "T(\{ids(table.rows.iter().map(row => row.id))};\{ids(table.columns.iter().map(column => column.id))};\{table.plain_text().escape()})"
            }
            _ => "-"
          }
          "\{kind}\{block.id % 1000UL}/\{block.levels.length()}"
        }
        Text(text) => text.text.escape()
      }
    })
    .join(" ")
  }
  "\{gap(edit.from)}..\{gap(edit.to)} [\{slice(edit.removed)}] -> [\{slice(edit.inserted)}]"
}

///|
/// The step in one line, with what is kept ("="), changed ("~"), taken away and put in.
fn shown(step : Step?) -> String {
  guard step is Some({ edit, delta, .. }) else { return "nothing" }
  guard delta is Some({ ops, turn, }) else { return short(edit) }
  let piece = (piece : Piece) => {
    match piece {
      Mark(block) => "M\{block.id % 1000UL}"
      Text(text) => "\{text.length()}"
    }
  }
  let ops = ops
    .iter()
    .map(op => {
      match op {
        Keep(at) => "=" + piece(at)
        Change(was, now) => "~\{piece(was)}>\{piece(now)}"
        Del(was) => "-" + piece(was)
        Ins(now) => "+" + piece(now)
      }
    })
    .join(" ")
  let turn = if turn is Some({ from, middle, to, }) {
    " turn \{from} \{middle} \{to}"
  } else {
    ""
  }
  "\{short(edit)} {\{ops}}\{turn}"
}

///|
/// Makes the step, which has to be for this document to the last bit.
fn follow_step(blocks : Blocks, step : Step) -> Unit raise {
  let one = blocks.copy()
  let fit = must_fit(blocks, step.edit.from, step.edit.to, step.edit.inserted)
  if !step.edit.is_like(fit) {
    fail("for another document\n\{short(step.edit)}\n\{short(fit)}")
  }
  blocks.make(fit)
  check_blocks(blocks)
  // In parts it is the same.
  for part in step.split() {
    let { edit, .. } = part
    let fit = must_fit(one, edit.from, edit.to, edit.inserted)
    guard edit.is_like(fit) else {
      fail("in parts not like it\n\{short(edit)}\n\{short(fit)}")
    }
    one.make(fit)
  }
  assert_eq(one.list, blocks.list)
}

///|
/// `apply`, or the same in a cell.
fn Blocks::make(self : Blocks, edit : Edit) -> Unit {
  if edit.from is At(pos) && self.inside(pos.text) is Some(cell) {
    ignore(cell.apply(edit))
    ignore(self.write(cell))
  } else {
    ignore(self.apply(edit))
  }
}

///|
fn drawn(blocks : Blocks) -> String {
  Editor::new({ blocks: ReadOnlyArray::from_array(blocks.list), }).draw()
}

///|
fn Blocks::copy(self : Blocks) -> Blocks {
  Blocks({ blocks: ReadOnlyArray::from_array(self.list), })
}

///|
/// Three steps of a history, each for the document that the one before leaves, and edits of a peer
/// that go through them. How often two edits met.
fn both_ways(seed : UInt64) -> Int32 raise {
  let dice = Dice(seed)
  let documents = [Blocks(dice.document(1 + dice.below(4)))]
  let steps : Array[Step?] = []
  while steps.length() < 3 {
    let blocks = documents[documents.length() - 1]
    if random_edit(dice, blocks) is Some(edit) {
      let edit = if dice.below(2) == 0 { blocks.widened(edit) } else { edit }
      let next = blocks.copy()
      next.make(edit)
      steps.push(Some(Step(edit)))
      documents.push(next)
    }
  }
  let mut met = 0
  for _ in 0..<4 {
    guard random_edit(dice, documents[0]) is Some(edit) else { continue }
    let mut theirs = [Step(edit)]
    let mut last = ""
    try {
      for k in 0..<steps.length() {
        last = "mine \{shown(steps[k])}\n\{drawn(documents[k])}"
        let here = documents[k + 1].copy()
        let next = []
        for other in theirs {
          last += "\ntheirs \{shown(Some(other))}"
          follow_step(documents[k], other)
          if steps[k] is Some(mine) {
            met += 1
            let (mine, other) = transform(mine, other)
            steps[k] = mine
            next.append(other)
          } else {
            next.push(other)
          }
          last += "\nmine now \{shown(steps[k])}"
        }
        theirs = next
        let there = documents[k].copy()
        if steps[k] is Some(mine) {
          follow_step(there, mine)
        }
        for other in theirs {
          last += "\ntheirs now \{shown(Some(other))}"
          follow_step(here, other)
        }
        assert_eq(drawn(here), drawn(there))
        assert_eq(here.list, there.list)
      }
      for other in theirs {
        follow_step(documents[3], other)
      }
    } catch {
      error => fail("seed \{seed}: \{error}\n\{last}")
    }
  }
  met
}

///|
test "both ways around two edits lead to one document" {
  let mut met = 0
  for seed in 0..<4000 {
    met += both_ways(seed.to_uint64() + 70000UL)
  }
  assert_true(met > 15000)
}
