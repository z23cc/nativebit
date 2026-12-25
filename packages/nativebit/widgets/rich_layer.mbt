///|
/// Where the rows of the list and the texts of an editor are. A block is one of each, but a table is
/// a row for each of its own and a text for each cell, and what is in closed details is nothing. Only
/// these are kept here.
priv struct RichLayer {
  doc : @richdoc.Editor
  /// In the order of the document.
  mut spans : Array[RichSpan]
  /// Whether details are closed, but for those that were turned.
  mut are_closed : Bool
  turned : Map[UInt64, Unit]
  /// The names of the rows that the list has, as long as details may be closed.
  mut names : Array[UInt64]
  /// Whether some were turned since.
  mut is_stale : Bool
}

///|
/// A table, or a run of blocks that do not show: where it starts among the blocks, the rows of the
/// list and the texts.
priv struct RichSpan {
  at : Int32
  blocks : Int32
  row : Int32
  text : Int32
  table : @richdoc.Table?
}

///|
fn RichLayer::RichLayer(doc : @richdoc.Editor) -> RichLayer {
  let layer = {
    doc,
    spans: [],
    are_closed: false,
    turned: Map([]),
    names: [],
    is_stale: false,
  }
  layer.scan()
  layer
}

///|
/// Finds all spans. `forgets` also looks through what undo and redo have, which may be long.
fn RichLayer::scan(self : RichLayer, forgets~ : Bool = false) -> Unit {
  let { doc, .. } = self
  let mut stands = false
  let hidden = if self.may_hide() {
    doc.hidden(id => {
      stands = stands || self.turned.contains(id)
      self.is_closed(id)
    })
  } else {
    []
  }
  if forgets && !stands {
    self.forget()
  }
  self.spans = []
  let mut row = 0
  let mut text = 0
  let mut next = 0
  let mut at = 0
  while at < doc.count() {
    let mut blocks = 1
    let table = if hidden.get(next) is Some((from, to)) && from == at {
      next += 1
      blocks = to - from
      None
    } else if doc.block(at) is Some({ body: Table(table), .. }) {
      Some(table)
    } else {
      at += 1
      row += 1
      text += 1
      continue
    }
    let span = { at, blocks, row, text, table, }
    self.spans.push(span)
    at += blocks
    row += span.height()
    text += span.height() * span.width()
  }
}

///|
fn RichLayer::may_hide(self : RichLayer) -> Bool {
  self.are_closed || !self.turned.is_empty()
}

///|
fn RichLayer::is_closed(self : RichLayer, id : UInt64) -> Bool {
  self.turned.contains(id) != self.are_closed
}

///|
/// Drops the details that no undo and no redo can bring back.
fn RichLayer::forget(self : RichLayer) -> Unit {
  if !self.turned.is_empty() {
    for id in self.doc.lost(self.turned.keys()) {
      self.turned.remove(id)
    }
  }
}

///|
/// Opens or closes details. The rows are as before until `follow`.
fn RichLayer::turn(self : RichLayer, id : UInt64) -> Unit {
  if !self.may_hide() {
    self.names = self.all_names()
  }
  self.forget()
  if self.turned.contains(id) {
    self.turned.remove(id)
  } else {
    self.turned[id] = ()
  }
  self.is_stale = true
}

///|
fn RichLayer::all_names(self : RichLayer) -> Array[UInt64] {
  Array::makei(self.row_at(self.doc.count()), r => self.key(r))
}

///|
/// The last span that `is_before` holds for. It holds for all before one that it holds for.
fn RichLayer::last(
  self : RichLayer,
  is_before : (RichSpan) -> Bool,
) -> RichSpan? {
  let mut a = 0
  let mut b = self.spans.length()
  while a < b {
    let mid = (a + b) / 2
    if is_before(self.spans[mid]) {
      a = mid + 1
    } else {
      b = mid
    }
  }
  self.spans.get(a - 1)
}

///|
fn RichSpan::height(self : RichSpan) -> Int32 {
  self.table.map_or(0, table => table.rows.length())
}

///|
fn RichSpan::width(self : RichSpan) -> Int32 {
  self.table.map_or(0, table => table.columns.length())
}

///|
/// How many blocks are between the span and block `i`.
fn RichSpan::until(self : RichSpan, i : Int32) -> Int32 {
  (i - self.at - self.blocks).max(0)
}

///|
/// The first row of block `i`, and how many rows there are when that is behind the last block. For a
/// block that does not show, that of the next one that does.
fn RichLayer::row_at(self : RichLayer, i : Int32) -> Int32 {
  match self.last(span => span.at < i) {
    Some(span) => span.row + span.height() + span.until(i)
    None => i
  }
}

///|
/// The first text of block `i`, as `row_at`.
fn RichLayer::text_at(self : RichLayer, i : Int32) -> Int32 {
  match self.last(span => span.at < i) {
    Some(span) => span.text + span.height() * span.width() + span.until(i)
    None => i
  }
}

///|
/// The block of a row, and the row of its table that it is.
fn RichLayer::row(
  self : RichLayer,
  r : Int32,
) -> (Int32, (@richdoc.Table, Int32)?) {
  guard self.last(span => span.row <= r) is Some(span) else { return (r, None) }
  let k = r - span.row
  if span.table is Some(table) && k < span.height() {
    (span.at, Some((table, k)))
  } else {
    (span.at + span.blocks + k - span.height(), None)
  }
}

///|
/// The block of a text, and the cell of its table that it is, counted row by row.
fn RichLayer::text(
  self : RichLayer,
  i : Int32,
) -> (Int32, (@richdoc.Table, Int32)?) {
  guard self.last(span => span.text <= i) is Some(span) else {
    return (i, None)
  }
  let k = i - span.text
  let count = span.height() * span.width()
  if span.table is Some(table) && k < count {
    (span.at, Some((table, k)))
  } else {
    (span.at + span.blocks + k - count, None)
  }
}

///|
/// The text of a block or a cell, for a table that of its first cell.
fn RichLayer::index_of(self : RichLayer, id : UInt64) -> Int32? {
  match self.doc.cell(id) {
    Some((i, row, column)) => {
      guard self.last(span => span.at <= i) is Some(span) else { return None }
      let within = if span.table is Some(_) {
        row * span.width() + column
      } else {
        0
      }
      Some(span.text + within)
    }
    None => self.doc.index_of(id).map(i => self.text_at(i))
  }
}

///|
/// The block or the cell that has a text.
fn RichLayer::id(self : RichLayer, i : Int32) -> UInt64 {
  match self.text(i) {
    (_, Some((table, k))) => {
      let width = table.columns.length()
      table.cell(k / width, k % width)
    }
    (i, None) => self.doc.block(i).map_or(0UL, block => block.id)
  }
}

///|
/// The row that a text is drawn in.
fn RichLayer::row_of_text(self : RichLayer, i : Int32) -> Int32 {
  let (i, part) = self.text(i)
  self.row_at(i) + part.map_or(0, part => part.1 / part.0.columns.length())
}

///|
/// The texts that are beside a text, from the first to before the last: the cells of its row.
fn RichLayer::beside(self : RichLayer, i : Int32) -> (Int32, Int32) {
  match self.text(i) {
    (_, Some((table, k))) => {
      let width = table.columns.length()
      let first = i - k % width
      (first, first + width)
    }
    _ => (i, i + 1)
  }
}

///|
/// Names a row of the list.
fn RichLayer::key(self : RichLayer, r : Int32) -> UInt64 {
  let (i, part) = self.row(r)
  let id = self.doc.block(i).map_or(0UL, block => block.id)
  match part {
    Some((table, k)) => part_key(id, table.rows[k].id)
    None => id
  }
}

///|
fn RichRow::key(self : RichRow) -> UInt64 {
  match self.body {
    Row({ row, .. }) => part_key(self.id, row.id)
    Whole(_) => self.id
  }
}

///|
/// Where a row is now. `None` when it is gone.
fn RichLayer::row_of(self : RichLayer, row : RichRow) -> Int32? {
  guard self.doc.index_of(row.id) is Some(i) else { return None }
  let first = self.row_at(i)
  let (at, part) = self.row(first)
  guard at == i else { return None }
  match (row.body, part) {
    (Row({ at, row, .. }), Some((table, _))) => {
      // Most often it is where it was.
      if table.rows.get(at) is Some(now) && now.id == row.id {
        return Some(first + at)
      }
      for k, now in table.rows {
        if now.id == row.id {
          return Some(first + k)
        }
      }
      None
    }
    (Whole(_), None) => Some(first)
    _ => None
  }
}

///|
/// Goes by what an update did to the document, and by the details that were turned. The splices for
/// the list, each after the ones before it.
fn RichLayer::follow(
  self : RichLayer,
  update : @richdoc.Update?,
) -> Array[(Int32, Int32, Int32)] {
  let { doc, .. } = self
  if self.is_stale {
    return self.follow_all()
  }
  guard update is Some(update) else { return [] }
  if self.may_hide() {
    let is_text = update.splices.is_empty() && update.context is None
    // Text in a block that stays what it is moves nothing.
    let is_quiet = is_text &&
      update.changed
      .iter()
      .all(id => {
        doc.index_of(id) is Some(i) &&
        !(doc.block(i) is Some({ body: Table(_), .. })) &&
        !(self.last(span => span.at <= i) is Some(span) && span.at == i)
      })
    return if is_quiet { [] } else { self.follow_all(forgets=!is_text) }
  }
  // The blocks that are tables or came: as many rows as they have here.
  let mut marks : Array[(Int32, @richdoc.Table?)] = self.spans.map(span => {
    (span.at, span.table)
  })
  let out = []
  for splice in update.splices {
    let (at, went, came) = splice
    let next = []
    let mut row = at
    let mut gone = went
    let mut is_past = false
    let come = () => {
      if !is_past {
        is_past = true
        for i in 0..<came {
          next.push((at + i, None))
        }
      }
    }
    for mark in marks {
      let (i, table) = mark
      let more = table.map_or(0, table => table.rows.length() - 1)
      if i < at {
        row += more
        next.push(mark)
      } else {
        come()
        if i < at + went {
          gone += more
        } else {
          next.push((i + came - went, table))
        }
      }
    }
    come()
    out.push((row, gone, came))
    marks = next
  }
  for id in update.changed {
    if doc.index_of(id) is Some(i) &&
      doc.block(i) is Some({ body: Table(_), .. }) &&
      marks.search_by(mark => mark.0 >= i) is at &&
      !(at is Some(at) && marks[at].0 == i) {
      marks.insert(at.unwrap_or(marks.length()), (i, None))
    }
  }
  out.append(self.settle(marks))
  out
}

///|
/// Finds all spans again. One splice, from the first row that is another one to the last.
fn RichLayer::follow_all(
  self : RichLayer,
  forgets~ : Bool = false,
) -> Array[(Int32, Int32, Int32)] {
  let was = self.names
  self.scan(forgets~)
  let now = self.all_names()
  self.names = if self.may_hide() { now } else { [] }
  self.is_stale = false
  let (head, went, came) = differ(was.length(), now.length(), (i, k) => {
    was[i] == now[k]
  })
  if went > 0 || came > 0 {
    [(head, went, came)]
  } else {
    []
  }
}

///|
/// Where two lists start to differ, and how many of each are up to where they no longer do.
fn differ(
  had : Int32,
  has : Int32,
  is_same : (Int32, Int32) -> Bool,
) -> (Int32, Int32, Int32) {
  let most = had.min(has)
  let mut head = 0
  while head < most && is_same(head, head) {
    head += 1
  }
  let mut tail = 0
  while tail < most - head && is_same(had - 1 - tail, has - 1 - tail) {
    tail += 1
  }
  (head, had - head - tail, has - head - tail)
}

///|
/// Takes the tables that blocks have now. The splices for what is another one since.
fn RichLayer::settle(
  self : RichLayer,
  marks : Array[(Int32, @richdoc.Table?)],
) -> Array[(Int32, Int32, Int32)] {
  let out = []
  self.spans = []
  let mut row = 0
  let mut text = 0
  for mark in marks {
    let (at, was) = mark
    let start = at + row
    if self.doc.block(at) is Some({ body: Table(table), .. }) {
      self.spans.push({
        at,
        blocks: 1,
        row: start,
        text: at + text,
        table: Some(table),
      })
      let now = table.rows.length()
      row += now - 1
      text += now * table.columns.length() - 1
      match was {
        Some(was) if physical_equal(was, table) => ()
        Some(was) => {
          let (head, went, came) = differ(was.rows.length(), now, (i, k) => {
            was.rows[i].id == table.rows[k].id
          })
          if went > 0 || came > 0 {
            out.push((start + head, went, came))
          }
        }
        None => out.push((start, 1, now))
      }
    } else if was is Some(was) {
      out.push((start, was.rows.length(), 1))
    }
  }
  out
}
