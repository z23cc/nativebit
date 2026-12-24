///|
/// Where the rows of the list and the texts of an editor are. A block is one of each, but a table is
/// a row for each of its own and a text for each cell. Only the tables are kept here.
priv struct RichLayer {
  doc : @richdoc.Editor
  /// In the order of the document.
  mut spans : Array[RichTable]
}

///|
/// A table: its block, and the row of the list and the text that it starts with.
priv struct RichTable {
  at : Int32
  row : Int32
  text : Int32
  table : @richdoc.Table
}

///|
fn RichLayer::RichLayer(doc : @richdoc.Editor) -> RichLayer {
  let layer = { doc, spans: [], }
  let marks = []
  for i in 0..<doc.count() {
    if doc.block(i) is Some({ body: Table(_), .. }) {
      marks.push((i, None))
    }
  }
  layer.settle(marks) |> ignore
  layer
}

///|
/// The last table that `is_before` holds for. It holds for all before one that it holds for.
fn RichLayer::last(
  self : RichLayer,
  is_before : (RichTable) -> Bool,
) -> RichTable? {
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
fn RichTable::height(self : RichTable) -> Int32 {
  self.table.rows.length()
}

///|
fn RichTable::width(self : RichTable) -> Int32 {
  self.table.columns.length()
}

///|
/// The first row of block `i`, and how many rows there are when that is behind the last block.
fn RichLayer::row_at(self : RichLayer, i : Int32) -> Int32 {
  match self.last(span => span.at < i) {
    Some(span) => span.row + span.height() + i - span.at - 1
    None => i
  }
}

///|
/// The first text of block `i`, as `row_at`.
fn RichLayer::text_at(self : RichLayer, i : Int32) -> Int32 {
  match self.last(span => span.at < i) {
    Some(span) => span.text + span.height() * span.width() + i - span.at - 1
    None => i
  }
}

///|
/// The block of a row, and the row of its table that it is.
fn RichLayer::row(self : RichLayer, r : Int32) -> (Int32, (RichTable, Int32)?) {
  guard self.last(span => span.row <= r) is Some(span) else { return (r, None) }
  let k = r - span.row
  if k < span.height() {
    (span.at, Some((span, k)))
  } else {
    (span.at + 1 + k - span.height(), None)
  }
}

///|
/// The block of a text, and the cell of its table that it is, counted row by row.
fn RichLayer::text(self : RichLayer, i : Int32) -> (Int32, (RichTable, Int32)?) {
  guard self.last(span => span.text <= i) is Some(span) else {
    return (i, None)
  }
  let k = i - span.text
  let count = span.height() * span.width()
  if k < count {
    (span.at, Some((span, k)))
  } else {
    (span.at + 1 + k - count, None)
  }
}

///|
/// The text of a block or a cell, for a table that of its first cell.
fn RichLayer::index_of(self : RichLayer, id : UInt64) -> Int32? {
  match self.doc.cell(id) {
    Some((i, row, column)) => {
      guard self.last(span => span.at <= i) is Some(span) else { return None }
      Some(span.text + row * span.width() + column)
    }
    None => self.doc.index_of(id).map(i => self.text_at(i))
  }
}

///|
/// The block or the cell that has a text.
fn RichLayer::id(self : RichLayer, i : Int32) -> UInt64 {
  match self.text(i) {
    (_, Some((span, k))) => span.table.cell(k / span.width(), k % span.width())
    (i, None) => self.doc.block(i).map_or(0UL, block => block.id)
  }
}

///|
/// The row that a text is drawn in.
fn RichLayer::row_of_text(self : RichLayer, i : Int32) -> Int32 {
  match self.text(i) {
    (_, Some((span, k))) => span.row + k / span.width()
    (i, None) => self.row_at(i)
  }
}

///|
/// The texts that are beside a text, from the first to before the last: the cells of its row.
fn RichLayer::beside(self : RichLayer, i : Int32) -> (Int32, Int32) {
  match self.text(i) {
    (_, Some((span, k))) => {
      let first = i - k % span.width()
      (first, first + span.width())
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
    Some((span, k)) => part_key(id, span.table.rows[k].id)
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
  match (row.body, self.row(first).1) {
    (Row({ at, row, .. }), Some(({ table, .. }, _))) => {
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
/// Goes by what an update did to the document. The splices for the list, each after the ones before
/// it.
fn RichLayer::follow(
  self : RichLayer,
  update : @richdoc.Update,
) -> Array[(Int32, Int32, Int32)] {
  let { doc, .. } = self
  // The blocks that are tables or came: as many rows as they have here.
  let mut marks : Array[(Int32, @richdoc.Table?)] = self.spans.map(span => {
    (span.at, Some(span.table))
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
      self.spans.push({ at, row: start, text: at + text, table, })
      let now = table.rows.length()
      row += now - 1
      text += now * table.columns.length() - 1
      match was {
        Some(was) if physical_equal(was, table) => ()
        Some(was) => {
          let had = was.rows.length()
          let most = had.min(now)
          let mut head = 0
          while head < most && was.rows[head].id == table.rows[head].id {
            head += 1
          }
          let mut tail = 0
          while tail < most - head &&
                was.rows[had - 1 - tail].id == table.rows[now - 1 - tail].id {
            tail += 1
          }
          if head + tail < had.max(now) {
            out.push((start + head, had - head - tail, now - head - tail))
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
