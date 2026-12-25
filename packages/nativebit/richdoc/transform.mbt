///|
/// An edit in the history, or one of a peer on its way through it. Once two edits have met, `delta`
/// says what the slices of `edit` do not: which text in it the other one wrote.
priv struct Step {
  edit : Edit
  delta : Delta?
  /// The same for the cells of a table that both have changed: what the edit does in each.
  cells : Map[UInt64, Step]
  /// What `in_table` answered last.
  mut last : InTable?
}

///|
/// A table with what an edit does in the cell at this row and column.
priv struct InTable {
  edit : Edit
  was : Table
  now : Table
  row : Int32
  column : Int32
}

///|
fn Step::Step(
  edit : Edit,
  delta? : Delta,
  cells~ : Map[UInt64, Step] = Map([]),
) -> Step {
  { edit, delta, cells, last: None, }
}

///|
fn Step::parts(self : Step) -> Delta {
  self.delta.unwrap_or_else(() => self.edit.delta())
}

///|
/// Two edits of one document, each for the document that has the other one: `mine` is a step of the
/// history, and `theirs` is the edit of a peer. Both ways lead to one document. `None` is an edit
/// that has nothing left to do.
///
/// What they do to different text both happens. Where they meet:
///
/// - Text and blocks that the peer put in stay, and those that it took away do not come back.
/// - Where both changed the style or the kind of the same text, that of the peer stays.
/// - What `mine` puts in goes when the peer took away all that it replaces, or all around it.
/// - Text of the peer in a block that `mine` takes away goes on in the text after it, or before it
///   at the end. Without such a text the block stays.
/// - A block that both bring back is where the peer put it, and `mine` does nothing.
/// - Two edits of one table become `Table::merged`. One that `mine` takes away stays when the peer
///   put a text in it.
fn transform(mine : Step, theirs : Step) -> (Step?, Array[Step]) {
  if mine.around(theirs) is Some(mine) {
    return (Some(mine), [theirs])
  }
  if theirs.around(mine) is Some(theirs) {
    // The history keeps no table for it.
    return (Some({ ..mine, last: None, }), [theirs])
  }
  match (mine.on_table(theirs.edit), theirs.on_table(mine.edit)) {
    (None, None) => transform_blocks(mine, theirs)
    (a, b) => {
      let (mine, theirs) = transform_blocks(
        a.unwrap_or(mine),
        b.unwrap_or(theirs),
      )
      (mine.map(step => step.on_cell()), theirs.map(step => step.on_cell()))
    }
  }
}

///|
/// An edit of one table with the text that the other edit puts in a cell of it, when the first one
/// leaves the text of that cell alone. It is what `transform_blocks` comes to, but a key of a peer
/// meets each edit in the history, and to merge a long table for each takes too long.
fn Step::around(self : Step, cell : Step) -> Step? {
  let { removed, inserted, .. } = self.edit
  guard removed is { head: before, blocks: [block], .. } &&
    inserted is { head, blocks: [after], .. } &&
    before.is_empty() &&
    head.is_empty() &&
    block.id == after.id &&
    block.body is Table(was) &&
    after.body is Table(now) &&
    // `now` comes last, as the next step in the history starts with that.
    cell.in_table(was) is Some(a) &&
    cell.in_table(now) is Some(b) &&
    was.rows[a.row].texts[a.column] == now.rows[b.row].texts[b.column] else {
    return None
  }
  let edit = {
    ..self.edit,
    removed: { ..removed, blocks: [{ ..block, body: Table(a.now), }], },
    inserted: { ..inserted, blocks: [{ ..after, body: Table(b.now), }], },
  }
  Some(Step(edit, cells=self.cells))
}

///|
/// The table with what an edit in a cell of it does. It keeps the last answer, as a step in the
/// history has the same table as the one before it, and then they share this one too.
fn Step::in_table(self : Step, table : Table) -> InTable? {
  let last = if self.last is Some(last) && physical_equal(last.edit, self.edit) {
    Some(last)
  } else {
    None
  }
  if last is Some(last) && physical_equal(last.was, table) {
    return Some(last)
  }
  guard self.edit is { from: At(from), to: At(to), inserted, .. } &&
    inserted.blocks.is_empty() &&
    table.find(from.text) is Some((row, column)) else {
    return None
  }
  let now = if last is Some(last) &&
    last.column == column &&
    physical_equal(last.was.rows[last.row], table.rows[row]) {
    table.with_row_at(row, last.now.rows[last.row])
  } else {
    let text = table.rows[row].texts[column]
    let text = joined(text, from.offset, inserted.head, text, to.offset)
    table.with_text(row, column, text)
  }
  self.last = Some({ edit: self.edit, was: table, now, row, column, })
  self.last
}

///|
/// An edit in a cell as one of the whole table, when that is in what the other edit takes away.
fn Step::on_table(self : Step, other : Edit) -> Step? {
  let blocks = other.removed.blocks
  for n, block in blocks {
    if block.body is Table(table) &&
      self.in_table(table) is Some({ now, row, column, .. }) {
      let body = Body::Table(now)
      let edit : Edit = {
        from: Before(block.id),
        to: blocks.get(n + 1).map_or(other.to, next => Before(next.id)),
        removed: { ..no_slice, blocks: [block], },
        inserted: { ..no_slice, blocks: [{ ..block, body, }], },
        near: { text: block.id, offset: 0, },
        start: if n == 0 && other.start is Top {
          Top
        } else {
          Other
        },
        cell: None,
      }
      let cell = { ..self, last: None, }
      return Some(Step(edit, cells=Map([(table.cell(row, column), cell)])))
    }
  }
  None
}

///|
/// An edit that does no more than to change the text of one cell as one in that cell.
fn Step::on_cell(self : Step) -> Step {
  guard self.edit.removed is { head: before, blocks: [block], .. } &&
    self.edit.inserted is { head, blocks: [after], .. } &&
    before.is_empty() &&
    head.is_empty() &&
    block.body is Table(was) &&
    after.body is Table(now) else {
    return self
  }
  for i, row in was.rows {
    for k, text in row.texts {
      if now.text(i, k) is Some(other) && text != other {
        let body = Body::Table(was.with_text(i, k, other))
        return if { ..block, body, } == after {
          cell_step(self.cells, was.cell(i, k), text, other)
        } else {
          self
        }
      }
    }
  }
  self
}

///|
/// `transform` where each edit that is in a table which the other one changes is of all of it.
fn transform_blocks(mine : Step, theirs : Step) -> (Step?, Array[Step]) {
  let a = mine.edit
  let b = theirs.edit
  // Where `theirs` starts, in units from the start of `mine`.
  let ahead = match a.find(b.from) {
    Some(k) => Some(k)
    None =>
      match b.find(a.from) {
        Some(k) => Some(-k)
        None =>
          match a.find(b.to) {
            Some(k) => Some(k - b.removed.units())
            None => b.find(a.to).map(k => a.removed.units() - k)
          }
      }
  }
  guard ahead is Some(ahead) else {
    if a.brings_one_of(b) {
      return (None, [mine.inverse(), theirs])
    }
    return (
      Some({ ..mine, edit: a.shifted(b), }),
      [{ ..theirs, edit: b.shifted(a), }],
    )
  }
  let met = Meeting(mine, theirs, ahead)
  let joints = met.joints()
  let (mine, theirs) = match met.settle(joints) {
    Some(sides) => sides
    // Moved blocks that would be in two places or hold other text: the step gives way.
    None => (None, met.replaced(joints))
  }
  (
    mine.map(step => { ..step, cells: met.cells.mine, }),
    theirs.iter().map(step => { ..step, cells: met.cells.theirs, }).collect(),
  )
}

///|
/// Whether both bring the same block into the document.
fn Edit::brings_one_of(self : Edit, other : Edit) -> Bool {
  if self.inserted.blocks.is_empty() || other.inserted.blocks.is_empty() {
    return false
  }
  let ids : Map[UInt64, Unit] = Map([])
  for block in self.inserted.blocks {
    ids[block.id] = ()
  }
  other.inserted.blocks.iter().any(block => ids.contains(block.id))
}

///|
fn Step::inverse(self : Step) -> Step {
  let delta = match self.delta {
    Some({ ops, turn: None, }) => {
      let ops = ops.map(op => {
        match op {
          Keep(_) => op
          Change(was, now) => Change(now, was)
          Del(piece) => Ins(piece)
          Ins(piece) => Del(piece)
        }
      })
      Some({ ops, turn: None, })
    }
    // Groups that change places are found by their ids.
    _ => None
  }
  let cells = self.cells.map((_, step) => step.inverse())
  Step(self.edit.inverse(), delta?, cells~)
}

///|
/// See `Blocks::widened`.
fn Step::widened(self : Step, blocks : Blocks) -> Step {
  let edit = blocks.widened(self.edit)
  let delta = self.delta.map(delta => {
    match edit.inserted.blocks.last() {
      // The mark after it is part of it now.
      Some(mark) if self.edit.inserted.is_empty() =>
        { ..delta, ops: [..delta.ops, Keep(Mark(mark))], }
      _ => delta
    }
  })
  { ..self, edit, delta, }
}

///|
/// Where a gap is in what the edit takes away, in units. `None` when it is not in it nor at an end.
fn Edit::find(self : Edit, gap : Gap) -> Int32? {
  let { from, to, removed, .. } = self
  let mut at = removed.head.length()
  match gap {
    End => if to is End { Some(removed.units()) } else { None }
    Before(id) => {
      for block in removed.blocks {
        if block.id == id {
          return Some(at)
        }
        at += block.units()
      }
      if to == gap {
        Some(at)
      } else {
        None
      }
    }
    At(pos) => {
      if from is At(start) && start.text == pos.text {
        let offset = pos.offset - start.offset
        return if offset >= 0 && offset <= removed.head.length() {
          Some(offset)
        } else {
          None
        }
      }
      for block in removed.blocks {
        if block.id == pos.text {
          return if pos.offset < block.units() {
            Some(at + 1 + pos.offset)
          } else {
            None
          }
        }
        at += block.units()
      }
      None
    }
  }
}

///|
/// This edit after one that it does not touch.
fn Edit::shifted(self : Edit, other : Edit) -> Edit {
  let moves = (gap : Gap) => {
    gap is At(pos) &&
    other.to is At(to) &&
    to.text == pos.text &&
    pos.offset > to.offset
  }
  let moved = (gap : Gap) => {
    if moves(gap) && gap is At(pos) && other.to is At(to) {
      let end = other.inserted.end(other.from, other.near)
      At({ ..end, offset: end.offset + pos.offset - to.offset, })
    } else {
      gap
    }
  }
  let start = if moves(self.from) {
    other.inserted.blocks.last().map_or(other.start, block => block.start())
  } else {
    self.start
  }
  { ..self, from: moved(self.from), to: moved(self.to), start, }
}

///|
/// Two edits that meet, over the stretch that both together take.
priv struct Meeting {
  from : Gap
  to : Gap
  mine : Delta
  theirs : Delta
  /// What is left of both in the cells, once `joints` has run.
  cells : Cells
  near : (Pos, Pos)
  start : Start
  /// The groups that change places in `mine` or, with the flag, in `theirs`.
  turn : (Turn, Bool)?
}

///|
fn Meeting::Meeting(mine : Step, theirs : Step, ahead : Int32) -> Meeting {
  let a = mine.parts()
  let b = theirs.parts()
  let b = if a.turn is Some(_) { b.flat() } else { b }
  let a_from = (-ahead).max(0)
  let b_from = ahead.max(0)
  let a_to = a_from + mine.edit.removed.units()
  let b_to = b_from + theirs.edit.removed.units()
  let padded = (
    one : Delta,
    from : Int32,
    to : Int32,
    other : Delta,
    at : Int32,
  ) => {
    let ops = other.kept(0, from - at)
    ops.append(one.ops)
    ops.append(other.kept(to - at, 0x7FFFFFFF))
    { ops, turn: one.turn, }
  }
  let turn = match (a.turn, b.turn) {
    (Some(turn), _) => Some((turn.after(a_from), false))
    (None, Some(turn)) => Some((turn.after(b_from), true))
    (None, None) => None
  }
  // At one place the end of a text can hold more than the gap behind it, and the gap can take the
  // whole block.
  let { from, start, .. } = if a_from < b_from ||
    (a_from == b_from && mine.edit.from is At(_)) {
    mine.edit
  } else {
    theirs.edit
  }
  let to = if a_to > b_to || (a_to == b_to && !(mine.edit.to is At(_))) {
    mine.edit.to
  } else {
    theirs.edit.to
  }
  {
    from,
    to,
    mine: padded(a, a_from, a_to, b, b_from),
    theirs: padded(b, b_from, b_to, a, a_from),
    cells: { mine: mine.cells.copy(), theirs: theirs.cells.copy(), },
    near: (mine.edit.near, theirs.edit.near),
    start,
    turn,
  }
}

///|
fn Turn::after(self : Turn, n : Int32) -> Turn {
  { from: self.from + n, middle: self.middle + n, to: self.to + n, }
}

///|
/// What was there between two places, as what stays.
fn Delta::kept(self : Delta, from : Int32, to : Int32) -> Array[Op] {
  let out = []
  let mut at = 0
  for op in self.ops {
    if op.before() is Some(piece) {
      let end = at + piece.length()
      if at < to && end > from {
        out.push(Keep(piece.part((from - at).max(0), (to - at).min(end - at))))
      }
      at = end
    }
  }
  out
}

///|
/// A piece where two edits have met: how it is with `mine` alone, with `theirs` alone, and with
/// both.
priv struct Joint {
  mine : Piece?
  theirs : Piece?
  both : Piece?
  /// How many units of what was there before are before it, and whether it is one of them.
  at : Int32
  old : Bool
}

///|
/// The stretches that an edit takes away, in units.
fn Delta::gone(self : Delta) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let mut at = 0
  for op in self.ops {
    if op.before() is Some(piece) {
      let end = at + piece.length()
      if op is Del(_) {
        if out.last() is Some((from, to)) && to == at {
          out[out.length() - 1] = (from, end)
        } else {
          out.push((at, end))
        }
      }
      at = end
    }
  }
  out
}

///|
/// For each piece that `mine` puts in, whether it goes with what the peer took away.
fn Meeting::lost(self : Meeting) -> Array[Bool] {
  let gone = self.theirs.gone()
  let mut next = 0
  let is_gone = (from : Int32, to : Int32) => {
    while next < gone.length() && gone[next].1 < to {
      next += 1
    }
    from >= 0 && next < gone.length() && gone[next].0 <= from
  }
  let out = Array::make(self.mine.ops.length(), false)
  let mut at = 0
  let mut i = 0
  while i < out.length() {
    let start = i
    let from = at
    while i < out.length() && self.mine.ops[i] is (Del(_) | Ins(_)) {
      if self.mine.ops[i] is Del(piece) {
        at += piece.length()
      }
      i += 1
    }
    if i > start {
      let lost = if at > from {
        is_gone(from, at)
      } else {
        is_gone(from - 1, at + 1)
      }
      if lost {
        for k in start..<i {
          out[k] = true
        }
      }
    }
    if i < out.length() {
      at += self.mine.ops[i].before().map_or(0, piece => piece.length())
      i += 1
    }
  }
  out
}

///|
/// Goes through both edits at once.
fn Meeting::joints(self : Meeting) -> Array[Joint] {
  let a = self.mine.ops
  let b = self.theirs.ops
  let lost = self.lost()
  let out : Array[Joint] = []
  let mut at = 0
  // The op of each, and how much of it is done.
  let mut i = 0
  let mut j = 0
  let mut i_done = 0
  let mut j_done = 0
  // Whether what `mine` puts in here is in the place of what was right before.
  let mut replaces = false
  let mut their_place = false
  // What `mine` does to the levels of the block that this place is in.
  let mut last = None
  while i < a.length() || j < b.length() {
    let mine = a.get(i)
    let theirs = b.get(j)
    let first = match (mine, theirs) {
      (Some(Ins(_)), Some(Ins(_))) =>
        // Text goes on in the block before it, so it comes before a new block, but not before one in
        // the place of what it was in.
        replaces ||
        (
          mine is Some(Ins(Text(_))) &&
          theirs is Some(Ins(Mark(_))) &&
          !their_place
        )
      (Some(Ins(_)), _) => true
      _ => false
    }
    if first && mine is Some(Ins(piece)) {
      out.push({
        mine: Some(piece),
        theirs: None,
        both: if lost[i] {
          None
        } else {
          Some(piece)
        },
        at,
        old: false,
      })
      i += 1
      continue
    }
    if theirs is Some(Ins(piece)) {
      let both = if piece is Mark(block) {
        let next = a[i:].iter().filter_map(op => op.levels()).next()
        Piece::Mark({
          ..block,
          levels: levels_beside(block.levels, last, next),
        })
      } else {
        piece
      }
      out.push({
        mine: None,
        theirs: Some(piece),
        both: Some(both),
        at,
        old: false,
      })
      j += 1
      continue
    }
    guard! mine is Some(mine) &&
      theirs is Some(theirs) &&
      mine.before() is Some(was) &&
      theirs.before() is Some(other)
    let n = (was.length() - i_done).min(other.length() - j_done)
    let now = (op : Op, done : Int32) => {
      match op {
        Keep(_) => None
        _ => op.after().map(piece => piece.part(done, done + n))
      }
    }
    let old = was.part(i_done, i_done + n)
    let mine_now = now(mine, i_done)
    let theirs_now = now(theirs, j_done)
    let joint = match (mine, theirs) {
      (Del(_), Del(_)) => (None, None, None)
      (Del(Mark(was)), Change(_, Mark(now) as mark)) if now.body.has_news(
          was.body,
        ) => (None, Some(mark), Some(mark))
      (Del(_), _) => (None, Some(theirs_now.unwrap_or(old)), None)
      (_, Del(_)) => (Some(mine_now.unwrap_or(old)), None, None)
      _ =>
        match (mine_now, theirs_now) {
          (None, None) => (Some(old), Some(old), Some(old))
          (None, Some(now)) => (Some(old), Some(now), Some(now))
          (Some(now), None) => (Some(now), Some(old), Some(now))
          (Some(x), Some(y)) =>
            (Some(x), Some(y), Some(old.merged(x, y, cells=self.cells)))
        }
    }
    if !(joint is (None, None, None)) {
      out.push({ mine: joint.0, theirs: joint.1, both: joint.2, at, old: true, })
    }
    if was is Mark(_) {
      last = mine.levels()
    }
    replaces = mine is Del(_)
    their_place = theirs is Del(_)
    at += n
    i_done += n
    j_done += n
    if i_done == was.length() {
      i += 1
      i_done = 0
    }
    if j_done == other.length() {
      j += 1
      j_done = 0
    }
  }
  out
}

///|
/// What an edit does to the levels of a block that stays.
priv struct Relevel {
  was : ReadOnlyArray[Level]
  now : ReadOnlyArray[Level]
}

///|
fn Op::levels(self : Op) -> Relevel? {
  match self {
    Keep(Mark(block)) => Some({ was: block.levels, now: block.levels, })
    Change(Mark(was), Mark(now)) => Some({ was: was.levels, now: now.levels, })
    _ => None
  }
}

///|
fn has_level(levels : ReadOnlyArray[Level], level : Level) -> Bool {
  levels.iter().any(other => other.id() == level.id())
}

///|
/// What a peer has as `levels`, after an edit that takes some of them away. An edit that puts others
/// in their place says nothing about them.
fn Relevel::take_from(
  self : Relevel,
  levels : ReadOnlyArray[Level],
) -> ReadOnlyArray[Level] {
  let { was, now, } = self
  guard now.length() < was.length() &&
    now.iter().all(level => has_level(was, level)) else {
    return levels
  }
  let stays = level => !has_level(was, level) || has_level(now, level)
  ReadOnlyArray::from_iter(levels.iter().filter(stays))
}

///|
/// The levels of a block that a peer put between two others. It goes with the block before it, which
/// it was most often a part of, and leaves with the one after it what the first one never had. What
/// both of them get goes around it as well.
fn levels_beside(
  levels : ReadOnlyArray[Level],
  before : Relevel?,
  after : Relevel?,
) -> ReadOnlyArray[Level] {
  if before is Some({ was, now, }) &&
    after is Some(after) &&
    levels == was &&
    now.iter().all(level => has_level(after.now, level)) {
    return now
  }
  let kept = before.map_or(levels, before => before.take_from(levels))
  let rest = after.map_or(kept, after => after.take_from(kept))
  ReadOnlyArray::from_iter(
    kept
    .iter()
    .filter(level => {
      has_level(rest, level) ||
      (before is Some(before) && has_level(before.now, level))
    }),
  )
}

///|
/// The same units changed by both: what the peer changed is as the peer has it, but for levels that
/// `mine` takes away.
fn Piece::merged(
  self : Piece,
  mine : Piece,
  theirs : Piece,
  cells? : Cells,
) -> Piece {
  match (self, mine, theirs) {
    (Mark(old), Mark(a), Mark(b)) =>
      Mark({
        ..b,
        levels: ({ was: old.levels, now: a.levels, } : Relevel).take_from(
          newer(old.levels, a.levels, b.levels),
        ),
        body: match (old.body, a.body, b.body) {
          (Table(old), Table(mine), Table(theirs)) =>
            Table(Table::merged(old, mine, theirs, cells?))
          (old, mine, theirs) => newer(old, mine, theirs)
        },
      })
    (Text(old), Text(a), Text(b)) => {
      let out = InlinesBuilder()
      let mut at = 0
      while old.run_at(at) is Some(was) &&
            a.run_at(at) is Some(x) &&
            b.run_at(at) is Some(y) {
        let end = was.end.min(x.end).min(y.end)
        out.add(
          if y.style == was.style && y.atom == was.atom {
            a
          } else {
            b
          },
          at,
          end,
        )
        at = end
      }
      Text(out.done())
    }
    _ => theirs
  }
}

///|
/// One of the two ways, while it is put together.
priv struct Way {
  ops : Array[Op]
  /// The mark of a text that went last, as it is before this way, if it is there.
  mut mark : UInt64?
  /// The place of the first text without a block.
  mut loose : Int32
  /// Whether some of that text is there before this way, and the mark it has then.
  mut stands : Bool
  mut holder : UInt64?
}

///|
fn Way::Way() -> Way {
  { ops: [], mark: None, loose: 0, stands: false, holder: None, }
}

///|
/// Where this way takes the mark away.
fn Way::find(self : Way, id : UInt64?) -> Int32? {
  guard id is Some(id) else { return None }
  for i = self.ops.length() - 1; i >= 0; i = i - 1 {
    if self.ops[i] is Del(Mark(block)) && block.id == id {
      return Some(i)
    }
  }
  None
}

///|
fn Piece::id(self : Piece) -> UInt64? {
  match self {
    Mark(block) => Some(block.id)
    Text(_) => None
  }
}

///|
fn op_of(before : Piece?, after : Piece?) -> Op? {
  match (before, after) {
    (None, None) => None
    (Some(piece), None) => Some(Del(piece))
    (None, Some(piece)) => Some(Ins(piece))
    (Some(before), Some(after)) =>
      Some(
        if physical_equal(before, after) || before == after {
          Keep(after)
        } else {
          Change(before, after)
        },
      )
  }
}

///|
fn Way::add(self : Way, before : Piece?, after : Piece?) -> Unit {
  if before is Some(Mark(block)) && !self.stands {
    self.holder = Some(block.id)
  }
  if before is Some(Text(was)) &&
    after is Some(Text(now)) &&
    was.length() != now.length() {
    // Atoms became their labels, where text became code.
    let (_, _, ops) = tail_ops(was, now)
    self.ops.append(ops)
  } else if op_of(before, after) is Some(op) {
    self.ops.push(op)
  }
}

///|
/// Gives loose text the block that comes after it. `false` when that cannot be said here.
fn Way::flow(self : Way, before : Piece?, mark : Piece) -> Bool {
  let place = if self.stands {
    // The mark that the text has here becomes that of the block.
    guard self.find(self.holder) is Some(place) else { return false }
    guard self.hold(place, mark) is Some(place) else { return false }
    self.stands = false
    self.add(before, None)
    place
  } else {
    self.add(before, Some(mark))
    self.ops.length() - 1
  }
  // Text that comes in goes behind the mark, and what goes stays in its order.
  if place > self.loose {
    let part = self.ops[self.loose:place + 1].to_owned()
    let come = part.filter(op => op is Ins(Text(_)))
    let rest = part.filter(op => !(op is Ins(Text(_))))
    for i, op in [..rest, ..come] {
      self.ops[self.loose + i] = op
    }
  }
  true
}

///|
/// Puts the mark back that went last, right before the loose text.
fn Way::revive(self : Way, mark : Piece) -> Unit {
  self.stands = false
  if self.find(self.mark) is Some(place) && self.hold(place, mark) is Some(_) {
    return
  }
  self.ops.insert(self.loose, Ins(mark))
}

///|
/// Makes the mark that went at `place` the one of the loose text. What comes in between them goes
/// before it. Where it is then, or `None` when something else stays between.
fn Way::hold(self : Way, place : Int32, mark : Piece) -> Int32? {
  guard op_of(self.ops[place].before(), Some(mark)) is Some(op) else {
    return None
  }
  if place >= self.loose {
    self.ops[place] = op
    return Some(place)
  }
  let part = self.ops[place + 1:self.loose].to_owned()
  guard part.iter().all(op => op is (Del(_) | Ins(_))) else { return None }
  let come = part.filter(op => op is Ins(_))
  let rest = part.filter(op => op is Del(_))
  for i, op in [..come, op, ..rest] {
    self.ops[place + i] = op
  }
  Some(place + come.length())
}

///|
/// Leaves this block where all blocks go.
fn Way::revive_first(self : Way, block : Block) -> Unit {
  let at = self.ops.search_by(op => op is Del(Mark(was)) && was.id == block.id)
  let mark = Piece::Mark(block)
  match at {
    Some(i) =>
      if op_of(self.ops[i].before(), Some(mark)) is Some(op) {
        self.ops[i] = op
      }
    None => self.ops.insert(0, Ins(mark))
  }
}

///|
/// The two edits, for a document in which all text is in a block that can hold it. `None` when that
/// takes more than this knows to do.
fn Meeting::settle(self : Meeting, joints : Array[Joint]) -> (Step?, Step?)? {
  let there : Map[UInt64, Unit] = Map([])
  for joint in joints {
    if joint.both is Some(Mark(block)) {
      // Both took the block to another place, and it can only be in one.
      guard !there.contains(block.id) else { return None }
      there[block.id] = ()
    }
  }
  let turned = self.turn.map(turn => joints_turned(joints, turn.0))
  let order = turned.map_or(joints, turned => turned.0)
  let mine = Way()
  let theirs = Way()
  let mut holds = self.from is At(_)
  let mut code = self.start is Code
  let mut loose = false
  // Whether the loose text can be code.
  let mut plain = true
  let mut gone : Piece? = None
  let mut repaired = false
  let revive = () => {
    // A block that went elsewhere is there already.
    guard gone is Some(Mark(block) as mark) &&
      (plain || !(block.body is Code(_, _))) &&
      !there.contains(block.id) else {
      return false
    }
    mine.revive(mark)
    theirs.revive(mark)
    there[block.id] = ()
    code = block.body is Code(_, _)
    loose = false
    repaired = true
    true
  }
  for joint in order {
    let mut both = joint.both
    match both {
      Some(Mark(block) as mark) => {
        let is_text = block.body.is_text()
        let is_code = block.body is Code(_, _)
        if loose {
          if is_text && (plain || !is_code) {
            guard mine.flow(joint.theirs, mark) && theirs.flow(joint.mine, mark) else {
              return None
            }
            loose = false
            repaired = true
            holds = true
            code = is_code
            continue
          }
          guard revive() else { return None }
        }
        holds = is_text
        code = is_code
      }
      Some(Text(text)) => {
        if !holds && !loose {
          loose = true
          plain = true
          for way in [mine, theirs] {
            way.loose = way.ops.length()
          }
        }
        if holds && code && !text.is_plain() {
          // One of the two made the block code, and the other one has written this in it.
          both = Some(Text(text.plain()))
          repaired = true
        }
        if loose {
          plain = plain && text.is_plain()
          mine.stands = mine.stands || joint.theirs is Some(_)
          theirs.stands = theirs.stands || joint.mine is Some(_)
        }
      }
      None => {
        let mark = match joint.theirs {
          Some(_) as mark => mark
          None => joint.mine
        }
        if !loose && mark is Some(Mark(block)) && block.body.is_text() {
          gone = mark
          mine.mark = joint.theirs.bind(piece => piece.id())
          theirs.mark = joint.mine.bind(piece => piece.id())
        }
      }
    }
    mine.add(joint.theirs, both)
    theirs.add(joint.mine, both)
  }
  if self.to is At(_) && !holds && !loose {
    // Text after the stretch would have no block.
    for way in [mine, theirs] {
      way.loose = way.ops.length()
    }
    loose = true
  }
  if loose {
    guard revive() else { return None }
  }
  if self.to is At(_) && code != self.ends_in_code() {
    // The text after the stretch would become code, or code no more, and neither edit has it.
    return None
  }
  if self.start is Top &&
    self.to is End &&
    joints.iter().all(joint => joint.both is None) &&
    joints.iter().find_first(joint => joint.theirs is Some(Mark(_)))
    is Some({ theirs: Some(Mark(block)), .. }) {
    // A document has a block, as that of the peer has. Both together would leave none.
    let block = { ..block, levels: no_levels, body: Paragraph(no_inlines), }
    mine.revive_first(block)
    theirs.revive_first(block)
  }
  match turned {
    None =>
      Some(
        (
          self.step({ ops: mine.ops, turn: None, }, self.near.0),
          self.step({ ops: theirs.ops, turn: None, }, self.near.1),
        ),
      )
    Some((_, ends)) => {
      // Groups are of whole blocks, or it is no turn any more.
      let whole = (from : Int32, to : Int32, none : Bool) => {
        joints[from:to]
        .iter()
        .filter_map(joint => joint.both)
        .next()
        .map_or(none, piece => piece is Mark(_))
      }
      if repaired ||
        !whole(ends[0], ends[1], true) ||
        !whole(ends[1], ends[2], true) ||
        !whole(ends[2], joints.length(), !(self.to is At(_))) {
        return None
      }
      // One way still has the groups in their old order, so it is the one that turns them.
      let by_theirs = self.turn is Some((_, true))
      let old_order = (side : (Joint) -> Piece?) => {
        let ops = []
        let units = [0, 0, 0]
        for i, joint in joints {
          let before = side(joint)
          if op_of(before, joint.both) is Some(op) {
            ops.push(op)
          }
          let n = before.map_or(0, piece => piece.length())
          for k in 0..<3 {
            if i < ends[k] {
              units[k] += n
            }
          }
        }
        let turn : Turn = { from: units[0], middle: units[1], to: units[2], }
        {
          ops,
          turn: if turn.from < turn.middle && turn.middle < turn.to {
            Some(turn)
          } else {
            None
          },
        }
      }
      let mine_too = if by_theirs {
        { ops: mine.ops, turn: None, }
      } else {
        old_order(joint => joint.theirs)
      }
      let theirs_too = if by_theirs {
        old_order(joint => joint.mine)
      } else {
        { ops: theirs.ops, turn: None, }
      }
      Some(
        (self.step(mine_too, self.near.0), self.step(theirs_too, self.near.1)),
      )
    }
  }
}

///|
/// Whether the text after the stretch is code before both edits.
fn Meeting::ends_in_code(self : Meeting) -> Bool {
  let ops = self.mine.ops
  for i = ops.length() - 1; i >= 0; i = i - 1 {
    if ops[i].before() is Some(Mark(block)) {
      return block.body is Code(_, _)
    }
  }
  self.start is Code
}

///|
/// The joints with the two groups in their new order, and where the groups start and end in the
/// old one. A new block at the end of the second group stays behind it.
fn joints_turned(
  joints : Array[Joint],
  turn : Turn,
) -> (Array[Joint], ReadOnlyArray[Int32]) {
  let first = (at : Int32) => {
    joints.search_by(j => j.old && j.at >= at).unwrap_or(joints.length())
  }
  let from = first(turn.from)
  let middle = first(turn.middle)
  let mut to = middle
  for i in middle..<joints.length() {
    if joints[i].old && joints[i].at < turn.to {
      to = i + 1
    }
  }
  while joints.get(to) is Some({ old: false, both, mine, theirs, .. }) &&
        (
          both is Some(Text(_)) ||
          mine is Some(Text(_)) ||
          theirs is Some(Text(_))
        ) {
    to += 1
  }
  let out = joints[:from].to_owned()
  out.append(joints[middle:to])
  out.append(joints[from:middle])
  out.append(joints[to:])
  (out, [from, middle, to])
}

///|
/// The edit of the peer when `mine` does nothing any more: from the document with `mine` alone to
/// the one with `theirs` alone.
fn Meeting::replaced(self : Meeting, joints : Array[Joint]) -> Step? {
  guard self.turn is Some((turn, by_theirs)) else {
    let way = Way()
    for joint in joints {
      way.add(joint.mine, joint.theirs)
    }
    return self.step({ ops: way.ops, turn: None, }, self.near.1)
  }
  let ops = []
  let turned = joints_turned(joints, turn).0
  let mine = if by_theirs { joints } else { turned }
  let theirs = if by_theirs { turned } else { joints }
  for joint in mine {
    if joint.mine is Some(piece) {
      ops.push(Del(piece))
    }
  }
  for joint in theirs {
    if joint.theirs is Some(piece) {
      ops.push(Ins(piece))
    }
  }
  self.step({ ops, turn: None, }, self.near.1)
}

///|
/// A step of what is not kept at the ends. `None` when nothing is left.
fn Meeting::step(self : Meeting, delta : Delta, near : Pos) -> Step? {
  let ops = packed(delta.ops)
  if ops.iter().all(op => op is Keep(_)) && delta.turn is None {
    return None
  }
  let line = Line(self.from, self.start, self.to, ops)
  if delta.turn is Some(_) {
    let edit = line.edit(0, ops.length(), near)
    let slice = slice_of(
      { ops, turn: delta.turn, }.flat().ops.iter().filter_map(op => op.after()),
    )
    return Some(
      Step({ ..edit, inserted: slice, }, delta={ ops, turn: delta.turn, }),
    )
  }
  let mut start = 0
  while !line.taken[start] {
    start += 1
  }
  let mut end = ops.length()
  while !line.taken[end - 1] {
    end -= 1
  }
  let mut edit = line.edit(start, end, near)
  // Where blocks go and nothing comes, the mark of the next text is part of it. Text that a peer
  // writes in them can go on there then.
  if edit.takes_blocks() &&
    ops.get(end) is Some(Keep(Mark(block))) &&
    block.body.is_text() {
    end += 1
    edit = line.edit(start, end, near)
  }
  Some(Step(edit, delta={ ops: ops[start:end].to_owned(), turn: None, }))
}

///|
/// Whether it takes away whole blocks and leaves no text where they were.
fn Edit::takes_blocks(self : Edit) -> Bool {
  !(self.from is At(_)) &&
  self.inserted.is_empty() &&
  !self.removed.blocks.is_empty()
}

///|
/// Pieces with the places between them.
priv struct Line {
  start : Start
  to : Gap
  ops : Array[Op]
  /// The place before each op, and after the last one, when it is in a text.
  places : Array[(Pos, Start)?]
  /// Whether an edit that does something there has to take this one with it: all that is not kept,
  /// and text that is but gets the block after it, or becomes code or stops being code.
  taken : Array[Bool]
}

///|
fn Line::Line(from : Gap, start : Start, to : Gap, ops : Array[Op]) -> Line {
  let places : Array[(Pos, Start)?] = []
  let mut place : (Pos, Start)? = if from is At(pos) {
    Some((pos, start))
  } else {
    None
  }
  let taken = []
  let mut code = start is Code
  // Where a mark became the one of a block that follows.
  let became : Map[UInt64, Int32] = Map([])
  for i, op in ops {
    places.push(place)
    taken.push(
      match op {
        Keep(Text(_)) => place is Some((_, start)) && code != (start is Code)
        Keep(_) => false
        _ => true
      },
    )
    match op {
      Change(Mark(was), Mark(now)) if was.id != now.id => became[now.id] = i
      Del(Mark(block)) if became.get(block.id) is Some(from) =>
        for k in from..<i {
          taken[k] = true
        }
      _ => ()
    }
    if op.after() is Some(Mark(block)) {
      code = block.body is Code(_, _)
    }
    match op.before() {
      Some(Mark(block)) =>
        place = if block.body.is_text() {
          Some(({ text: block.id, offset: 0, }, block.start()))
        } else {
          None
        }
      Some(Text(text)) =>
        place = place.map(place => {
          let (pos, start) = place
          ({ ..pos, offset: pos.offset + text.length(), }, start)
        })
      None => ()
    }
  }
  places.push(place)
  { start, to, ops, places, taken, }
}

///|
/// The gap before the next mark that was there.
fn Line::boundary(self : Line, i : Int32) -> Gap {
  for op in self.ops[i:] {
    if op.before() is Some(Mark(block)) {
      return Before(block.id)
    }
  }
  self.to
}

///|
/// The edit that the ops from `start` to before `end` make.
fn Line::edit(self : Line, start : Int32, end : Int32, near : Pos) -> Edit {
  let (from, starts) = match self.places[start] {
    Some((pos, starts)) => (Gap::At(pos), starts)
    None =>
      (
        self.boundary(start),
        if self.start is Top &&
          self.ops[:start].iter().all(op => op.before() is None) {
          Start::Top
        } else {
          Other
        },
      )
  }
  let ops = self.ops[start:end]
  let mut in_atom = false
  for op in ops {
    if op.after() is Some(Mark(block)) {
      in_atom = !block.body.is_text()
    }
  }
  let to = if in_atom {
    // No text goes on in what comes last, so it ends behind the text that is there.
    self.boundary(end)
  } else if ops.iter().all(op => op is Ins(_)) {
    from
  } else {
    match (self.ops.get(end), self.places[end]) {
      (Some(Keep(Mark(block)) | Change(Mark(block), _)), _) => Before(block.id)
      (Some(_), Some((pos, _))) => At(pos)
      // The text that the stretch ends in can have gone on in another block.
      (None, Some((pos, _))) if self.to is At(_) => At(pos)
      _ => self.to
    }
  }
  {
    from,
    to,
    removed: slice_of(ops.iter().filter_map(op => op.before())),
    inserted: slice_of(ops.iter().filter_map(op => op.after())),
    near,
    start: starts,
    cell: None,
  }
}

///|
/// The step in parts, one for each stretch without text that stays, the last stretch first. So a
/// peer that hears of their edits knows what stayed. A step that takes a block to a place behind
/// stays one, for the block cannot be in both.
fn Step::split(self : Step) -> Array[Step] {
  guard self.delta is Some({ ops, turn: None, }) else { return [self] }
  let gone : Map[UInt64, Int32] = Map([])
  for i, op in ops {
    match op {
      Del(Mark(block)) => gone[block.id] = i
      Change(Mark(was), Mark(now)) if was.id != now.id => gone[was.id] = i
      _ => ()
    }
  }
  let line = Line(self.edit.from, self.edit.start, self.edit.to, ops)
  let out = []
  let mut end = ops.length()
  while end > 0 {
    if !line.taken[end - 1] {
      end -= 1
      continue
    }
    let mut start = end - 1
    while start > 0 && line.taken[start - 1] {
      start -= 1
    }
    for op in ops[start:end] {
      if op is (Ins(Mark(block)) | Change(_, Mark(block))) &&
        gone.get(block.id) is Some(i) &&
        i < start {
        return [self]
      }
    }
    out.push(
      Step(
        line.edit(start, end, self.edit.near),
        delta={ ops: ops[start:end].to_owned(), turn: None, },
        cells=self.cells,
      ),
    )
    end = start
  }
  out
}
