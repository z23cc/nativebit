///|
/// How the text of a column is set. Without one it is as in a paragraph.
#derive(Eq, Debug)
pub(all) enum Align {
  Left
  Center
  Right
}

///|
/// A column of a table. The width is in pt, `None` for a share of the room that is left.
#derive(Eq, Debug)
pub(all) struct Column {
  /// Names it in its table. The id 0 is none: an editor gives one.
  id : UInt64
  align : Align?
  width : Int32?
}

///|
/// A row of a table, with a text for each column.
#derive(Debug)
pub struct Row {
  id : UInt64
  texts : ReadOnlyArray[Inlines]
}

///|
/// Tables share the rows that an edit leaves alone.
pub impl Eq for Row with fn equal(self, other) {
  physical_equal(self, other) ||
  (self.id == other.id && self.texts == other.texts)
}

///|
/// A table. It has one row and one column at least, and each row has a text for each column: only
/// `Table::of` and `Table::with_text` make one.
#derive(Eq, Debug)
pub struct Table {
  columns : ReadOnlyArray[Column]
  rows : ReadOnlyArray[Row]
  /// Whether the first row names the columns.
  header : Bool
}

///|
let max_columns : Int32 = 64

///|
/// How many cells a table may have.
let max_cells : Int32 = 20000

///|
/// A table of these texts. It has as many columns as the longest row or as `columns`, and a row with
/// fewer texts gets empty ones. What is over 64 columns or 20000 cells is left out.
pub fn Table::new(
  rows : Array[Array[Inlines]],
  columns~ : Array[Column] = [],
  header~ : Bool = true,
) -> Table {
  let wide = rows
    .iter()
    .fold(init=columns.length(), (n, row) => n.max(row.length()))
    .clamp(min=1, max=max_columns)
  let columns = Array::makei(wide, k => {
    match columns.get(k) {
      Some(column) => { ..column, width: column.width.bind(picture_size), }
      None => { id: 0UL, align: None, width: None, }
    }
  })
  let high = rows.length().clamp(min=1, max=max_cells / wide)
  Table::of(
    columns,
    Array::makei(high, i => {
      id: 0UL,
      texts: ReadOnlyArray::from_array(rows.get(i).unwrap_or([])),
    }),
    header,
  )
}

///|
/// The table of these columns and rows, of which there is one each. A row gets a text for each
/// column whatever it has.
fn Table::of(
  columns : Array[Column],
  rows : Array[Row],
  header : Bool,
) -> Table {
  guard! !columns.is_empty() && !rows.is_empty()
  let wide = columns.length()
  let rows = rows.map(row => {
    if row.texts.length() == wide {
      row
    } else {
      let texts = Array::makei(wide, k => row.texts.get(k).unwrap_or(no_inlines))
      { ..row, texts: ReadOnlyArray::from_array(texts), }
    }
  })
  {
    columns: ReadOnlyArray::from_array(columns),
    rows: ReadOnlyArray::from_array(rows),
    header,
  }
}

///|
/// The table with another text in one cell.
fn Table::with_text(
  self : Table,
  row : Int32,
  column : Int32,
  text : Inlines,
) -> Table {
  let texts = self.rows[row].texts.iter().collect()
  texts[column] = text
  self.with_row_at(row, {
    ..self.rows[row],
    texts: ReadOnlyArray::from_array(texts),
  })
}

///|
/// The table with this one, which has as many texts, in place of a row.
fn Table::with_row_at(self : Table, i : Int32, row : Row) -> Table {
  let rows = self.rows.iter().collect()
  rows[i] = row
  { ..self, rows: ReadOnlyArray::from_array(rows), }
}

///|
/// The text in a cell. `None` outside of the table.
pub fn Table::text(self : Table, row : Int32, column : Int32) -> Inlines? {
  self.rows.get(row).bind(row => row.texts.get(column))
}

///|
/// What a `Pos` in the text of this cell has as its `text`. It comes from the ids of the row and the
/// column, so a new row and the new column of a peer have a cell of one name everywhere. Both places
/// have to be in the table.
pub fn Table::cell(self : Table, row : Int32, column : Int32) -> UInt64 {
  cell_name(self.rows[row].id, self.columns[column].id)
}

///|
fn cell_name(row : UInt64, column : UInt64) -> UInt64 {
  mixed(mixed(row) + column)
}

///|
/// SplitMix64, which gives no two numbers the same one.
fn mixed(n : UInt64) -> UInt64 {
  let n = n + 0x9E3779B97F4A7C15UL
  let n = (n ^ (n >> 30)) * 0xBF58476D1CE4E5B9UL
  let n = (n ^ (n >> 27)) * 0x94D049BB133111EBUL
  n ^ (n >> 31)
}

///|
fn Table::column_ids(self : Table) -> Array[UInt64] {
  self.columns.iter().map(column => column.id).collect()
}

///|
/// The names of the cells, row by row.
fn Table::names(self : Table) -> Array[UInt64] {
  let out = []
  for row in self.rows {
    let start = mixed(row.id)
    for column in self.columns {
      out.push(mixed(start + column.id))
    }
  }
  out
}

///|
/// Where the cell with this name is.
fn Table::find(self : Table, name : UInt64) -> (Int32, Int32)? {
  for i, row in self.rows {
    let start = mixed(row.id)
    for k, column in self.columns {
      if mixed(start + column.id) == name {
        return Some((i, k))
      }
    }
  }
  None
}

///|
/// The table with ids from `fresh` for its rows and columns, but for those that `keeps` lets keep
/// theirs. Where a cell would get a name that is not `free`, its row gets another id.
fn Table::named(
  self : Table,
  fresh : () -> UInt64 raise?,
  keeps : (UInt64) -> Bool,
  free : (UInt64) -> Bool,
) -> Table raise? {
  let used : Map[UInt64, Unit] = Map([])
  let is_new = (id : UInt64) => {
    let is_new = id == 0UL || used.contains(id) || !keeps(id)
    used[id] = ()
    is_new
  }
  let columns = []
  for column in self.columns {
    columns.push(
      if is_new(column.id) {
        { ..column, id: fresh(), }
      } else {
        column
      },
    )
  }
  used.clear()
  let names : Map[UInt64, Unit] = Map([])
  let rows = []
  for row in self.rows {
    let mut id = if is_new(row.id) { fresh() } else { row.id }
    while columns
          .iter()
          .any(column => {
            let name = cell_name(id, column.id)
            name == 0UL || names.contains(name) || !free(name)
          }) {
      id = fresh()
    }
    for column in columns {
      names[cell_name(id, column.id)] = ()
    }
    rows.push(if id == row.id { row } else { { ..row, id, } })
  }
  Table::of(columns, rows, self.header)
}

///|
/// A rectangle of cells, from its first to its last row and column.
#derive(Eq, Debug)
pub struct Area {
  top : Int32
  left : Int32
  bottom : Int32
  right : Int32
}

///|
/// The table that only these cells make. Its header is that of this one, if it has that row.
fn Table::part(self : Table, area : Area) -> Table {
  let { top, left, bottom, right, } = area
  Table::of(
    self.columns.iter().collect()[left:right + 1].to_owned(),
    self.rows.iter().collect()[top:bottom + 1]
    .iter()
    .map(row => {
      let texts = row.texts.iter().collect()[left:right + 1]
      { ..row, texts: ReadOnlyArray::from_iter(texts.iter()), }
    })
    .collect(),
    self.header && top == 0,
  )
}

///|
/// The texts with a line for each row and tabs between the cells.
pub fn Table::plain_text(self : Table) -> String {
  self.rows
  .iter()
  .map(row => {
    row.texts.iter().map(text => clean_line(text.plain_text())).join("\t")
  })
  .join("\n")
}

///|
/// A table with the places of its rows and columns by their ids, in their order.
priv struct Lines {
  table : Table
  rows : Map[UInt64, Int32]
  columns : Map[UInt64, Int32]
}

///|
fn Lines::Lines(table : Table) -> Lines {
  let rows = Map([], capacity=table.rows.length())
  let columns = Map([])
  for i, row in table.rows {
    rows[row.id] = i
  }
  for k, column in table.columns {
    columns[column.id] = k
  }
  { table, rows, columns, }
}

///|
fn Lines::text(self : Lines, row : UInt64, column : UInt64) -> Inlines? {
  guard self.rows.get(row) is Some(i) && self.columns.get(column) is Some(k) else {
    return None
  }
  Some(self.table.rows[i].texts[k])
}

///|
/// Whether somebody put a text in this cell since `old`.
fn Lines::wrote(
  self : Lines,
  old : Lines,
  row : UInt64,
  column : UInt64,
) -> Bool {
  self.text(row, column) is Some(text) &&
  !text.is_empty() &&
  old.text(row, column) != Some(text)
}

///|
/// Whether it is a table in which somebody put a text since `old`.
fn Body::has_news(self : Body, old : Body) -> Bool {
  guard self is Table(now) else { return false }
  let now = Lines(now)
  let old = if old is Table(old) {
    Lines(old)
  } else {
    { ..now, rows: Map([]), }
  }
  now.rows
  .keys()
  .any(row => now.columns.keys().any(column => now.wrote(old, row, column)))
}

///|
/// What two edits of the table `old` lead to, whoever comes first.
///
/// It has the rows and columns of the peer without those that `mine` takes away, and with those that
/// it brings. One in which the peer put a text stays, and so does the last. They are in the order of
/// the peer, unless only `mine` changed the order.
/// Texts, widths and the rest are of whoever changed them. If both did, the texts are joined, and
/// else the peer has it.
fn Table::merged(
  old : Table,
  mine : Table,
  theirs : Table,
  cells~ : Cells = { mine: Map([]), theirs: Map([]), },
) -> Table {
  let was = Lines(old)
  let ours = Lines(mine)
  let there = Lines(theirs)
  let columns = kept_lines(was.columns, ours.columns, there.columns, id => {
    there.rows.keys().any(row => there.wrote(was, row, id))
  })
  let rows = kept_lines(was.rows, ours.rows, there.rows, id => {
    there.columns.keys().any(column => there.wrote(was, id, column))
  })
  // The rows that go make room for columns.
  let columns = merged_lines(
    was.columns,
    ours.columns,
    there.columns,
    columns,
    max_columns.min(max_cells / rows.length().max(1)),
  )
  let rows = merged_lines(
    was.rows,
    ours.rows,
    there.rows,
    rows,
    max_cells / columns.length(),
  )
  // Whether a row that only one of the two changed is as that one has it.
  let (a, b, c) = (old.column_ids(), mine.column_ids(), theirs.column_ids())
  let as_mine = b == columns && c == a
  let as_theirs = c == columns && b == a
  let row_of = (lines : Lines, id : UInt64) => {
    lines.rows.get(id).map(i => lines.table.rows[i])
  }
  let column_of = (lines : Lines, id : UInt64) => {
    lines.columns.get(id).map(k => lines.table.columns[k])
  }
  Table::of(
    columns.map(id => {
      match (column_of(was, id), column_of(ours, id), column_of(there, id)) {
        (Some(a), Some(b), Some(c)) =>
          {
            id,
            align: newer(a.align, b.align, c.align),
            width: newer(a.width, b.width, c.width),
          }
        (_, _, Some(column)) | (_, Some(column), _) => column
        _ => { id, align: None, width: None, }
      }
    }),
    rows.map(id => {
      match (row_of(was, id), row_of(ours, id), row_of(there, id)) {
        (Some(a), Some(b), Some(c)) if as_mine && physical_equal(a, c) => b
        (Some(a), Some(b), Some(c)) if as_theirs && physical_equal(a, b) => c
        _ =>
          {
            id,
            texts: ReadOnlyArray::from_array(
              columns.map(column => {
                match (ours.text(id, column), there.text(id, column)) {
                  (Some(b), Some(c)) =>
                    cells.merged(
                      cell_name(id, column),
                      was.text(id, column).unwrap_or(no_inlines),
                      b,
                      c,
                    )
                  (b, c) => c.unwrap_or(b.unwrap_or(no_inlines))
                }
              }),
            ),
          }
      }
    }),
    newer(old.header, mine.header, theirs.header),
  )
}

///|
/// Of what two changed, that of the peer if it did.
fn[T : Eq] newer(old : T, mine : T, theirs : T) -> T {
  if theirs == old {
    mine
  } else {
    theirs
  }
}

///|
/// The rows or the columns of the peer that stay: see `Table::merged`.
fn kept_lines(
  old : Map[UInt64, Int32],
  mine : Map[UInt64, Int32],
  theirs : Map[UInt64, Int32],
  wrote : (UInt64) -> Bool,
) -> Array[UInt64] {
  theirs
  .keys()
  .filter(id => !old.contains(id) || mine.contains(id) || wrote(id))
  .collect()
}

///|
/// Those that stay and what `mine` brings, up to `most` of them.
fn merged_lines(
  old : Map[UInt64, Int32],
  mine : Map[UInt64, Int32],
  theirs : Map[UInt64, Int32],
  stay : Array[UInt64],
  most : Int32,
) -> Array[UInt64] {
  let mut room = most - stay.length()
  let ours = mine
    .keys()
    .filter(id => {
      if theirs.contains(id) {
        return true
      }
      room -= if old.contains(id) { 0 } else { 1 }
      !old.contains(id) && room >= 0
    })
    .collect()
  // Whether those that all three have are in another order than they were.
  let is_moved = (lines : Map[UInt64, Int32]) => {
    let mut last = -1
    lines
    .keys()
    .any(id => {
      guard old.get(id) is Some(i) && mine.contains(id) && theirs.contains(id) else {
        return false
      }
      let is_before = i < last
      last = i
      is_before
    })
  }
  let (lead, other) = if is_moved(mine) && !is_moved(theirs) {
    (ours, stay)
  } else {
    (stay, ours)
  }
  let place : Map[UInt64, Int32] = Map([])
  for i, id in lead {
    place[id] = i
  }
  // What only the other one has comes behind what it follows there.
  let out = []
  let mut next = 0
  for id in other {
    if place.get(id) is Some(i) {
      while next <= i {
        out.push(lead[next])
        next += 1
      }
    } else {
      out.push(id)
    }
  }
  out.append(lead[next:])
  if out.is_empty() {
    theirs.keys().take(1).collect()
  } else {
    out
  }
}

///|
/// What two edits of tables do in the cells, as far as it is known: see `Step::cells`.
priv struct Cells {
  mine : Map[UInt64, Step]
  theirs : Map[UInt64, Step]
}

///|
/// What two edits of the text of a cell lead to. Each then has what is left of it for the other.
fn Cells::merged(
  self : Cells,
  name : UInt64,
  old : Inlines,
  mine : Inlines,
  theirs : Inlines,
) -> Inlines {
  if theirs == old || mine == theirs {
    return mine
  }
  if mine == old {
    return theirs
  }
  let (left, steps) = transform(
    cell_step(self.mine, name, old, mine),
    cell_step(self.theirs, name, old, theirs),
  )
  if left is Some(step) {
    self.mine[name] = step
  }
  steps.fold(init=mine, (text, step) => {
    self.theirs[name] = step
    step.in_text(text).unwrap_or(text)
  })
}

///|
/// The step that makes `now` of the text `was` of a cell: the known one, if it still does that.
fn cell_step(
  known : Map[UInt64, Step],
  name : UInt64,
  was : Inlines,
  now : Inlines,
) -> Step {
  if known.get(name) is Some(step) && step.in_text(was) == Some(now) {
    step
  } else {
    text_step(name, was, now)
  }
}

///|
/// What an edit of a text makes of this one, if that has what it takes away.
fn Step::in_text(self : Step, text : Inlines) -> Inlines? {
  guard self.edit is { from: At(from), to: At(to), removed, inserted, .. } &&
    to.offset <= text.length() &&
    text.slice(from.offset, to.offset) == removed.head else {
    return None
  }
  Some(joined(text, from.offset, inserted.head, text, to.offset))
}

///|
fn whole_text_edit(text : UInt64, was : Inlines, now : Inlines) -> Edit {
  let start : Pos = { text, offset: 0, }
  {
    from: At(start),
    to: At({ text, offset: was.length(), }),
    removed: Slice::text(was),
    inserted: Slice::text(now),
    near: start,
    start: Other,
    cell: None,
  }
}

///|
/// The step that makes `now` of the text `was` with this name, maybe in several words.
fn text_step(text : UInt64, was : Inlines, now : Inlines) -> Step {
  let edit = whole_text_edit(text, was, now)
  let ops = []
  for op in edit.delta().ops {
    if op is Ins(Text(new)) && ops.last() is Some(Del(Text(old))) {
      ignore(ops.pop())
      word_ops(ops, old, new)
    } else {
      ops.push(op)
    }
  }
  Step(edit, delta={ ops: packed(ops), turn: None, })
}
