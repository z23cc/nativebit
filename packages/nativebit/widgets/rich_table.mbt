///|
/// The least width of a column that takes its share of the room, and of one with a width.
let column_width : Float = 120.0

///|
let least_column : Float = 48.0

///|
/// A row of a table, as the list shows it.
#derive(Eq)
priv struct RichTableRow {
  row : @richdoc.Row
  /// The names of its cells.
  names : Array[UInt64]
  columns : ReadOnlyArray[@richdoc.Column]
  at : Int32
  count : Int32
  header : Bool
}

///|
fn RichTableRow::RichTableRow(
  table : @richdoc.Table,
  at : Int32,
) -> RichTableRow {
  let { columns, rows, header, } = table
  {
    row: rows[at],
    names: Array::makei(columns.length(), k => table.cell(at, k)),
    columns,
    at,
    count: rows.length(),
    header,
  }
}

///|
/// What the rows of one table that have nodes share.
priv struct RichGrid {
  /// How far they are scrolled sideways.
  offset : @signal.Signal[Double]
  rows : @signal.Signal[Array[RichGridRow]]
  /// The column whose border is dragged, and its width until the release.
  resized : @signal.Signal[(UInt64, Int32)?]
}

///|
priv struct RichGridRow {
  at : () -> Int32
  size : () -> (Float, Float)
  /// What stands for it in the table that assistive technology is told of.
  mark : @signal.Signal[@signal.NodeHandle?]
}

///|
fn RichRows::grid(self : RichRows, id : UInt64) -> RichGrid {
  self.grids.get_or_init(id, () => {
    self.grids.retain((id, _) => self.editor.doc.index_of(id) is Some(_))
    {
      offset: self.scope.signal(0.0),
      rows: self.scope.signal([]),
      resized: self.scope.signal(None),
    }
  })
}

///|
/// The first and the last cell of a row that are selected, unless the selection is text of one cell.
fn RichRows::picked(
  self : RichRows,
  id : UInt64,
  row : Int32,
) -> (Int32, Int32)? {
  let { rev, doc, .. } = self.editor
  rev.get() |> ignore
  guard (self.focused)() &&
    !(doc.selection() is Range(a, b) && a.text == b.text) &&
    doc.index_of(id).bind(i => doc.cells(i)) is Some(area) &&
    row >= area.top &&
    row <= area.bottom else {
    return None
  }
  Some((area.left, area.right))
}

///|
/// A row of a table. All of them have the same columns whatever is in them, so each is laid out on
/// its own.
fn RichRows::table_row(
  self : RichRows,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  id : UInt64,
  cell : @signal.Signal[RichRow],
) -> Unit {
  let ui = self.ui
  guard cell.peek().body is Row(first) else { return }
  // It may be asked once more while it goes.
  let row = () => if cell.get().body is Row(row) { row } else { first }
  let at = sc.memo(() => row().at)
  let grid = self.grid(id)
  let columns = sc.memo(() => {
    let columns = row().columns
    guard grid.resized.get() is Some((resized, width)) else { return columns }
    columns.map(column => {
      if column.id == resized {
        { ..column, width: Some(width), }
      } else {
        column
      }
    })
  })
  let is_header = sc.memo(() => row().header && row().at == 0)
  let mark = sc.signal(None)
  let view = self.ui.new_box(sc, 0UL, layout={
    ..column_layout(),
    direction: Row,
    overflow: Clip,
  })
  let one : RichGridRow = {
    at: () => at.get(),
    size: ui.driver.watch_node_size(view),
    mark,
  }
  grid.rows.update(rows => [..rows, one])
  sc.on_cleanup(() => {
    grid.rows.update(rows => rows.filter(row => !physical_equal(row, one)))
  })
  @signal.show_in(
    sc,
    parent,
    () => grid.rows.get().all(row => (row.at)() >= at.get()),
    sc => self.table_outline(sc, grid, row),
  )
  parent.append(view) |> ignore
  self.sideways(sc, grid, view, () => at.get() == row().count - 1, parent)
  let lines = ui.surface(sc, view, paint=p => {
    ..@engine.PaintStyle::default(),
    bg: p.border,
  })
  lines.bind_layout(() => {
    let mut least : Float = 1.0
    let mut shares = false
    for column in columns.get() {
      shares = shares || column.width is None
      least += width_of(column) + 1.0
    }
    let layout = if shares {
      column_layout().with_w(Pct(100.0)).with_min_w(Pt(least))
    } else {
      column_layout().with_w(Pt(least))
    }
    {
      ..layout,
      direction: Row,
      gap: 1.0,
      pad_l: 1.0,
      pad_r: 1.0,
      pad_t: if at.get() == 0 {
        1.0
      } else {
        0.0
      },
      pad_b: 1.0,
    }
  })
  let picked = sc.memo(() => self.picked(id, at.get()))
  // Text cannot be aligned anew, so that is another cell.
  let key = (row : RichTableRow, k : Int32) => {
    let look = match row.columns[k].align {
      None => 0UL
      Some(Left) => 1UL
      Some(Center) => 2UL
      Some(Right) => 3UL
    }
    part_key(
      row.names[k],
      look * 2UL + (if is_header.get() { 1UL } else { 0UL }),
    )
  }
  @signal.for_each_in(
    sc,
    lines,
    () => {
      let row = row()
      Array::makei(row.names.length(), k => key(row, k))
    },
    (sc, wanted) => {
      let now = row()
      let first = now.names.mapi((k, _) => key(now, k)).search(wanted).unwrap()
      let name = now.names[first]
      let k = sc.memo(() => row().names.search(name).unwrap_or(first))
      let box = ui.new_box(sc, 0UL)
      add_node(sc, self.boxes, name, box)
      box.bind_layout(() => {
        let column = columns.get().get(k.get())
        {
          ..column_layout().with_w(
            Pt(column.map_or(column_width, column => width_of(column))),
          ),
          flex_grow: if column is Some({ width: None, .. }) {
            1.0
          } else {
            0.0
          },
          pad_l: 12.0,
          pad_r: 12.0,
          pad_t: 7.0,
          pad_b: 7.0,
        }
      })
      box.bind_paint(() => {
        let p = ui.palette.get()
        let bg = if is_header.get() { p.bg_input } else { p.bg_elevated }
        let is_picked = picked.get() is Some((from, to)) &&
          k.get() >= from &&
          k.get() <= to
        Some({
          ..@engine.PaintStyle::default(),
          bg: if is_picked {
            mix_color(bg, @nb.Color::rgb(59, 130, 246), 85)
          } else {
            bg
          },
        })
      })
      sc.effect(() => {
        let place = @signal.AxCell::new(at.get() + 1, k.get() + 1).unwrap()
        ui.driver.set_ax_role(
          box,
          Some(
            if is_header.get() {
              ColumnHeader(place, Unsorted)
            } else {
              Cell(place, false)
            },
          ),
        )
        |> ignore
      })
      sc.effect(() => ui.driver.set_ax_owner(box, mark.get()) |> ignore)
      let text = sc.memo(() => row().row.texts.get(k.get()))
      ui.bind_ax_label(sc, box, () => {
        text.get().map_or("", text => text.plain_text())
      })
      let is_rtl = ui.driver.direction(sc) is Rtl
      self.lettering(
        sc,
        box,
        name,
        () => {
          text.get() |> ignore
          (cell.get().soft, cell.get().done)
        },
        size=14.0,
        format=@engine.TextFormat::new(
          weight=if is_header.peek() { Semibold } else { Regular },
          line_height=1.6,
          align=match now.columns[k.peek()].align {
            None => Start
            Some(Center) => Center
            Some(Left) => if is_rtl { End } else { Start }
            Some(Right) => if is_rtl { Start } else { End }
          },
        ),
        // All of the cell is a place to press.
        layout={ ..@engine.LayoutStyle::default(), flex_grow: 1.0, },
      )
      |> ignore
      @signal.show_in(sc, box, () => !(self.read_only)(), sc => {
        self.column_border(sc, id, grid, box, now.columns[first].id)
      })
      box
    },
  )
}

///|
/// The end of a cell, where a drag makes the column wider. The document has the width when the
/// pointer lets go, as one step to undo.
fn RichRows::column_border(
  self : RichRows,
  sc : @signal.Scope,
  id : UInt64,
  grid : RichGrid,
  box : @signal.NodeHandle,
  column : UInt64,
) -> @signal.NodeHandle {
  let { driver, .. } = self.ui
  // It covers the line after the cell too.
  let border = self.ui.new_box(
    sc,
    1UL,
    layout=@engine.LayoutStyle::default()
      .with_w(Pt(8.0))
      .with_absolute(top=Pt(0.0), bottom=Pt(0.0), end=Pt(-1.0)),
  )
  driver.set_ax_hidden(border, true) |> ignore
  driver.bind_cursor(border, _ => Some(ResizeColumn)) |> ignore
  let start : Ref[Float?] = Ref(None)
  driver.on_drag(border, event => {
    if event.phase is Down {
      start.val = driver.scene().abs_rect(box.id()).map(rect => rect.w)
    }
    guard start.val is Some(width) else { return }
    // How wide the pointer makes it, unless it is back where it began.
    let by = self.ui.inline_delta(sc, event.x - event.start_x)
    let wanted = if by == 0.0 {
      None
    } else {
      Some((width + by).max(least_column).round().to_int())
    }
    if event.phase is Move {
      grid.resized.set(wanted.map(width => (column, width)))
    }
    if event.phase is (Up | Cancel) {
      start.val = None
      if event.phase is Up && wanted is Some(_) {
        self.editor.run(Table(SetWidth(id, column, wanted))) |> ignore
      }
      grid.resized.set(None)
    }
  })
  |> ignore
  sc.on_cleanup(() => if start.val is Some(_) { grid.resized.set(None) })
  border
}

///|
fn width_of(column : @richdoc.Column) -> Float {
  match column.width {
    Some(width) => Float::from_int(width).max(least_column)
    None => column_width
  }
}

///|
/// What assistive technology is told of a table: a box over the rows that have nodes, with one for
/// each of these. The cells name theirs as their row. It stands in the first of the rows, so the
/// table is read where it is, and under that row, which is what the pointer is for.
fn RichRows::table_outline(
  self : RichRows,
  sc : @signal.Scope,
  grid : RichGrid,
  row : () -> RichTableRow,
) -> @signal.NodeHandle {
  let ui = self.ui
  let table = ui.new_box(sc, 0UL)
  let rows = sc.memo(() => {
    grid.rows.get().map(row => ((row.at)(), (row.size)().1))..sort()
  })
  table.bind_layout(() => {
    let height = rows.get().fold(init=(0.0 : Float), (sum, row) => sum + row.1)
    // An absolute place would put it over the row.
    {
      ..column_layout().with_w(Pct(100.0)).with_h(Pt(height)),
      margin_b: -height,
    }
  })
  let shape = sc.memo(() => (row().count, row().columns.length()))
  sc.effect(() => {
    let (rows, columns) = shape.get()
    ui.driver.set_ax_role(table, Some(Table(rows, columns))) |> ignore
  })
  @signal.for_each_in(
    sc,
    table,
    () => rows.get().map(row => row.0.to_uint64() + 1UL),
    (sc, key) => {
      let at = key.to_int() - 1
      let node = ui.new_box(sc, 0UL)
      node.bind_layout(() => {
        let height = rows
          .get()
          .iter()
          .find_first(row => row.0 == at)
          .map_or((0.0 : Float), row => row.1)
        column_layout().with_h(Pt(height))
      })
      ui.driver.set_ax_role(node, Some(TableRow(at + 1, false))) |> ignore
      // A row that comes to this place later takes it too.
      sc.effect(() => {
        for row in grid.rows.get() {
          if (row.at)() == at {
            row.mark.set(Some(node))
          }
        }
      })
      node
    },
  )
  table
}

///|
/// Scrolls all rows of a table as one. The last one has the scrollbar.
fn RichRows::sideways(
  self : RichRows,
  sc : @signal.Scope,
  grid : RichGrid,
  view : @signal.NodeHandle,
  is_last : () -> Bool,
  parent : @signal.NodeHandle,
) -> Unit {
  let ui = self.ui
  let scene = ui.scene()
  let scroll = ui.driver.watch_scroll(view)
  // From where a line starts. `offset` of the scroll is behind a move that was made just now.
  let now = () => {
    let x = scene.scroll_offset_d(view.id()).map_or(0.0, at => at.0)
    if scroll.direction() is Rtl {
      scene.scroll_limits(view.id()).0 - x
    } else {
      x
    }
  }
  let mut told = 0.0
  sc.effect(() => {
    // It can be moved only once it is laid out.
    scroll.offset() |> ignore
    scroll.content() |> ignore
    scroll.viewport() |> ignore
    let offset = grid.offset.get()
    if now() != told {
      told = now()
      grid.offset.set(told)
    } else if offset != told {
      scroll.set_offset(offset, 0.0)
      told = now()
    }
  })
  let wide = sc.memo(() => scroll.content().0 > scroll.viewport().0 + 0.5)
  @signal.show_in(sc, parent, () => wide.get() && is_last(), sc => {
    let box = ui.new_box(sc, 0UL, layout=column_layout())
    ui.scrollbar(sc, box, scroll, horizontal=true) |> ignore
    box
  })
}
