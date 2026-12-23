///|
priv struct ResizeGrid {
  f : Fx
  grid : @widgets.DataGrid
  sizes : @signal.Signal[Map[UInt64, Float]]
  /// `(column, cell)` in render order: a remounted cell adds an entry.
  cells : Array[(Int32, @engine.StableId)]
  sorts : Array[@widgets.DataGridSort]
}

///|
/// 320 pt wide: `ID` is declared 80 pt, `Rank` 100 pt and `Status` takes the rest. `Rank` sorts
/// too, since a drag to the right ends over its header.
fn make_resize_grid(initial : Map[UInt64, Float]) -> ResizeGrid raise {
  let f = fx()
  let sizes = f.scope.signal(initial)
  let cells = []
  let sorts = []
  let rows = [90UL, 70UL]
  let grid = f.ui.data_grid(
    f.scope,
    f.root,
    dg_key,
    [
      @widgets.DataGridColumn::new(10UL, "ID", width_pt=80.0, sortable=true),
      @widgets.DataGridColumn::new(20UL, "Rank", width_pt=100.0, sortable=true),
      @widgets.DataGridColumn::new(30UL, "Status"),
    ],
    () => rows.length(),
    viewport_h=140.0,
    row => rows[row],
    key => rows.search(key),
    (_, cell, _, col, _) => cells.push((col, cell.id())),
    () => None,
    on_sort=s => sorts.push(s),
    width_pt=320.0,
    column_sizes=sizes,
  )
  f.frame()
  { f, grid, sizes, cells, sorts, }
}

///|
/// Every header and every mounted cell of a column has the expected width and the same left edge.
fn ResizeGrid::check_widths(
  self : ResizeGrid,
  expected : Array[Float],
) -> Unit raise {
  assert_eq(self.cells.length(), 2 * expected.length())
  let mut x = self.f.scene().abs_rect(self.grid.header.id()).unwrap().x
  for col, id in [10UL, 20UL, 30UL] {
    let header = self.f.key_rect(@widgets.data_grid_header_key(dg_key, id))
    let width = if id == 30UL {
      header.w
    } else {
      let handle = self.f.key_rect(@widgets.data_grid_resize_key(dg_key, id))
      assert_eq(handle.x, header.x + header.w)
      assert_true(handle.w > 0.0)
      header.w + handle.w
    }
    assert_eq(width, expected[col])
    assert_eq(header.x, x)
    x += width
    for cell in self.cells {
      if cell.0 == col {
        let body = self.f.scene().abs_rect(cell.1).unwrap()
        assert_eq(body.w, width)
        assert_eq(body.x, header.x)
      }
    }
  }
}

///|
/// Presses the middle of the `ID` handle and returns the pressed point.
fn ResizeGrid::press_handle(self : ResizeGrid) -> (Float, Float) {
  let r = self.f.key_rect(@widgets.data_grid_resize_key(dg_key, 10UL))
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  self.f.driver.push_pointer(x, y, Down)
  (x, y)
}

///|
test "data grid handle drag resizes its column live and commits the width on release" {
  let original : Map[UInt64, Float] = { 20UL: 110.0 }
  let g = make_resize_grid(original)
  let f = g.f
  g.check_widths([80.0, 110.0, 130.0])
  let (x, y) = g.press_handle()
  // The handle moves with the column, so the second Move must still measure from the press.
  for step in [(20.0F, 100.0F, 110.0F), (40.0F, 120.0F, 90.0F)] {
    f.driver.push_pointer(x + step.0, y, Move)
    f.frame()
    g.check_widths([step.1, 110.0, step.2])
    assert_eq(g.sizes.peek(), { 20UL: 110.0 })
  }
  f.driver.push_pointer(x + 40.0, y, Up)
  f.frame()
  g.check_widths([120.0, 110.0, 90.0])
  assert_eq(g.sizes.peek(), { 10UL: 120.0, 20UL: 110.0 })
  assert_eq(original, { 20UL: 110.0 })
  assert_eq(g.sorts, [])
  // The header beside the handle still sorts.
  f.click_key(@widgets.data_grid_header_key(dg_key, 10UL))
  assert_eq(g.sorts, [{ column: 10UL, dir: Ascending, }])
}

///|
test "data grid Escape cancels a handle drag and keeps the width from before the press" {
  let original : Map[UInt64, Float] = { 10UL: 100.0 }
  let g = make_resize_grid(original)
  let f = g.f
  g.check_widths([100.0, 100.0, 120.0])
  let (x, y) = g.press_handle()
  f.driver.push_pointer(x + 40.0, y, Move)
  f.frame()
  // A resize key during the drag must not commit what Escape is about to undo.
  f.step_key(@engine.vk_right)
  g.check_widths([140.0, 100.0, 80.0])
  assert_eq(g.sizes.peek(), { 10UL: 100.0 })
  f.step_key(@engine.vk_escape)
  g.check_widths([100.0, 100.0, 120.0])
  // The button is still down: neither moving on nor letting go resumes the drag.
  f.driver.push_pointer(x + 60.0, y, Move)
  f.driver.push_pointer(x + 60.0, y, Up)
  f.frame()
  g.check_widths([100.0, 100.0, 120.0])
  assert_eq(g.sizes.peek(), { 10UL: 100.0 })
  assert_eq(original, { 10UL: 100.0 })
  assert_eq(g.sorts, [])
}

///|
test "data grid handle keys step by 8 pt and Home returns to the declared width" {
  let original : Map[UInt64, Float] = { 10UL: 100.0, 20UL: 110.0 }
  let g = make_resize_grid(original)
  let f = g.f
  let handle = @widgets.data_grid_resize_key(dg_key, 10UL)
  for _ in 0..<8 {
    if f.on(handle) {
      break
    }
    f.step_key(@engine.vk_tab)
  }
  assert_true(f.on(handle), msg="Tab must reach the resize handle")
  let cases : Array[(UInt32, Float, Float)] = [
    (@engine.vk_right, 108.0, 102.0),
    (@engine.vk_right, 116.0, 94.0),
    (@engine.vk_left, 108.0, 102.0),
  ]
  for c in cases {
    f.step_key(c.0)
    g.check_widths([c.1, 110.0, c.2])
    assert_eq(g.sizes.peek(), { 10UL: c.1, 20UL: 110.0 })
  }
  f.step_key(@engine.vk_home)
  g.check_widths([80.0, 110.0, 130.0])
  assert_eq(g.sizes.peek().get(20UL), Some(110.0))
  assert_true(f.on(handle))
  assert_eq(original, { 10UL: 100.0, 20UL: 110.0 })
  assert_eq(g.sorts, [])
}

///|
test "data grid resizing keeps the mounted rows, cells, header and handle" {
  let g = make_resize_grid({})
  let f = g.f
  let handle = @widgets.data_grid_resize_key(dg_key, 10UL)
  let header = @widgets.data_grid_header_key(dg_key, 10UL)
  let cells = g.cells.copy()
  let ids = () => {
    [
      g.grid.body.row_id(0).unwrap(),
      g.grid.body.row_id(1).unwrap(),
      f.scene().find_unique_by_key(header),
      f.scene().find_unique_by_key(handle),
    ]
  }
  let before = ids()
  let (x, y) = g.press_handle()
  f.driver.push_pointer(x + 40.0, y, Move)
  f.frame()
  f.driver.push_pointer(x + 40.0, y, Up)
  f.frame()
  f.step_key(@engine.vk_right)
  g.check_widths([128.0, 100.0, 92.0])
  f.step_key(@engine.vk_home)
  g.check_widths([80.0, 100.0, 140.0])
  assert_eq(g.cells, cells)
  assert_eq(ids(), before)
}

///|
test "data grid header key focuses and sorts with a resize handle" {
  let g = make_resize_grid({})
  let key = @widgets.data_grid_header_key(dg_key, 10UL)
  g.f.ax() |> ignore
  assert_true(g.f.driver.push_ax_action(2, key))
  g.f.frame()
  assert_true(g.f.on(key))
  assert_true(g.f.driver.push_ax_action(1, key))
  g.f.frame()
  assert_eq(g.sorts, [{ column: 10UL, dir: Ascending, }])
  assert_true(g.sizes.peek().is_empty())
}
