///|
/// What the menu of a table asks for. But for `SetWidth` it is about the rows or the columns of the
/// selected cells, or of the cell with the caret.
#derive(Eq, Debug)
pub(all) enum TableCommand {
  /// An empty row before them, or after them.
  AddRow(after~ : Bool)
  AddColumn(after~ : Bool)
  /// Takes them out. With the last one the table goes.
  DeleteRows
  DeleteColumns
  /// Whether the first row names the columns.
  ToggleHeader
  SetAlign(Align?)
  /// The width of a column, whatever is selected: the id of the table, that of the column and the
  /// width in pt, or `None` for a share of the room that is left.
  SetWidth(UInt64, UInt64, Int32?)
  /// Selects the text of the next cell. In the last one it adds a row.
  NextCell
  PreviousCell
}

///|
fn Editor::table_command(
  self : Editor,
  command : TableCommand,
) -> Unit raise Stop {
  let blocks = self.blocks
  if command is SetWidth(id, column, width) {
    guard blocks.find(id) is Some(i) &&
      blocks.list[i].body is Table(table) &&
      table.columns.iter().any(one => one.id == column) else {
      raise Refused
    }
    let width = width.bind(picture_size)
    self.set_table(
      i,
      table.with_columns(one => {
        if one.id == column {
          { ..one, width, }
        } else {
          one
        }
      }),
    )
    return
  }
  guard blocks.area(self.state.selection) is Some((i, table, area)) else {
    raise Refused
  }
  let { top, left, bottom, right, } = area
  let wide = table.columns.length()
  let high = table.rows.length()
  match command {
    AddRow(after~) =>
      self.add_row(i, table, if after { bottom + 1 } else { top })
    AddColumn(after~) => {
      if wide == max_columns || high * (wide + 1) > max_cells {
        raise Refused
      }
      let at = if after { right + 1 } else { left }
      self.set_table(
        i,
        table.spliced(at, at, [{ id: 0UL, align: None, width: None, }]),
      )
    }
    DeleteRows => {
      if bottom - top + 1 == high {
        return self.delete_table(i)
      }
      let rows = table.rows.iter().collect()
      ignore(rows.drain(top, bottom + 1))
      let table = { ..table, rows: ReadOnlyArray::from_array(rows), }
      self.set_table(i, table)
      self.set_caret(table.cell(top.min(rows.length() - 1), left), 0)
    }
    DeleteColumns => {
      if right - left + 1 == wide {
        return self.delete_table(i)
      }
      let table = table.spliced(left, right + 1, [])
      self.set_table(i, table)
      self.set_caret(table.cell(top, left.min(table.columns.length() - 1)), 0)
    }
    ToggleHeader => self.set_table(i, { ..table, header: !table.header, })
    SetAlign(align) => {
      let ids = table.column_ids()[left:right + 1].to_owned()
      self.set_table(
        i,
        table.with_columns(one => {
          if ids.contains(one.id) {
            { ..one, align, }
          } else {
            one
          }
        }),
      )
    }
    NextCell => {
      let next = bottom * wide + right + 1
      if next == high * wide {
        self.add_row(i, table, high)
      }
      self.select_cell(i, next)
    }
    PreviousCell => {
      if top + left == 0 {
        raise Refused
      }
      self.select_cell(i, top * wide + left - 1)
    }
    SetWidth(_) => raise Refused
  }
}

///|
fn Editor::set_table(
  self : Editor,
  i : Int32,
  table : Table,
) -> Unit raise Stop {
  self.set_body(i, Table(table))
}

///|
fn Editor::add_row(
  self : Editor,
  i : Int32,
  table : Table,
  at : Int32,
) -> Unit raise Stop {
  let rows = table.rows.iter().collect()
  if (rows.length() + 1) * table.columns.length() > max_cells {
    raise Refused
  }
  rows.insert(at, { id: 0UL, texts: [], })
  self.set_table(
    i,
    Table::of(table.columns.iter().collect(), rows, table.header),
  )
}

///|
fn Editor::delete_table(self : Editor, i : Int32) -> Unit raise Stop {
  self.set_selection(Atom(self.blocks.list[i].id))
  self.delete_selection()
}

///|
/// Selects all of the text in the cell `n` of the table that block `i` is, row by row.
fn Editor::select_cell(self : Editor, i : Int32, n : Int32) -> Unit raise Stop {
  self.touch(selects=true)
  guard self.blocks.list[i].body is Table(table) else { raise Refused }
  let (row, column) = (n / table.columns.length(), n % table.columns.length())
  let start : Pos = { text: table.cell(row, column), offset: 0, }
  let end = { ..start, offset: table.rows[row].texts[column].length(), }
  self.set_selection(self.blocks.settled(Range(start, end)))
  self.state = { ..self.state, pending: None, }
}

///|
fn Table::with_columns(self : Table, f : (Column) -> Column) -> Table {
  { ..self, columns: ReadOnlyArray::from_iter(self.columns.iter().map(f)), }
}

///|
/// The table with these columns, which are empty, in place of those from `from` to before `to`.
fn Table::spliced(
  self : Table,
  from : Int32,
  to : Int32,
  come : Array[Column],
) -> Table {
  let columns = self.columns.iter().collect()
  let texts = come.map(_ => no_inlines)
  let rows = self.rows
    .iter()
    .map(row => {
      let all = row.texts.iter().collect()
      let texts = [..all[:from], ..texts, ..all[to:]]
      { ..row, texts: ReadOnlyArray::from_array(texts), }
    })
  Table::of(
    [..columns[:from], ..come, ..columns[to:]],
    rows.collect(),
    self.header,
  )
}

///|
/// The table that a slice is, when it is nothing else. One cell is only text, as a spreadsheet copies
/// it.
fn Slice::only_table(self : Slice) -> Table? {
  guard self.head.is_empty() &&
    self.blocks is [{ body: Table(table), .. }] &&
    table.rows.length() * table.columns.length() > 1 else {
    return None
  }
  Some(table)
}

///|
/// Pastes a table into the cells from the first selected one on. The table there grows to hold it, or
/// it is refused when that would be too large.
fn Editor::paste_cells(self : Editor, come : Table) -> Unit raise Stop {
  guard self.blocks.area(self.state.selection)
    is Some((i, table, { top, left, .. })) else {
    raise Refused
  }
  let (high, wide) = (table.rows.length(), table.columns.length())
  let bottom = top + come.rows.length()
  let right = left + come.columns.length()
  if right > max_columns || high.max(bottom) * wide.max(right) > max_cells {
    raise Refused
  }
  self.touch()
  if bottom > high || right > wide {
    let columns = table.columns.iter().collect()
    for k in wide..<right {
      columns.push({ ..come.columns[k - left], id: 0UL, width: None, })
    }
    let rows = Array::makei(high.max(bottom), r => {
      table.rows.get(r).unwrap_or({ id: 0UL, texts: [], })
    })
    self.set_table(i, Table::of(columns, rows, table.header))
  }
  guard self.blocks.list[i].body is Table(now) else { raise Refused }
  // Peers see the same clears followed by inserts. The caret is set below,
  // so no intermediate version of the table is needed.
  let block = self.blocks.list[i]
  for clear in [true, false] {
    for r, row in come.rows {
      for k, text in row.texts {
        let was = if clear {
          now.rows[top + r].texts[left + k]
        } else {
          no_inlines
        }
        let next = if clear { no_inlines } else { text }
        if was != next {
          let id = now.cell(top + r, left + k)
          self.note_cell(
            block.id,
            Step(whole_text_edit(id, was, next)),
            id,
            Some(was),
          )
        }
      }
    }
  }
  let rows = now.rows.iter().collect()
  for r, row in come.rows {
    let old = rows[top + r]
    let texts = if row.texts.length() == now.columns.length() {
      row.texts
    } else {
      let texts = old.texts.iter().collect()
      for k, text in row.texts {
        texts[left + k] = text
      }
      ReadOnlyArray::from_array(texts)
    }
    rows[top + r] = { ..old, texts, }
  }
  let filled = { ..now, rows: ReadOnlyArray::from_array(rows), }
  self.blocks.list[i] = { ..block, body: Table(filled), }
  let last = come.rows[bottom - top - 1].texts[right - left - 1]
  self.set_caret(now.cell(bottom - 1, right - 1), last.length())
  self.state = { ..self.state, pending: None, }
}
