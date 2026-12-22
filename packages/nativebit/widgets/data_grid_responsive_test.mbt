///|
test "data grid resizes mounted headers and cells as grid and column widths change" {
  let f = fx()
  let width = f.scope.signal(320.0F)
  let rank_width : @signal.Signal[Float?] = f.scope.signal(None)
  let columns = [
    @widgets.DataGridColumn::new(10UL, "ID", width_pt=80.0),
    @widgets.DataGridColumn::new(20UL, "Rank"),
    @widgets.DataGridColumn::new(30UL, "Status"),
  ]
  let cells : Array[(Int32, @engine.StableId)] = []
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    columns,
    () => 1,
    viewport_h=140.0,
    _ => 90UL,
    key => if key == 90UL { Some(0) } else { None },
    (_, cell, _, col, _) => cells.push((col, cell.id())),
    () => None,
    width=() => width.get(),
    column_width=id => if id == 20UL { rank_width.get() } else { None },
  )
  f.frame()
  let scene = f.scene()
  let headers = columns.map(col => {
    scene.find_unique_by_key(@widgets.data_grid_header_key(dg_key, col.id))
  })
  fn check(total : Float, expected : Array[Float]) -> Unit raise {
    assert_eq(scene.abs_rect(grid.root.id()).unwrap().w, total)
    assert_eq(scene.abs_rect(grid.header.id()).unwrap().w, total)
    assert_eq(cells.length(), columns.length())
    for (col, cell) in cells {
      let header = scene.abs_rect(headers[col]).unwrap()
      let body = scene.abs_rect(cell).unwrap()
      assert_eq(header.w, expected[col])
      assert_eq(body.w, header.w)
      assert_eq(body.x, header.x)
    }
  }
  check(320.0, [80.0, 120.0, 120.0])
  width.set(400.0)
  f.frame()
  check(400.0, [80.0, 160.0, 160.0])
  rank_width.set(Some(140.0))
  f.frame()
  check(400.0, [80.0, 140.0, 180.0])
  rank_width.set(None)
  f.frame()
  check(400.0, [80.0, 160.0, 160.0])
}

///|
test "data grid follows controlled selection and cursor keys across a reorder" {
  let f = fx()
  let rows = f.scope.signal([90UL, 70UL, 50UL])
  let selection : @signal.Signal[UInt64?] = f.scope.signal(None)
  let cursor : @signal.Signal[UInt64?] = f.scope.signal(None)
  let selected = Array::make(3, false)
  let active = Array::make(3, false)
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    [@widgets.DataGridColumn::new(10UL, "ID")],
    () => rows.get().length(),
    viewport_h=140.0,
    row => rows.get()[row],
    key => rows.get().search(key),
    (sc, _, row, _, state) => {
      sc.effect(() => {
        selected[row] = (state.selected)()
        active[row] = (state.active)()
      })
    },
    () => None,
    selection~,
    cursor~,
  )
  f.frame()
  selection.set(Some(90UL))
  cursor.set(Some(70UL))
  f.frame()
  assert_eq(selected, [true, false, false])
  assert_eq(active, [false, true, false])
  assert_eq(f.driver.list_cursor(grid.body), 1)
  rows.set([70UL, 50UL, 90UL])
  f.frame()
  assert_eq(selection.get(), Some(90UL))
  assert_eq(cursor.get(), Some(70UL))
  assert_eq(selected, [false, false, true])
  assert_eq(active, [true, false, false])
  assert_eq(f.driver.list_cursor(grid.body), 0)
  selection.set(None)
  cursor.set(None)
  f.frame()
  assert_eq(selected, [false, false, false])
  assert_eq(active, [false, false, false])
  assert_eq(f.driver.list_cursor(grid.body), -1)
}

///|
test "data grid scrolls headers and cells together and resets when columns fit" {
  let f = fx()
  let width = f.scope.signal(220.0F)
  let rank_cell = Ref(@engine.StableId::invalid())
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    [
      @widgets.DataGridColumn::new(10UL, "ID", width_pt=200.0),
      @widgets.DataGridColumn::new(20UL, "Rank", width_pt=200.0),
    ],
    () => 1,
    viewport_h=140.0,
    _ => 90UL,
    key => if key == 90UL { Some(0) } else { None },
    (_, cell, _, col, _) => if col == 1 { rank_cell.val = cell.id() },
    () => None,
    width=() => width.get(),
  )
  f.frame()
  fn aligned_x() -> Float raise {
    let header = f.key_rect(@widgets.data_grid_header_key(dg_key, 20UL))
    let cell = f.scene().abs_rect(rank_cell.val).unwrap()
    assert_eq(header.x, cell.x)
    return header.x
  }
  let start = aligned_x()
  let header = f.scene().abs_rect(grid.header.id()).unwrap()
  assert_true(
    f.driver.push_scroll(header.x + 50.0, header.y + header.h / 2.0, 100.0, 0.0),
  )
  f.frame()
  assert_true(aligned_x() < start)
  width.set(440.0)
  f.frame()
  assert_eq(aligned_x(), start)
}

///|
test "data grid Home and End reach the bounds and PageDown uses the resized viewport" {
  let f = fx()
  let row_h = f.ui.metrics.peek().row_h_pt
  let height = f.scope.signal(3.0 * row_h)
  let rows = Array::makei(40, i => i.to_uint64())
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    [@widgets.DataGridColumn::new(10UL, "ID")],
    () => rows.length(),
    viewport_h=height.peek(),
    row => rows[row],
    key => rows.search(key),
    (_, _, _, _, _) => (),
    () => None,
    height=() => height.get(),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.on(@widgets.data_grid_list_key(dg_key)))
  f.step_key(@engine.vk_end)
  assert_eq(f.driver.list_cursor(grid.body), rows.length() - 1)
  f.step_key(@engine.vk_home)
  assert_eq(f.driver.list_cursor(grid.body), 0)
  f.step_key(@engine.vk_page_down)
  assert_eq(f.driver.list_cursor(grid.body), 3)
  height.set(6.0 * row_h)
  f.frame()
  assert_eq(
    f.scene().abs_rect(grid.body.node().id()).unwrap().h.to_double(),
    height.peek(),
  )
  f.step_key(@engine.vk_page_down)
  assert_eq(f.driver.list_cursor(grid.body), 9)
}
