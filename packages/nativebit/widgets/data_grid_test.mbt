///|
test "data grid update clamps, activates, and toggles sort; model round-trips" {
  let row_key = fn(row) { [90UL, 70UL, 50UL][row] }
  let initial = @widgets.DataGridModel::new()
  let (first, _) = @widgets.data_grid_update(initial, SetActive(-1), 3, row_key)
  assert_eq(first.active_key, Some(90UL))
  let (last, _) = @widgets.data_grid_update(first, SetActive(3), 3, row_key)
  assert_eq(last.active_key, Some(50UL))
  let (empty, _) = @widgets.data_grid_update(last, SetActive(0), 0, row_key)
  assert_eq(empty.active_key, None)

  let (selected, activation) = @widgets.data_grid_update(
    empty,
    Activate(1),
    3,
    row_key,
  )
  assert_eq(activation, Activated(70UL, 1))
  assert_eq(selected.active_key, Some(70UL))
  assert_eq(selected.selected_key, Some(70UL))
  for row in [-1, 3] {
    assert_eq(
      @widgets.data_grid_update(selected, Activate(row), 3, row_key),
      (selected, Idle),
    )
  }
  let (clicked, click_outcome) = @widgets.data_grid_update(
    empty,
    Click(50UL, 2),
    3,
    row_key,
  )
  assert_eq(click_outcome, Activated(50UL, 2))
  assert_eq(clicked.selected_key, Some(50UL))
  for stale in [(90UL, 1), (70UL, 3), (70UL, -1)] {
    let (k, row) = stale
    assert_eq(
      @widgets.data_grid_update(selected, Click(k, row), 3, row_key),
      (selected, Idle),
    )
  }

  let asc : @widgets.DataGridSort = { column: 10UL, dir: Ascending, }
  let (sorted, sort_outcome) = @widgets.data_grid_update(
    selected,
    ToggleSort(10UL),
    3,
    row_key,
  )
  assert_eq(sort_outcome, SortChanged(asc))
  assert_eq(sorted.sort, Some(asc))
  let desc : @widgets.DataGridSort = { column: 10UL, dir: Descending, }
  let (flipped, flip_outcome) = @widgets.data_grid_update(
    sorted,
    ToggleSort(10UL),
    3,
    row_key,
  )
  assert_eq(flip_outcome, SortChanged(desc))
  assert_eq(flipped.sort, Some(desc))
  assert_eq(
    @widgets.data_grid_update(flipped, ToggleSort(10UL), 3, row_key),
    (sorted, SortChanged(asc)),
  )
  let other_asc : @widgets.DataGridSort = { column: 20UL, dir: Ascending, }
  let (switched, switch_outcome) = @widgets.data_grid_update(
    flipped,
    ToggleSort(20UL),
    3,
    row_key,
  )
  assert_eq(switch_outcome, SortChanged(other_asc))
  assert_eq(switched, { ..selected, sort: Some(other_asc), })
}

///|
test "data grid two flex columns split the nonnegative width remaining after fixed columns" {
  let columns = [
    @widgets.DataGridColumn::new(1UL, "Fixed A", width_pt=40.0),
    @widgets.DataGridColumn::new(2UL, "Flex A"),
    @widgets.DataGridColumn::new(3UL, "Fixed B", width_pt=20.0),
    @widgets.DataGridColumn::new(4UL, "Flex B", width_pt=-1.0),
  ]
  assert_eq(@widgets.data_grid_column_widths(columns, 160.0), [
    40.0, 50.0, 20.0, 50.0,
  ])
  assert_eq(@widgets.data_grid_column_widths(columns, 50.0), [
    40.0, 0.0, 20.0, 0.0,
  ])
}

///|
let dg_key : UInt64 = 0xD6D6UL

///|
priv struct Grid {
  f : Fx
  rows : @signal.Signal[Array[UInt64]]
  sort : @signal.Signal[@widgets.DataGridSort?]
  outcomes : Ref[Array[String]]
  grid : @widgets.DataGrid
}

///|
fn make_grid(
  rows~ : Array[UInt64] = [90UL, 70UL, 50UL, 30UL, 10UL],
  columns~ : Array[@widgets.DataGridColumn] = [
    @widgets.DataGridColumn::new(10UL, "ID", sortable=true),
    @widgets.DataGridColumn::new(20UL, "Rank", sortable=true),
    @widgets.DataGridColumn::new(30UL, "Status"),
  ],
  width~ : Float = 320.0,
) -> Grid raise {
  let f = fx(w=480.0, h=640.0)
  let rows_sig = f.scope.signal(rows)
  let sort : @signal.Signal[@widgets.DataGridSort?] = f.scope.signal(None)
  let outcomes = Ref([])
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    columns,
    () => rows_sig.get().length(),
    viewport_h=168.0,
    row => rows_sig.get()[row],
    key => rows_sig.get().search(key),
    (sc, cell, row, col, state) => {
      f.ui.data_grid_text(
        sc,
        cell,
        () => if col == 2 { "Ready" } else { "\{rows_sig.get()[row]}" },
        state,
      )
      |> ignore
    },
    () => sort.get(),
    on_sort=s => {
      outcomes.val.push(
        "sort \{s.column} \{if s.dir is Ascending { "Ascending" } else { "Descending" }}",
      )
      sort.set(Some(s))
      let sorted = rows_sig.peek().copy()
      sorted.sort_by((a, b) => {
        if s.dir is Ascending {
          a.compare(b)
        } else {
          b.compare(a)
        }
      })
      rows_sig.set(sorted)
    },
    on_activate=(k, row) => outcomes.val.push("activate \{k} \{row}"),
    row_label=row => "Record \{rows_sig.get()[row]}",
    width_pt=width,
  )
  f.frame()
  { f, rows: rows_sig, sort, outcomes, grid, }
}

///|
fn Grid::click_header(self : Grid, col : UInt64) -> Unit raise {
  self.f.click_key(@widgets.data_grid_header_key(dg_key, col))
  self.f.frame()
}

///|
fn Grid::cursor_key(self : Grid) -> UInt64? {
  let i = self.f.driver.list_cursor(self.grid.body)
  let rows = self.rows.get()
  if i >= 0 && i < rows.length() {
    Some(rows[i])
  } else {
    None
  }
}

///|
test "data grid Tab visits headers then the body, Down and Return activate, and a header click sorts" {
  let g = make_grid()
  let f = g.f
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.on(@widgets.data_grid_header_key(dg_key, 10UL)))
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.on(@widgets.data_grid_header_key(dg_key, 20UL)))
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.on(@widgets.data_grid_list_key(dg_key)))
  assert_eq(f.press(@engine.vk_down), L1a)
  assert_eq(g.cursor_key(), Some(90UL))
  assert_eq(g.outcomes.val.length(), 0)
  f.press(@engine.vk_return) |> ignore
  assert_true(g.outcomes.val == ["activate 90 0"])
  g.click_header(10UL)
  assert_true(g.outcomes.val == ["activate 90 0", "sort 10 Ascending"])
  assert_true(g.sort.get() is Some({ column: 10UL, dir: Ascending, }))
  // A focused sortable header also sorts from Return.
  assert_true(f.on(@widgets.data_grid_header_key(dg_key, 10UL)))
  f.press(@engine.vk_return) |> ignore
  assert_true(g.sort.get() is Some({ column: 10UL, dir: Descending, }))
}

///|
test "data grid Down follows the active key to its new row after sorting" {
  let g = make_grid()
  let f = g.f
  for _ in 0..<3 {
    f.press(@engine.vk_tab) |> ignore
  }
  assert_true(f.on(@widgets.data_grid_list_key(dg_key)))
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_true(g.outcomes.val == ["activate 70 1"])
  g.click_header(10UL)
  assert_eq(g.rows.get().search(70UL), Some(3))
  assert_eq(g.cursor_key(), Some(70UL))
  // The clicked header holds focus; Tab leads back into the body, where Down continues from the
  // moved row.
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.on(@widgets.data_grid_list_key(dg_key)))
  f.press(@engine.vk_down) |> ignore
  assert_eq(g.cursor_key(), Some(90UL))
}

///|
test "data grid keeps 100k rows virtualized while Down reveals the active row" {
  let rows = Array::makei(100_000, i => i.to_uint64())
  let g = make_grid(rows~)
  let f = g.f
  assert_eq(g.grid.body.total_rows(), 100_000)
  assert_true(g.grid.body.mounted_rows() > 0 && g.grid.body.mounted_rows() < 60)
  for _ in 0..<3 {
    f.press(@engine.vk_tab) |> ignore
  }
  for _ in 0..<20 {
    f.press(@engine.vk_down) |> ignore
  }
  assert_eq(g.cursor_key(), Some(19UL))
  let (_, scroll_y) = f
    .scene()
    .scroll_offset_d(g.grid.body.node().id())
    .unwrap()
  assert_true(scroll_y > 0.0)
  assert_true(g.grid.body.mounted_rows() > 0 && g.grid.body.mounted_rows() < 60)
}

///|
test "data grid AX reports grid, rows and column headers" {
  let g = make_grid()
  g.click_header(10UL)
  let recs = g.f.ax()
  assert_true(recs.any(r => r.role == 42U && !r.label.is_empty()))
  assert_false(
    recs.any(r => {
      r.role == 5U &&
      r.parent_idx >= 0 &&
      recs[r.parent_idx].role == 42U &&
      recs[r.parent_idx].label == r.label
    }),
  )
  let list = recs.filter(r => r.role == 37U)
  assert_eq(list.length(), 1)
  assert_true(recs.any(r => r.role == 39U && r.label == "Record 10"))
  assert_true(recs.any(r => r.role == 40U && r.label == "ID, sorted ascending"))
  assert_true(recs.any(r => r.role == 40U && r.label == "Status"))
  assert_false(recs.any(r => r.role == 2U && r.label.contains("Status")))
}

///|
test "a click pressed before an external re-sort activates the record it pressed, not the row that moved under it" {
  let g = make_grid()
  let f = g.f
  let list = g.grid.body
  let row0 = list.row_id(0).unwrap()
  let r = f.scene().abs_rect(row0).unwrap()
  f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Down)
  assert_eq(g.rows.get()[0], 90UL)
  g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
  f.frame()
  f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Up)
  f.frame()
  // Rule G: the press found the row showing 90, so the click acts on 90 where it is now.
  assert_true(g.outcomes.val == ["activate 90 4"])
  // A plain click on the same row afterwards acts on what it shows now.
  f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Down)
  f.driver.push_pointer(r.x + r.w / 2.0, r.y + r.h / 2.0, Up)
  assert_true(g.outcomes.val == ["activate 90 4", "activate 10 0"])
}

///|
test "data grid columns wider than the grid are clipped for hit-testing" {
  let g = make_grid(
    columns=[
      @widgets.DataGridColumn::new(10UL, "ID", width_pt=120.0),
      @widgets.DataGridColumn::new(20UL, "Rank", width_pt=100.0, sortable=true),
    ],
    width=150.0,
  )
  let f = g.f
  let header = f
    .scene()
    .abs_rect(
      f.scene().find_unique_by_key(@widgets.data_grid_header_key(dg_key, 20UL)),
    )
    .unwrap()
  let grid = f.scene().abs_rect(f.scene().find_unique_by_key(dg_key)).unwrap()
  assert_eq(grid.w, 150.0)
  let y = header.y + header.h / 2.0
  f.driver.push_pointer(grid.x + grid.w + 20.0, y, Down)
  f.driver.push_pointer(grid.x + grid.w + 20.0, y, Up)
  f.frame()
  assert_eq(g.outcomes.val.length(), 0)
  f.driver.push_pointer(grid.x + 140.0, y, Down)
  f.driver.push_pointer(grid.x + 140.0, y, Up)
  f.frame()
  assert_true(g.outcomes.val == ["sort 20 Ascending"])
}

///|
test "data grid reveals the active row when a re-sort moves it out of view" {
  let rows = Array::makei(1000, i => i.to_uint64())
  let g = make_grid(rows~)
  let f = g.f
  for _ in 0..<3 {
    f.press(@engine.vk_tab) |> ignore
  }
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(g.cursor_key(), Some(0UL))
  g.click_header(10UL)
  g.click_header(10UL)
  assert_true(g.sort.get() is Some({ column: 10UL, dir: Descending, }))
  assert_eq(g.cursor_key(), Some(0UL))
  assert_eq(f.driver.list_cursor(g.grid.body), 999)
  f.frame()
  assert_true(g.grid.body.row_id(999) is Some(_))
}

///|
test "AX grid uses ordered filtered totals and stays stable on an idle frame" {
  let g = make_grid()
  let read = () => ax_view(g.f.driver.encode_ax_packet_v7(1U).unwrap())
  let before = read()
  assert_true(
    before.any(n => n.role == 37U && n.row_index == 6 && n.row_count == 3),
  )
  g.click_header(10UL)
  let sorted = read()
  assert_true(
    sorted.any(n => n.role == 39U && n.row_index == 2 && n.label == "Record 10"),
  )
  assert_true(sorted.any(n => n.role == 40U && n.value == "sorted ascending"))
  g.rows.set([50UL, 90UL])
  g.f.frame()
  let filtered = read()
  assert_true(filtered.any(n => n.role == 37U && n.row_index == 3))
  assert_true(
    filtered.any(n => {
      n.role == 39U && n.row_index == 2 && n.label == "Record 50"
    }),
  )
  let revision = g.f.driver.ax_revision()
  g.f.frame()
  assert_eq(g.f.driver.ax_revision(), revision)
  assert_true(read() == filtered)
}
