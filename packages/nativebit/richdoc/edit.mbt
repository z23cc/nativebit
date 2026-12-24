///|
/// A place in a document: a text by its id, today that of its block, and a UTF-16 offset in it. A
/// block that is an atom has the places 0, before it, and 1, after it. An edit of another block
/// leaves a `Pos` as it is.
#derive(Eq, Debug)
pub(all) struct Pos {
  text : UInt64
  offset : Int32
}

///|
/// Where an edit starts or ends. A document reads as one line: for each block an opening mark, its
/// id with its levels and its kind, and then its text.
#derive(Eq, Debug)
pub(all) enum Gap {
  /// Right before the opening mark of the block.
  Before(UInt64)
  /// In the text of a block that is no atom.
  At(Pos)
  /// After the last block.
  End
}

///|
/// A stretch of a document. `head` is text that goes on in the block before it, and then come
/// blocks. The text after the stretch goes on in the last of them.
#derive(Eq, Debug)
pub(all) struct Slice {
  head : Inlines
  blocks : ReadOnlyArray[Block]
}

///|
/// A slice of text that starts no block.
pub fn Slice::text(head : Inlines) -> Slice {
  { head, blocks: [], }
}

///|
pub fn Slice::is_empty(self : Slice) -> Bool {
  self.head.is_empty() && self.blocks.is_empty()
}

///|
let no_slice : Slice = { head: no_inlines, blocks: [], }

///|
/// The one way a document changes: what is between two places becomes `inserted`. An editor makes
/// each edit fit its document first, so the parts of an edit are read-only here, and an edit from a
/// peer is made to fit again.
///
/// Swapping `removed` and `inserted` undoes it, with all ids.
#derive(Eq, Debug)
pub struct Edit {
  from : Gap
  to : Gap
  removed : Slice
  inserted : Slice
  /// Where a place goes when its block went and nothing came for it.
  priv near : Pos
  priv start : Start
}

///|
/// What is right before an edit, as far as `transform` has to know it.
#derive(Eq, Debug)
priv enum Start {
  /// Nothing: it starts before the first block.
  Top
  /// Text of a block of code.
  Code
  Other
}

///|
fn Slice::end(self : Slice, from : Gap, near : Pos) -> Pos {
  match self.blocks.last() {
    Some(last) => { text: last.id, offset: last.extent(), }
    None =>
      match from {
        At(pos) => { ..pos, offset: pos.offset + self.head.length(), }
        _ => near
      }
  }
}

///|
fn Slice::start(self : Slice, from : Gap, near : Pos) -> Pos {
  match from {
    At(pos) => pos
    _ =>
      match self.blocks.get(0) {
        Some(first) => { text: first.id, offset: 0, }
        None => near
      }
  }
}

///|
/// Where a place is after the edit. The text around it keeps it:
///
/// - A place outside of what was removed keeps its text.
/// - In a block that comes back under the same id, and in the text where the edit starts, it stays
///   with what is the same at the start and the end. So a mark, another kind or a move of the block
///   does not touch it.
/// - In the text where the edit ends it stays with what is the same at the end, also when that is in
///   another block now, as when code is joined to a paragraph.
/// - Otherwise it goes to the start of what was inserted or, with `after`, to its end, both without
///   the text that is the same there. So two places of a text never change their order.
/// - The start of what was removed goes to the start and its end to the end. When nothing was
///   removed the two are one place, and `after` decides.
pub fn Edit::map(self : Edit, pos : Pos, after~ : Bool) -> Pos {
  if self.to is At(to) && to.text == pos.text && pos.offset >= to.offset {
    if !after && pos == to && self.from == self.to {
      return pos
    }
    let end = self.inserted.end(self.from, self.near)
    return { ..end, offset: end.offset + pos.offset - to.offset, }
  }
  if self.from is At(from) && from.text == pos.text {
    if pos.offset <= from.offset {
      return pos
    }
    let was = self.removed.head
    let now = self.inserted.head
    let offset = pos.offset - from.offset
    return if self.removed.blocks.is_empty() && self.inserted.blocks.is_empty() {
      { ..pos, offset: from.offset + moved_in_text(was, now, offset, after), }
    } else if offset <= self.head_start() {
      pos
    } else {
      self.from_end(pos).unwrap_or(self.collapse(after))
    }
  }
  guard self.removed.blocks.iter().find_first(b => b.id == pos.text)
    is Some(old) else {
    return pos
  }
  match self.inserted.blocks.iter().find_first(b => b.id == pos.text) {
    Some(new) if new.body.is_text() == old.body.is_text() =>
      if new.body.raw_text() == old.body.raw_text() {
        pos
      } else {
        let was = old.body.inlines().unwrap_or(no_inlines)
        let now = new.body.inlines().unwrap_or(no_inlines)
        { ..pos, offset: moved_in_text(was, now, pos.offset, after), }
      }
    _ => self.from_end(pos).unwrap_or(self.collapse(after))
  }
}

///|
/// Where a place before `to` is when the text from there to the end came back at the end of what was
/// inserted.
fn Edit::from_end(self : Edit, pos : Pos) -> Pos? {
  guard self.to is At(to) && to.text == pos.text else { return None }
  let back = to.offset - pos.offset
  guard back <= self.tail() else { return None }
  let end = self.inserted.end(self.from, self.near)
  Some({ ..end, offset: end.offset - back, })
}

///|
/// How much text at the start of what was removed is there again.
fn Edit::head_start(self : Edit) -> Int32 {
  shared_ends(self.removed.head, self.inserted.head).0
}

///|
/// How much text at the end of what was removed came back at the end of what was inserted. The text
/// at the start, which is there again, is not counted twice.
fn Edit::tail(self : Edit) -> Int32 {
  let last = (slice : Slice) => {
    match slice.blocks.last() {
      Some(block) => block.body.inlines()
      None => Some(slice.head.slice(self.head_start(), slice.head.length()))
    }
  }
  guard self.to is At(_) &&
    last(self.removed) is Some(was) &&
    last(self.inserted) is Some(now) else {
    return 0
  }
  shared_end(was, was.length(), now, now.length())
}

///|
/// Where an offset in the text of a block is when the block has another text.
fn moved_in_text(
  old : Inlines,
  new : Inlines,
  offset : Int32,
  after : Bool,
) -> Int32 {
  let ops = []
  text_ops(ops, old, new)
  let mut was = 0
  let mut now = 0
  for i, op in ops {
    let come = op.after().map_or(0, piece => piece.length())
    match op.before() {
      None =>
        // Text in place of other text ends where that did.
        if offset == was && !after && !(i > 0 && ops[i - 1] is Del(_)) {
          return now
        }
      Some(piece) => {
        if offset < was + piece.length() {
          return if come > 0 {
            now + offset - was
          } else if after && offset > was && ops.get(i + 1) is Some(Ins(next)) {
            now + next.length()
          } else {
            now
          }
        }
        was += piece.length()
      }
    }
    now += come
  }
  now
}

///|
fn Edit::collapse(self : Edit, after : Bool) -> Pos {
  if after {
    let end = self.inserted.end(self.from, self.near)
    { ..end, offset: end.offset - self.tail(), }
  } else {
    let start = self.inserted.start(self.from, self.near)
    { ..start, offset: start.offset + self.head_start(), }
  }
}

///|
/// Which text is the same text after an edit, and where it is then.
struct Kept {
  /// For each block that the edit has text of: from where to where, in order, and the place now.
  texts : Map[UInt64, Array[(Int32, Int32, Pos)]]
}

///|
pub fn Edit::kept(self : Edit) -> Kept {
  let texts : Map[UInt64, Array[(Int32, Int32, Pos)]] = Map([])
  let of_block = (id : UInt64) => texts.get_or_init(id, () => [])
  let start = if self.from is At(pos) {
    of_block(pos.text).push((0, pos.offset, { ..pos, offset: 0, }))
    pos
  } else {
    self.near
  }
  let mut was = start
  let mut now = start
  for op in self.delta().ops {
    let (before, after) = (op.before(), op.after())
    if before is Some(Mark(block)) {
      ignore(of_block(block.id))
      was = { text: block.id, offset: 0, }
    }
    if after is Some(Mark(block)) {
      now = { text: block.id, offset: 0, }
    }
    if before is Some(Mark(a)) &&
      after is Some(Mark(b)) &&
      !a.body.is_text() &&
      !b.body.is_text() {
      of_block(a.id).push((0, 1, now))
    }
    let from = was
    if before is Some(Text(text)) {
      was = { ..was, offset: was.offset + text.length(), }
      if after is Some(_) {
        of_block(was.text).push((from.offset, was.offset, now))
      }
    }
    if after is Some(Text(text)) {
      now = { ..now, offset: now.offset + text.length(), }
    }
  }
  if self.to is At(to) {
    of_block(to.text).push(
      (to.offset, 0x7FFF_FFFF, self.inserted.end(self.from, self.near)),
    )
  }
  { texts, }
}

///|
/// What of the text between two offsets of a block is still there: from where to where it was, and
/// where it starts now. Each unit has at most one place, so no two of these overlap.
pub fn Kept::find(
  self : Kept,
  text : UInt64,
  from : Int32,
  to : Int32,
) -> Array[(Int32, Int32, Pos)] {
  guard from < to else { return [] }
  guard self.texts.get(text) is Some(kept) else {
    return [(from, to, { text, offset: from, })]
  }
  let out : Array[(Int32, Int32, Pos)] = []
  for part in kept {
    let (start, end, pos) = part
    let a = start.max(from)
    let b = end.min(to)
    guard a < b else { continue }
    let pos = { ..pos, offset: pos.offset + a - start, }
    if out.last() is Some((first, last, before)) &&
      last == a &&
      before.text == pos.text &&
      before.offset + a - first == pos.offset {
      out[out.length() - 1] = (first, b, before)
    } else {
      out.push((a, b, pos))
    }
  }
  out
}

///|
/// The edit that takes this one back.
fn Edit::inverse(self : Edit) -> Edit {
  let from = match self.from {
    At(_) => self.from
    _ =>
      match self.inserted.blocks.get(0) {
        Some(first) => Before(first.id)
        None => self.to
      }
  }
  let to = match self.to {
    At(_) => At(self.inserted.end(self.from, self.near))
    _ => self.to
  }
  { ..self, from, to, removed: self.inserted, inserted: self.removed, }
}

///|
/// The blocks of an editor, with the place of each id.
priv struct Blocks {
  list : Array[Block]
  /// The place of each block. It is right for the first `numbered` blocks, and may be of before
  /// some edits for the others.
  index : Map[UInt64, Int32]
  mut numbered : Int32
}

///|
fn Blocks::Blocks(document : Document) -> Blocks {
  let list = document.blocks.iter().collect()
  let index = Map([], capacity=list.length())
  for i, block in list {
    index[block.id] = i
  }
  { list, index, numbered: list.length(), }
}

///|
fn Blocks::find(self : Blocks, id : UInt64) -> Int32? {
  guard self.index.get(id) is Some(i) else { return None }
  if i < self.list.length() && self.list[i].id == id {
    return Some(i)
  }
  while self.numbered < self.list.length() {
    let i = self.numbered
    self.index[self.list[i].id] = i
    self.numbered += 1
    if self.list[i].id == id {
      return Some(i)
    }
  }
  None
}

///|
/// An end of an edit, looked up: before block `block`, or at `offset` in its text.
priv struct Place {
  block : Int32
  offset : Int32?
  gap : Gap
}

///|
fn Blocks::boundary(self : Blocks, i : Int32) -> Gap {
  if i < self.list.length() {
    Before(self.list[i].id)
  } else {
    End
  }
}

///|
/// The gap at a place, which may be an edge of an atom.
fn Blocks::gap(self : Blocks, pos : Pos) -> Gap? {
  guard self.find(pos.text) is Some(i) else { return None }
  if self.list[i].body.is_text() {
    Some(At(pos))
  } else if pos.offset <= 0 {
    Some(Before(pos.text))
  } else {
    Some(self.boundary(i + 1))
  }
}

///|
fn Blocks::place(self : Blocks, gap : Gap) -> Place? {
  match gap {
    End => Some({ block: self.list.length(), offset: None, gap, })
    Before(id) => self.find(id).map(i => { block: i, offset: None, gap, })
    At(pos) => {
      guard self.find(pos.text) is Some(i) &&
        self.list[i].body.is_text() &&
        pos.offset >= 0 &&
        pos.offset <= self.list[i].extent() else {
        return None
      }
      Some({ block: i, offset: Some(pos.offset), gap, })
    }
  }
}

///|
/// The edit between two gaps, made to fit. `None` when a gap is not there, when `to` is before
/// `from`, when an inserted block has no id or that of a block that stays, or when text would come
/// where no block can hold it.
///
/// What is made to fit: an end inside a surrogate pair moves out of it. Text that comes into code,
/// or is joined to it, becomes plain. Text after `to` that would come into an atom keeps its own
/// block. A document that would lose its last block keeps an empty paragraph.
fn Blocks::fit(self : Blocks, from : Gap, to : Gap, inserted : Slice) -> Edit? {
  guard self.place(from) is Some(a) && self.place(to) is Some(b) else {
    return None
  }
  let a = self.aligned(a, false)
  let b = self.aligned(b, true)
  guard a.block < b.block ||
    (
      a.block == b.block &&
      (match (a.offset, b.offset) {
        (None, _) => true
        (Some(_), None) => false
        (Some(x), Some(y)) => x <= y
      })
    ) else {
    return None
  }
  // Text in the opening position of its block, with nothing to put before it.
  let a = if a.offset is None &&
    b.offset is Some(_) &&
    a.block == b.block &&
    inserted.blocks.is_empty() {
    self.at(a.block, 0)
  } else {
    a
  }
  let blocks = inserted.blocks.iter().collect()
  let mut head = inserted.head
  let mut b = b
  if a.offset is Some(_) {
    if self.list[a.block].body is Code(_, _) {
      head = head.plain()
    }
  } else if !head.is_empty() {
    return None
  }
  if b.offset is Some(offset) {
    let last = self.list[b.block]
    let length = last.extent()
    let holder = if blocks.last() is Some(block) {
      Some(block.body)
    } else if a.offset is Some(_) {
      Some(self.list[a.block].body)
    } else {
      None
    }
    match holder {
      Some(Code(_, _) | Paragraph(_) | Heading(_, _) as body) =>
        // All of the text that becomes code, or is code no more, is part of the edit, the same as it
        // may be. What a peer writes in it is then found to become code too.
        if (last.body is Code(_, _)) != (body is Code(_, _)) &&
          last.body.inlines() is Some(text) &&
          offset < length {
          let tail = text.slice(offset, length)
          let tail = if body is Code(_, _) { tail.plain() } else { tail }
          if blocks.pop() is Some(block) {
            let text = block.body.inlines().unwrap_or(no_inlines)
            let body = block.body.with_inlines(Inlines::concat([text, tail]))
            blocks.push({ ..block, body, })
          } else {
            head = Inlines::concat([head, tail])
          }
          b = self.at(b.block, length)
        }
      Some(_) | None =>
        if holder is None || offset < length {
          guard a.block < b.block || a.offset is None else { return None }
          blocks.push(last.mark())
        } else {
          // Nothing goes on in the atom, so the edit ends behind it and not in it.
          b = {
            block: b.block + 1,
            offset: None,
            gap: self.boundary(b.block + 1),
          }
        }
    }
  }
  if a.offset is None &&
    a.block == 0 &&
    b.offset is None &&
    b.block == self.list.length() &&
    blocks.is_empty() {
    blocks.push({
      ..self.list[0],
      levels: no_levels,
      body: Paragraph(no_inlines),
    })
  }
  let removed = self.between(a, b)
  // The first and the last block stay when the edit starts and ends in their text.
  let stays = (id : UInt64) => {
    match self.find(id) {
      None => false
      Some(i) =>
        i < a.block ||
        (i == a.block && a.offset is Some(_)) ||
        i > b.block ||
        (i == b.block && b.offset is None)
    }
  }
  let ids : Map[UInt64, Unit] = Map([])
  for block in blocks {
    if block.id == 0UL || stays(block.id) || ids.contains(block.id) {
      return None
    }
    ids[block.id] = ()
  }
  let near : Pos = if b.block < self.list.length() {
    { text: self.list[b.block].id, offset: 0, }
  } else if a.block > 0 {
    let before = self.list[a.block - 1]
    { text: before.id, offset: before.extent(), }
  } else {
    // Something is inserted then, and it is used.
    { text: 0UL, offset: 0, }
  }
  Some({
    from: a.gap,
    to: b.gap,
    removed,
    inserted: { head, blocks: ReadOnlyArray::from_array(blocks), },
    near,
    start: if a.offset is Some(_) {
      self.list[a.block].start()
    } else if a.block == 0 {
      Top
    } else {
      Other
    },
  })
}

///|
/// What an edit that starts in this block has before it.
fn Block::start(self : Block) -> Start {
  if self.body is Code(_, _) {
    Code
  } else {
    Other
  }
}

///|
/// The text without styles, and with labels for its atoms, as code has it.
fn Inlines::plain(self : Inlines) -> Inlines {
  if self.is_plain() {
    self
  } else {
    from_clean(self.plain_text(), plain_style)
  }
}

///|
fn Blocks::at(self : Blocks, i : Int32, offset : Int32) -> Place {
  {
    block: i,
    offset: Some(offset),
    gap: At({ text: self.list[i].id, offset, }),
  }
}

///|
/// The place outside of a surrogate pair, after it with `up`.
fn Blocks::aligned(self : Blocks, place : Place, up : Bool) -> Place {
  guard place.offset is Some(offset) &&
    splits_pair(self.list[place.block].body.raw_text(), offset) else {
    return place
  }
  self.at(place.block, if up { offset + 1 } else { offset - 1 })
}

///|
/// What is between two places.
fn Blocks::between(self : Blocks, a : Place, b : Place) -> Slice {
  let list = self.list
  if a.block == b.block && a.offset is Some(from) && b.offset is Some(to) {
    guard list[a.block].body.inlines() is Some(text) && from < to else {
      return no_slice
    }
    return Slice::text(text.slice(from, to))
  }
  let head = if a.offset is Some(from) &&
    list[a.block].body.inlines() is Some(text) {
    text.slice(from, text.length())
  } else {
    no_inlines
  }
  let first = if a.offset is Some(_) { a.block + 1 } else { a.block }
  let blocks = []
  for i in first..<b.block {
    blocks.push(list[i])
  }
  if b.offset is Some(to) {
    blocks.push(list[b.block].part(0, to))
  }
  { head, blocks: ReadOnlyArray::from_array(blocks), }
}

///|
/// What an edit did to the list of blocks: the blocks from `at` on that went, and those that came.
priv struct Splice {
  at : Int32
  gone : Array[Block]
  come : Array[Block]
}

///|
/// Whether the same blocks came with the same text, or with labels for the atoms in it.
fn Splice::keeps_text(self : Splice) -> Bool {
  let { gone, come, .. } = self
  if gone.is_empty() || gone.length() != come.length() {
    return false
  }
  for i, was in gone {
    let now = come[i]
    guard was.id == now.id && was.body.is_text() == now.body.is_text() else {
      return false
    }
    if was.body.raw_text() != now.body.raw_text() &&
      !(was.body.has_atoms() &&
      was.body.inlines().map(text => text.plain_text()) ==
      now.body.inlines().map(text => text.plain_text())) {
      return false
    }
  }
  true
}

///|
/// The edit with a text beside it, when it takes away whole blocks and leaves nothing. Text that a
/// peer writes in them has a place to go on then: the start of the text after them, or at the end
/// of the document the end of the one before.
fn Blocks::widened(self : Blocks, edit : Edit) -> Edit {
  guard edit.takes_blocks() else { return edit }
  if edit.to is Before(id) &&
    self.find(id) is Some(i) &&
    self.list[i].body.is_text() {
    let mark = self.list[i].mark()
    return {
      ..edit,
      to: At({ text: id, offset: 0, }),
      removed: {
        head: no_inlines,
        blocks: ReadOnlyArray::from_array([..edit.removed.blocks, mark]),
      },
      inserted: { head: no_inlines, blocks: [mark], },
    }
  }
  if self.find(edit.removed.blocks[0].id) is Some(i) &&
    i > 0 &&
    self.list[i - 1].body.is_text() {
    let before = self.list[i - 1]
    return {
      ..edit,
      from: At({ text: before.id, offset: before.extent(), }),
      start: before.start(),
    }
  }
  edit
}

///|
/// Makes an edit that `fit` returned for these blocks.
fn Blocks::apply(self : Blocks, edit : Edit) -> Splice {
  let list = self.list
  guard! self.place(edit.from) is Some(a) && self.place(edit.to) is Some(b)
  let come = []
  if a.offset is Some(offset) {
    let block = list[a.block]
    let text = block.body.inlines().unwrap_or(no_inlines)
    let tail = if edit.inserted.blocks.is_empty() && b.offset is Some(to) {
      (list[b.block].body.inlines().unwrap_or(no_inlines), to)
    } else {
      (no_inlines, 0)
    }
    come.push({
      ..block,
      body: block.body.with_inlines(
        joined(text, offset, edit.inserted.head, tail.0, tail.1),
      ),
    })
  }
  for i, block in edit.inserted.blocks {
    if i == edit.inserted.blocks.length() - 1 &&
      b.offset is Some(to) &&
      to < list[b.block].extent() {
      let text = block.body.inlines().unwrap_or(no_inlines)
      let tail = list[b.block].body.inlines().unwrap_or(no_inlines)
      come.push({
        ..block,
        body: block.body.with_inlines(
          joined(text, text.length(), no_inlines, tail, to),
        ),
      })
    } else {
      come.push(block)
    }
  }
  let end = if b.offset is Some(_) {
    b.block + 1
  } else {
    b.block.max(a.block + (if a.offset is Some(_) { 1 } else { 0 }))
  }
  let gone = list[a.block:end].iter().collect()
  self.splice(a.block, gone, come)
  { at: a.block, gone, come, }
}

///|
/// The text up to `at`, then `middle`, then the text of `tail` from `from` on.
fn joined(
  text : Inlines,
  at : Int32,
  middle : Inlines,
  tail : Inlines,
  from : Int32,
) -> Inlines {
  let out = InlinesBuilder()
  out.add(text, 0, at)
  out.add(middle, 0, middle.length())
  out.add(tail, from, tail.length())
  out.done()
}

///|
fn Blocks::splice(
  self : Blocks,
  at : Int32,
  gone : Array[Block],
  come : Array[Block],
) -> Unit {
  let list = self.list
  let grow = come.length() - gone.length()
  for block in gone {
    self.index.remove(block.id)
  }
  if grow != 0 {
    let old = at + gone.length()
    let rest = list.length() - old
    // `blit_to` starts within the length, and takes no spare room when it grows an array.
    for _ in 0..<grow {
      list.push(come[0])
    }
    list[old:old + rest].blit_to(list, dst_offset=old + grow)
    if grow < 0 {
      list.truncate(old + grow + rest)
    }
    self.numbered = self.numbered.min(at + come.length())
  }
  for i, block in come {
    list[at + i] = block
    self.index[block.id] = at + i
  }
}
