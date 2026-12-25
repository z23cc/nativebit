///|
/// A piece of a document that is read as one line: the opening mark of a block, which is a block
/// without text, or some text. A mark is one unit long, and so is a unit of the text.
#derive(Eq)
priv enum Piece {
  Mark(Block)
  Text(Inlines)
}

///|
fn Piece::length(self : Piece) -> Int32 {
  match self {
    Mark(_) => 1
    Text(text) => text.length()
  }
}

///|
fn Piece::part(self : Piece, from : Int32, to : Int32) -> Piece {
  match self {
    Mark(_) => self
    Text(text) => Text(text.slice(from, to))
  }
}

///|
/// What an edit does to a piece. In `Change` both have the same units, with another style, kind or
/// place in a list.
priv enum Op {
  Keep(Piece)
  Change(Piece, Piece)
  Del(Piece)
  Ins(Piece)
}

///|
fn Op::before(self : Op) -> Piece? {
  match self {
    Keep(piece) | Change(piece, _) | Del(piece) => Some(piece)
    Ins(_) => None
  }
}

///|
fn Op::after(self : Op) -> Piece? {
  match self {
    Keep(piece) | Change(_, piece) | Ins(piece) => Some(piece)
    Del(_) => None
  }
}

///|
/// Two groups of blocks beside each other that change places: the units from `from` to before
/// `middle`, and those from there to before `to`, counted in what was there before.
priv struct Turn {
  from : Int32
  middle : Int32
  to : Int32
}

///|
/// What an edit does, piece by piece, in the order of what was there before. It says more than the
/// two slices of an `Edit`: which of the text is the same text as before.
priv struct Delta {
  ops : Array[Op]
  turn : Turn?
}

///|
/// How far two texts are the same at their start, and then at their end. The style may differ.
fn shared_ends(a : Inlines, b : Inlines) -> (Int32, Int32) {
  let most = a.length().min(b.length())
  let mut start = 0
  while start < most && same_unit(a, start, b, start) {
    start += 1
  }
  if splits_pair(a.text, start) || splits_pair(b.text, start) {
    start -= 1
  }
  let end = shared_end(a, a.length(), b, b.length(), from=start)
  (start, end)
}

///|
fn same_unit(a : Inlines, i : Int32, b : Inlines, j : Int32) -> Bool {
  let unit = a.text.code_unit_at(i)
  unit == b.text.code_unit_at(j) &&
  (unit != '\u{FFFC}' || a.atom_at(i) == b.atom_at(j))
}

///|
/// How much of the text before `i` in `a` is before `j` in `b`, up to `from` in both.
fn shared_end(
  a : Inlines,
  i : Int32,
  b : Inlines,
  j : Int32,
  from~ : Int32 = 0,
) -> Int32 {
  let most = i.min(j) - from
  let mut n = 0
  while n < most && same_unit(a, i - 1 - n, b, j - 1 - n) {
    n += 1
  }
  if splits_pair(a.text, i - n) || splits_pair(b.text, j - n) {
    n -= 1
  }
  n
}

///|
fn Inlines::atom_at(self : Inlines, offset : Int32) -> Atom? {
  self.run_at(offset).bind(run => run.atom)
}

///|
/// The same text before and after.
fn same_text(ops : Array[Op], was : Inlines, now : Inlines) -> Unit {
  if !was.is_empty() {
    ops.push(
      if was == now {
        Keep(Text(was))
      } else {
        Change(Text(was), Text(now))
      },
    )
  }
}

///|
/// What became of a text: what both share at the start and the end is the same text, and all of it
/// is when atoms and what stands for them are the only difference.
fn text_ops(ops : Array[Op], was : Inlines, now : Inlines) -> Unit {
  if was.is_empty() && now.is_empty() {
    return
  }
  let (start, end) = shared_ends(was, now)
  same_text(ops, was.slice(0, start), now.slice(0, start))
  let was_middle = was.slice(start, was.length() - end)
  let now_middle = now.slice(start, now.length() - end)
  if !same_lines(ops, [Text(was_middle)], [Text(now_middle)]) {
    if !was_middle.is_empty() {
      ops.push(Del(Text(was_middle)))
    }
    if !now_middle.is_empty() {
      ops.push(Ins(Text(now_middle)))
    }
  }
  same_text(
    ops,
    was.slice(was.length() - end, was.length()),
    now.slice(now.length() - end, now.length()),
  )
}

///|
/// Keeps the longest row of words that both texts have, unless there are too many to compare. It
/// goes by the two texts alone, for all peers have to agree.
fn word_ops(ops : Array[Op], was : Inlines, now : Inlines) -> Unit {
  let (a, b) = (was.words(), now.words())
  if a.length() > 16384 / b.length() {
    return ops.append([Del(Text(was)), Ins(Text(now))])
  }
  let (n, m) = (a.length(), b.length())
  let same = (x : Inlines, y : Inlines) => {
    x.text == y.text && x.atom_at(0) == y.atom_at(0)
  }
  let rest = Array::makei(n + 1, _ => Array::make(m + 1, 0))
  for i = n - 1; i >= 0; i = i - 1 {
    for j = m - 1; j >= 0; j = j - 1 {
      rest[i][j] = if same(a[i], b[j]) {
        rest[i + 1][j + 1] + 1
      } else {
        rest[i + 1][j].max(rest[i][j + 1])
      }
    }
  }
  for i = 0, j = 0; i < n || j < m; {
    if i < n && j < m && same(a[i], b[j]) {
      same_text(ops, a[i], b[j])
      continue i + 1, j + 1
    } else if j == m || (i < n && rest[i + 1][j] >= rest[i][j + 1]) {
      ops.push(Del(Text(a[i])))
      continue i + 1, j
    }
    ops.push(Ins(Text(b[j])))
    continue i, j + 1
  }
}

///|
/// The words, and each other character as one.
fn Inlines::words(self : Inlines) -> Array[Inlines] {
  let out = []
  let is_word = (at : Int32) => is_word(self.text[at].to_int())
  for from = 0, at = 0; at < self.length(); {
    let next = @graphemes.next_boundary(self.text, at)
    if next == self.length() || !is_word(at) || !is_word(next) {
      out.push(self.slice(from, next))
      continue next, next
    }
    continue from, next
  }
  out
}

///|
fn mark_ops(ops : Array[Op], was : Block, now : Block) -> Unit {
  let (was, now) = (was.mark(), now.mark())
  ops.push(
    if was == now {
      Keep(Mark(was))
    } else {
      Change(Mark(was), Mark(now))
    },
  )
}

///|
fn Slice::pieces(self : Slice) -> Array[Piece] {
  let out = []
  if !self.head.is_empty() {
    out.push(Piece::Text(self.head))
  }
  for block in self.blocks {
    block.add_pieces(out)
  }
  out
}

///|
fn Block::add_pieces(self : Block, out : Array[Piece]) -> Unit {
  out.push(Mark(self.mark()))
  if self.body.inlines() is Some(text) && !text.is_empty() {
    out.push(Text(text))
  }
}

///|
/// The text of pieces, with the label of an atom and a line for each block but a first one.
fn lines_of(pieces : Array[Piece]) -> String {
  let out = StringBuilder()
  for i, piece in pieces {
    match piece {
      Mark(_) => if i > 0 { out.write_char('\n') }
      Text(text) => out.write_string(text.plain_text())
    }
  }
  out.to_string()
}

///|
/// Pairs up two stretches that say the same in lines of plain text, as when paragraphs become one
/// block of code. The first piece is a mark in both or in none. `false` when they do not.
fn same_lines(ops : Array[Op], was : Array[Piece], now : Array[Piece]) -> Bool {
  let has_text = (pieces : Array[Piece]) => {
    pieces.iter().any(piece => piece is Text(text) && !text.is_empty())
  }
  guard has_text(was) &&
    has_text(now) &&
    (was[0] is Mark(_)) == (now[0] is Mark(_)) &&
    lines_of(was) == lines_of(now) else {
    return false
  }
  let a = Reader(was)
  let b = Reader(now)
  while true {
    match (a.next_piece(), b.next_piece()) {
      (None, None) => break
      (Some(x), Some(y)) =>
        match (x.atom, y.atom) {
          (Some(p), Some(q)) if p == q => {
            a.skip(1)
            b.skip(1)
            same_text(ops, x.text(1), y.text(1))
          }
          (Some(atom), _) => {
            a.skip(1)
            ops.push(Del(Text(x.text(1))))
            b.take_all(atom.label().length(), piece => ops.push(Ins(piece)))
          }
          (None, Some(atom)) => {
            b.skip(1)
            a.take_all(atom.label().length(), piece => ops.push(Del(piece)))
            ops.push(Ins(Text(y.text(1))))
          }
          (None, None) =>
            if x.piece is Text(_) && y.piece is Text(_) {
              let n = x.length.min(y.length)
              a.skip(n)
              b.skip(n)
              same_text(ops, x.text(n), y.text(n))
            } else {
              // A line ends here in both, by a mark or by a line break.
              a.skip(1)
              b.skip(1)
              ops.push(Del(x.unit()))
              ops.push(Ins(y.unit()))
            }
        }
      // Only what shows nothing is left.
      (Some(x), None) => {
        a.skip(x.length)
        ops.push(Del(x.rest()))
      }
      (None, Some(y)) => {
        b.skip(y.length)
        ops.push(Ins(y.rest()))
      }
    }
  }
  true
}

///|
/// Reads pieces from the front, an atom at a time.
priv struct Reader {
  pieces : Array[Piece]
  mut at : Int32
  mut offset : Int32
}

///|
fn Reader::Reader(pieces : Array[Piece]) -> Reader {
  { pieces, at: 0, offset: 0, }
}

///|
/// What comes next: up to the end of the piece or of the run, and the atom if it is one.
priv struct Coming {
  piece : Piece
  offset : Int32
  length : Int32
  atom : Atom?
}

///|
fn Coming::text(self : Coming, n : Int32) -> Inlines {
  match self.piece {
    Text(text) => text.slice(self.offset, self.offset + n)
    Mark(_) => no_inlines
  }
}

///|
fn Coming::unit(self : Coming) -> Piece {
  self.piece.part(self.offset, self.offset + 1)
}

///|
fn Coming::rest(self : Coming) -> Piece {
  self.piece.part(self.offset, self.offset + self.length)
}

///|
fn Reader::next_piece(self : Reader) -> Coming? {
  guard self.pieces.get(self.at) is Some(piece) else { return None }
  match piece {
    Mark(_) => Some({ piece, offset: 0, length: 1, atom: None, })
    Text(text) =>
      text
      .run_at(self.offset)
      .map(run => {
        piece,
        offset: self.offset,
        length: run.end - self.offset,
        atom: run.atom,
      })
  }
}

///|
fn Reader::skip(self : Reader, n : Int32) -> Unit {
  self.offset += n
  while self.pieces.get(self.at) is Some(piece) && self.offset >= piece.length() {
    self.offset -= piece.length()
    self.at += 1
  }
}

///|
fn Reader::take_all(self : Reader, n : Int32, f : (Piece) -> Unit) -> Unit {
  let mut left = n
  while left > 0 && self.next_piece() is Some(next) {
    let n = next.length.min(left)
    f(next.piece.part(next.offset, next.offset + n))
    self.skip(n)
    left -= n
  }
}

///|
/// Which text of an edit is the same text before and after. A block is known by its id, and its
/// text by `text_ops`.
fn Edit::delta(self : Edit) -> Delta {
  let { removed, inserted, .. } = self
  let ops : Array[Op] = []
  let was = removed.blocks
  let now = inserted.blocks
  if self.turned() is Some({ from, middle, to, }) {
    text_ops(ops, removed.head, inserted.head)
    // How many units are before each block.
    let units = [removed.head.length()]
    for i, block in was {
      units.push(units[i] + block.units())
      let there = if i < from || i >= to {
        i
      } else if i < middle {
        i + to - middle
      } else {
        i + from - middle
      }
      row_ops(ops, block, now[there])
    }
    return {
      ops,
      turn: Some({ from: units[from], middle: units[middle], to: units[to], }),
    }
  }
  let place : Map[UInt64, Int32] = Map([])
  for i, block in was {
    place[block.id] = i
  }
  if !now.iter().any(block => place.contains(block.id)) &&
    same_lines(ops, removed.pieces(), inserted.pieces()) {
    return { ops, turn: None, }
  }
  if other_marks(ops, removed, inserted) {
    return { ops, turn: None, }
  }
  // The text behind the edit can be in both slices, where it became code or stopped being code.
  let same_place = match (was.last(), now.last()) {
    (None, None) => true
    (Some(a), Some(b)) if a.id == b.id => true
    // Each is somewhere else in the other slice, with its own text.
    (a, b) =>
      (a is Some(a) && now.iter().any(block => block.id == a.id)) ||
      (b is Some(b) && place.contains(b.id))
  }
  let (removed, inserted, tail) = if same_place {
    (removed, inserted, [])
  } else {
    let (n, m, tail) = tail_ops(removed.last_text(), inserted.last_text())
    (removed.without_end(n), inserted.without_end(m), tail)
  }
  text_ops(ops, removed.head, inserted.head)
  blocks_ops(ops, removed.blocks[:], inserted.blocks[:])
  ops.append(tail)
  { ops, turn: None, }
}

///|
/// What became of blocks, each known by its id.
fn blocks_ops(
  ops : Array[Op],
  was : ArrayView[Block],
  now : ArrayView[Block],
) -> Unit {
  let place : Map[UInt64, Int32] = Map([])
  for i, block in was {
    place[block.id] = i
  }
  let mut next = 0
  let gone = (to : Int32) => {
    while next < to {
      let pieces = []
      was[next].add_pieces(pieces)
      for piece in pieces {
        ops.push(Del(piece))
      }
      next += 1
    }
  }
  // How far the blocks go that are before the next one that stays.
  let ends = Array::make(now.length(), was.length())
  for k = now.length() - 2; k >= 0; k = k - 1 {
    ends[k] = match place.get(now[k + 1].id) {
      Some(i) => i
      None => ends[k + 1]
    }
  }
  for k, block in now {
    match place.get(block.id) {
      Some(i) if i >= next => {
        gone(i)
        row_ops(ops, was[i], block)
        next = i + 1
      }
      _ => {
        gone(ends[k])
        let pieces = []
        block.add_pieces(pieces)
        for piece in pieces {
          ops.push(Ins(piece))
        }
      }
    }
  }
  gone(was.length())
}

///|
/// The blocks of a slice without their text, each with the place in the text of the slice where it
/// starts, and that text.
fn Slice::marks(self : Slice) -> (Array[(Int32, Block)], Inlines) {
  let texts = [self.head]
  let mut at = self.head.length()
  let marks = []
  for block in self.blocks {
    marks.push((at, block.mark()))
    if block.body.inlines() is Some(text) {
      texts.push(text)
      at += text.length()
    }
  }
  (marks, Inlines::concat(texts))
}

///|
/// Pairs up two stretches with the same text in other blocks, as when a block is split or joined
/// with the one before. `false` when the text is not the same, or each block has what it had.
fn other_marks(ops : Array[Op], removed : Slice, inserted : Slice) -> Bool {
  let (was, text) = removed.marks()
  let (now, text_now) = inserted.marks()
  guard !text.is_empty() &&
    text.text == text_now.text &&
    shared_ends(text, text_now).0 == text.length() &&
    !(was.length() == now.length() &&
    was
    .iter()
    .zip(now.iter())
    .all(pair => pair.0.0 == pair.1.0 && pair.0.1.id == pair.1.1.id)) else {
    return false
  }
  let ids = (marks : Array[(Int32, Block)]) => {
    let ids : Map[UInt64, Unit] = Map([])
    for mark in marks {
      ids[mark.1.id] = ()
    }
    ids
  }
  let was_ids = ids(was)
  let now_ids = ids(now)
  let mut i = 0
  let mut j = 0
  let mut at = 0
  while true {
    let here = (marks : Array[(Int32, Block)], from : Int32) => {
      let mut to = from
      while marks.get(to) is Some((start, _)) && start == at {
        to += 1
      }
      marks[from:to].iter().map(mark => mark.1).collect()
    }
    let a = here(was, i)
    let b = here(now, j)
    i += a.length()
    j += b.length()
    // The text goes on in the last block of each.
    let last = if a.last() is Some(x) &&
      b.last() is Some(y) &&
      x.body.is_text() &&
      y.body.is_text() &&
      !now_ids.contains(x.id) &&
      !was_ids.contains(y.id) {
      ignore(a.pop())
      ignore(b.pop())
      Some((x, y))
    } else {
      None
    }
    blocks_ops(ops, a[:], b[:])
    if last is Some((x, y)) {
      mark_ops(ops, x, y)
    }
    if at == text.length() {
      break
    }
    let to = (marks : Array[(Int32, Block)], k : Int32) => {
      marks.get(k).map_or(text.length(), mark => mark.0)
    }
    let end = to(was, i).min(to(now, j))
    same_text(ops, text.slice(at, end), text_now.slice(at, end))
    at = end
  }
  true
}

///|
fn Slice::last_text(self : Slice) -> Inlines {
  match self.blocks.last() {
    Some(block) => block.body.inlines().unwrap_or(no_inlines)
    None => self.head
  }
}

///|
/// The slice without the last `n` units of its text.
fn Slice::without_end(self : Slice, n : Int32) -> Slice {
  if n == 0 {
    return self
  }
  let text = self.last_text()
  let text = text.slice(0, text.length() - n)
  let blocks = self.blocks.iter().collect()
  guard blocks.pop() is Some(block) else { return { ..self, head: text, } }
  blocks.push({ ..block, body: block.body.with_inlines(text), })
  { ..self, blocks: ReadOnlyArray::from_array(blocks), }
}

///|
/// The text that both end in, where an atom is the same as its label: how long it is in each, and
/// what became of it.
fn tail_ops(was : Inlines, now : Inlines) -> (Int32, Int32, Array[Op]) {
  let parts : Array[Array[Op]] = []
  let mut i = was.length()
  let mut j = now.length()
  while true {
    let part : Array[Op] = []
    let n = shared_end(was, i, now, j)
    if n > 0 {
      same_text(part, was.slice(i - n, i), now.slice(j - n, j))
      i -= n
      j -= n
    } else if was.ends_as(i, now, j) is Some(n) {
      part.push(Del(Text(was.slice(i - 1, i))))
      if n > 0 {
        part.push(Ins(Text(now.slice(j - n, j))))
      }
      i -= 1
      j -= n
    } else if now.ends_as(j, was, i) is Some(n) {
      if n > 0 {
        part.push(Del(Text(was.slice(i - n, i))))
      }
      part.push(Ins(Text(now.slice(j - 1, j))))
      i -= n
      j -= 1
    } else {
      break
    }
    parts.push(part)
  }
  (was.length() - i, now.length() - j, parts.rev().flatten())
}

///|
/// How long the label is, if there is an atom before `end` and its label is before `other_end`.
fn Inlines::ends_as(
  self : Inlines,
  end : Int32,
  other : Inlines,
  other_end : Int32,
) -> Int32? {
  guard self.atom_at(end - 1) is Some(atom) else { return None }
  let label = atom.label()
  let start = other_end - label.length()
  if start >= 0 && other.text[start:other_end] == label {
    Some(label.length())
  } else {
    None
  }
}

///|
fn row_ops(ops : Array[Op], was : Block, now : Block) -> Unit {
  mark_ops(ops, was, now)
  text_ops(
    ops,
    was.body.inlines().unwrap_or(no_inlines),
    now.body.inlines().unwrap_or(no_inlines),
  )
}

///|
/// How long the block is as a piece of the line.
fn Block::units(self : Block) -> Int32 {
  1 + self.body.raw_text().length()
}

///|
fn Slice::units(self : Slice) -> Int32 {
  self.blocks
  .iter()
  .fold(init=self.head.length(), (n, block) => n + block.units())
}

///|
/// The two groups of blocks when the edit makes two change places, as a `Turn` counted in blocks.
/// Those around them are where they were.
fn Edit::turned(self : Edit) -> Turn? {
  let was = self.removed.blocks
  let now = self.inserted.blocks
  guard was.length() == now.length() else { return None }
  let mut from = 0
  let mut to = was.length()
  while from < to && was[from].id == now[from].id {
    from += 1
  }
  while to > from && was[to - 1].id == now[to - 1].id {
    to -= 1
  }
  // The text of the last block can go on behind the edit.
  guard from < to && (to < was.length() || !(self.to is At(_))) else {
    return None
  }
  let mut middle = from
  while middle < to && was[middle].id != now[from].id {
    middle += 1
  }
  for i in from..<to {
    if was[from + (i - from + middle - from) % (to - from)].id != now[i].id {
      return None
    }
  }
  Some({ from, middle, to, })
}

///|
/// The same without a turn: the first group goes, and comes again behind the other one.
fn Delta::flat(self : Delta) -> Delta {
  guard self.turn is Some(turn) else { return self }
  let ops = []
  let moved = []
  let mut at = 0
  for op in self.ops {
    if at >= turn.to {
      ops.append(moved)
      moved.clear()
    }
    let first = at >= turn.from && at < turn.middle
    if op.before() is Some(piece) {
      at += piece.length()
      if first {
        ops.push(Del(piece))
      } else {
        ops.push(op)
        continue
      }
    } else if !first {
      ops.push(op)
      continue
    }
    if op.after() is Some(piece) {
      moved.push(Ins(piece))
    }
  }
  ops.append(moved)
  { ops, turn: None, }
}

///|
/// The same with one piece where text of one kind of change comes in several.
fn packed(ops : Array[Op]) -> Array[Op] {
  let out : Array[Op] = []
  let kind = (op : Op) => {
    match op {
      Keep(Text(_)) => 1
      Change(Text(_), Text(_)) => 2
      Del(Text(_)) => 3
      Ins(Text(_)) => 4
      _ => 0
    }
  }
  let mut i = 0
  while i < ops.length() {
    let of_kind = kind(ops[i])
    let mut end = i + 1
    while of_kind != 0 && end < ops.length() && kind(ops[end]) == of_kind {
      end += 1
    }
    if end == i + 1 {
      out.push(ops[i])
    } else {
      let join = (piece : (Op) -> Piece?) => {
        Inlines::concat(
          ops[i:end]
          .iter()
          .filter_map(op => {
            match piece(op) {
              Some(Text(text)) => Some(text)
              _ => None
            }
          })
          .collect(),
        )
      }
      out.push(
        match of_kind {
          1 => Keep(Text(join(op => op.before())))
          2 =>
            Change(Text(join(op => op.before())), Text(join(op => op.after())))
          3 => Del(Text(join(op => op.before())))
          _ => Ins(Text(join(op => op.after())))
        },
      )
    }
    i = end
  }
  out
}

///|
/// The pieces as a slice.
fn slice_of(pieces : Iter[Piece]) -> Slice {
  let parts : Array[Inlines] = []
  let mut head = no_inlines
  let mut open : Block? = None
  let blocks = []
  let close = () => {
    let text = Inlines::concat(parts)
    parts.clear()
    match open {
      None => head = text
      Some(block) =>
        blocks.push(
          if text.is_empty() {
            block
          } else {
            { ..block, body: block.body.with_inlines(text), }
          },
        )
    }
  }
  for piece in pieces {
    match piece {
      Text(text) => parts.push(text)
      Mark(block) => {
        close()
        open = Some(block)
      }
    }
  }
  close()
  { ..no_slice, head, blocks: ReadOnlyArray::from_array(blocks), }
}
