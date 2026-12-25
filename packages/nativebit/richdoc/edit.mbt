///|
/// A place in a document: a text by the id of its block or by `Table::cell`, and a UTF-16 offset in
/// it. A block that is an atom has the places 0, before it, and 1, after it. An edit of another block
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
  /// In the text of a block that is no atom, or in that of a cell. An edit that has one end in a cell
  /// has the other one there too, and no blocks.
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
  /// For a paste: the text after it keeps a block of its own, as it always does after an atom.
  closed : Bool
}

///|
/// A slice of text that starts no block.
pub fn Slice::text(head : Inlines) -> Slice {
  { ..no_slice, head, }
}

///|
pub fn Slice::is_empty(self : Slice) -> Bool {
  self.head.is_empty() && self.blocks.is_empty()
}

///|
/// The table with this id.
fn Slice::table(self : Slice, id : UInt64) -> Table? {
  guard self.blocks.iter().find_first(block => block.id == id)
    is Some({ body: Table(table), .. }) else {
    return None
  }
  Some(table)
}

///|
let no_slice : Slice = { head: no_inlines, blocks: [], closed: false, }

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
  /// All of the text that the cell had, for one in a cell that an editor made: see
  /// `Blocks::caught_up`.
  priv cell : Inlines?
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
/// - In a block that comes back under the same id it stays in that, with the text that is the same.
///   So a mark, another kind or a move of the block does not touch it.
/// - Otherwise it goes behind the text before it that came back or, with `after`, before the text
///   after it that did. That may be in another block now, as when code is joined to a paragraph.
///   Two places of a text never change their order.
/// - The start of what was removed goes to the start and its end to the end. When nothing was
///   removed the two are one place, and `after` decides.
/// - In a cell that went it goes to the start of the next row and column that is still there.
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
    } else {
      self.beside(pos, after)
    }
  }
  guard self.removed.blocks.iter().find_first(b => b.id == pos.text)
    is Some(old) else {
    return self.map_in_table(pos, after)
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
    _ => self.beside(pos, after)
  }
}

///|
/// See `map`: for a place in a cell of a table that the edit takes away.
fn Edit::map_in_table(self : Edit, pos : Pos, after : Bool) -> Pos {
  for block in self.removed.blocks {
    guard block.body is Table(was) && was.find(pos.text) is Some((i, k)) else {
      continue
    }
    guard self.inserted.table(block.id) is Some(now) else {
      return self.beside(
        { text: block.id, offset: if after { 1 } else { 0 }, },
        after,
      )
    }
    if now.find(pos.text) is Some((row, column)) {
      let was = was.rows[i].texts[k]
      let now = now.rows[row].texts[column]
      return { ..pos, offset: moved_in_text(was, now, pos.offset, after), }
    }
    let was = Lines(was)
    let there = Lines(now)
    let row = nearest(was.rows, there.rows, i)
    let column = nearest(was.columns, there.columns, k)
    return { text: now.cell(row, column), offset: 0, }
  }
  pos
}

///|
/// Where the row or column `i` is now, or else the next one that is there, or the last one before.
fn nearest(
  was : Map[UInt64, Int32],
  now : Map[UInt64, Int32],
  i : Int32,
) -> Int32 {
  let mut found = 0
  for id, at in was {
    if now.get(id) is Some(place) {
      found = place
      if at >= i {
        break
      }
    }
  }
  found
}

///|
/// Where a place in what was removed is: behind the text before it that is still there or, with
/// `after`, before the text after it.
fn Edit::beside(self : Edit, pos : Pos, after : Bool) -> Pos {
  let mut before : Pos? = None
  let mut reached = false
  for text, parts in self.kept_blocks().texts {
    let is_text = text == pos.text
    reached = reached || is_text
    for part in parts {
      let (from, to, now) = part
      let is_before = !reached || (is_text && from < pos.offset)
      if after && reached && (!is_text || to > pos.offset) {
        let into = if is_text { (pos.offset - from).max(0) } else { 0 }
        return { ..now, offset: now.offset + into, }
      }
      if !after && is_before {
        let to = if is_text { to.min(pos.offset) } else { to }
        before = Some({ ..now, offset: now.offset + to - from, })
      }
    }
  }
  if after {
    self.inserted.end(self.from, self.near)
  } else {
    before.unwrap_or(self.inserted.start(self.from, self.near))
  }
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
/// Which text is the same text after an edit, and where it is then.
struct Kept {
  /// For each block or cell that the edit has text of: from where to where, in order, and the place
  /// now.
  texts : Map[UInt64, Array[(Int32, Int32, Pos)]]
}

///|
/// The blocks and cells that may have changed. `find`, and `map` of the edit, leave a place in any
/// other one as it is.
pub fn Kept::changed(self : Kept) -> Iter[UInt64] {
  self.texts.keys()
}

///|
pub fn Edit::kept(self : Edit) -> Kept {
  let kept = self.kept_blocks()
  for block in self.removed.blocks {
    guard block.body is Table(was) else { continue }
    let now = self.inserted.table(block.id).map(table => Lines(table))
    for row in was.rows {
      for k, text in row.texts {
        let column = was.columns[k].id
        let name = cell_name(row.id, column)
        match now.bind(now => now.text(row.id, column)) {
          Some(now) if now == text => ()
          Some(now) =>
            for id, parts in text_step(name, text, now).edit.kept_blocks().texts {
              kept.texts[id] = parts
            }
          None => kept.texts[name] = []
        }
      }
    }
  }
  kept
}

///|
/// `kept` without the cells of tables.
fn Edit::kept_blocks(self : Edit) -> Kept {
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
  /// The levels before every 64th block that a read went over, until the next edit.
  mut outlines : Map[Int32, Array[OutlineLevel]]
  /// The table of each cell, with its row and its column there.
  cells : Map[UInt64, (UInt64, Int32, Int32)]
}

///|
fn Blocks::Blocks(document : Document) -> Blocks {
  let list = document.blocks.iter().collect()
  let index = Map([], capacity=list.length())
  let blocks = {
    list,
    index,
    numbered: list.length(),
    outlines: Map([]),
    cells: Map([]),
  }
  for i, block in list {
    index[block.id] = i
    blocks.add_cells(block)
  }
  blocks
}

///|
fn Blocks::add_cells(self : Blocks, block : Block) -> Unit {
  if block.body is Table(table) {
    let wide = table.columns.length()
    for i, name in table.names() {
      self.cells[name] = (block.id, i / wide, i % wide)
    }
  }
}

///|
/// Where a cell is: its block, the table in that, the row and the column.
fn Blocks::cell(self : Blocks, name : UInt64) -> (Int32, Table, Int32, Int32)? {
  guard self.cells.get(name) is Some((id, row, column)) &&
    self.find(id) is Some(i) &&
    self.list[i].body is Table(table) else {
    return None
  }
  Some((i, table, row, column))
}

///|
/// Whether a selection of the document is in cells of a table.
fn Blocks::has_cells(self : Blocks, selection : Selection) -> Bool {
  selection is Range(from, _) && self.cells.contains(from.text)
}

///|
/// The block with this text or cell.
fn Blocks::holder(self : Blocks, text : UInt64) -> Int32? {
  match self.cells.get(text) {
    Some((table, _, _)) => self.find(table)
    None => self.find(text)
  }
}

///|
/// A cell as a document of one paragraph, which has the name of the cell. All that works on text
/// works on that.
fn Blocks::inside(self : Blocks, name : UInt64) -> Blocks? {
  guard self.cell(name) is Some((_, table, row, column)) else { return None }
  let body = Body::Paragraph(table.rows[row].texts[column])
  Some(Blocks({ blocks: [{ id: name, levels: no_levels, body, }], }))
}

///|
/// Gives a cell the text that it has in what `inside` made of it. The id of its table.
fn Blocks::write(self : Blocks, inside : Blocks) -> UInt64 {
  let { id, body, .. } = inside.list[0]
  guard! self.cell(id) is Some((i, table, row, column)) &&
    body.inlines() is Some(text)
  let block = self.list[i]
  let body = Body::Table(table.with_text(row, column, text))
  self.list[i] = { ..block, body, }
  block.id
}

///|
/// The text of a block or of a cell.
fn Blocks::text(self : Blocks, id : UInt64) -> Inlines? {
  match self.cell(id) {
    Some((_, table, row, column)) => table.text(row, column)
    None => self.find(id).bind(i => self.list[i].body.inlines())
  }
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
/// `from`, when an inserted block or cell has no id or one of what stays, or when text would come
/// where no block can hold it.
///
/// What is made to fit: an end inside a surrogate pair moves out of it. Text that comes into code,
/// or is joined to it, becomes plain. Text after `to` that would come into an atom keeps its own
/// block. A document that would lose its last block keeps an empty paragraph.
fn Blocks::fit(self : Blocks, from : Gap, to : Gap, inserted : Slice) -> Edit? {
  if from is At(pos) && self.inside(pos.text) is Some(cell) {
    guard to is At(_) && inserted.blocks.is_empty() else { return None }
    return cell.fit(from, to, inserted)
  }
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
    match self.holder(id) {
      None => false
      Some(i) =>
        i < a.block ||
        (i == a.block && a.offset is Some(_)) ||
        i > b.block ||
        (i == b.block && b.offset is None)
    }
  }
  let ids : Map[UInt64, Unit] = Map([])
  let is_free = (id : UInt64) => {
    let free = id != 0UL && !stays(id) && !ids.contains(id)
    ids[id] = ()
    free
  }
  for block in blocks {
    guard is_free(block.id) else { return None }
    if block.body is Table(table) {
      guard table.columns.iter().all(column => column.id != 0UL) &&
        table.rows.iter().all(row => row.id != 0UL) &&
        table.names().iter().all(is_free) else {
        return None
      }
    }
  }
  Some({
    from: a.gap,
    to: b.gap,
    removed,
    inserted: { ..no_slice, head, blocks: ReadOnlyArray::from_array(blocks), },
    near: self.near(a, b),
    start: if a.offset is Some(_) {
      self.list[a.block].start()
    } else if a.block == 0 {
      Top
    } else {
      Other
    },
    cell: None,
  })
}

///|
/// See `Edit::near`.
fn Blocks::near(self : Blocks, from : Place, to : Place) -> Pos {
  if to.block < self.list.length() {
    { text: self.list[to.block].id, offset: 0, }
  } else if from.block > 0 {
    let before = self.list[from.block - 1]
    { text: before.id, offset: before.extent(), }
  } else {
    // Something is inserted then, and it is used.
    { text: 0UL, offset: 0, }
  }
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
  { ..no_slice, head, blocks: ReadOnlyArray::from_array(blocks), }
}

///|
/// What an edit did to the list of blocks: the blocks from `at` on that went, and those that came.
priv struct Splice {
  at : Int32
  gone : Array[Block]
  come : Array[Block]
}

///|
/// Whether the same blocks came with the same text, or with labels for the atoms in it. Another table
/// can have another text in any cell.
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
    if (was.body is Table(_) || now.body is Table(_)) && was.body != now.body {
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
        ..no_slice,
        blocks: ReadOnlyArray::from_array([..edit.removed.blocks, mark]),
      },
      inserted: { ..no_slice, blocks: [mark], },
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
  // `clear` would go over all the room of a large map again with each edit.
  if !self.outlines.is_empty() {
    self.outlines = Map([])
  }
  let grow = come.length() - gone.length()
  for block in gone {
    self.index.remove(block.id)
    if block.body is Table(table) {
      for name in table.names() {
        self.cells.remove(name)
      }
    }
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
    self.add_cells(block)
  }
}
