///|
struct VarFixture {
  driver : @signal.SceneDriver
  list : @signal.VarListHandle
  heights : @signal.Signal[Array[Float]]
  log : @signal.Signal[@engine.VarListEditLog]
}

///|
fn var_fixture(n : Int32, h : (Int32) -> Float) -> VarFixture {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=400.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let ext = @signal.WorkbenchExt::new(driver)
  let init : Array[Float] = Array::makei(n, h)
  let heights = root.scope().signal(init)
  let log = root.scope().signal(@engine.VarListEditLog::empty())
  let list = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    0x5033UL,
    viewport_h=400.0,
    () => heights.get().length(),
    (sc, row_node, row) => {
      let rh = heights.peek()[row]
      let cell = @signal.NodeHandle::box(
        sc,
        driver.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(rh)),
      )
      ignore(row_node.append(cell))
    },
    edit_log=() => log.get(),
  )
  assert_true(ext.install()) catch {
    _ => panic()
  }
  { driver, list, heights, log, }
}

///|
fn var_frame(f : VarFixture) -> Unit {
  let out = f.driver.begin_frame_ext(
    400.0,
    400.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    f.driver.on_submit_result_ext(Accepted)
  }
}

///|
fn first_visible(f : VarFixture) -> (Int32, Float) {
  let (s, e) = f.list.window()
  for row = s; row < e; row = row + 1 {
    let r = f.driver.scene().abs_rect(f.list.row_id(row).unwrap()).unwrap()
    if r.y >= 0.0 && r.y < 400.0 {
      return (row, r.y)
    }
  }
  (-1, 0.0)
}

///|
test "var list mounts a measured window and prepends with zero drift" {
  let f = var_fixture(200, i => Float::from_int(28 + i % 5 * 24))
  var_frame(f)
  var_frame(f)
  let (s, e) = f.list.window()
  assert_true(s == 0 && e > 0)
  assert_true(f.list.measured_count() > 0)
  // Every mounted row measures what the index holds.
  for row = s; row < e; row = row + 1 {
    let id = f.list.row_id(row).unwrap()
    let r = f.driver.scene().abs_rect(id).unwrap()
    assert_true((r.h.to_double() - f.list.row_height(row)).abs() < 0.5)
  }
  f.list.scroll_to(1200.0)
  var_frame(f)
  var_frame(f)
  assert_true((f.list.scroll_y() - 1200.0).abs() < 0.01)
  let (row_before, y_before) = first_visible(f)
  assert_true(row_before > 0)
  // Prepend 50 tall rows through the edit log.
  let next : Array[Float] = Array::make(50, 140.0)
  next.append(f.heights.peek())
  f.heights.set(next)
  f.log.set(f.log.peek().push(Splice(0, 0, 50)))
  var_frame(f)
  var_frame(f)
  let id = f.list.row_id(row_before + 50).unwrap()
  let y_after = f.driver.scene().abs_rect(id).unwrap().y
  assert_true((y_after - y_before).abs() <= 0.05)
  assert_false(f.list.is_unconverged())
}

///|
test "var list restores an anchor and converges a 10x estimate within 3 frames" {
  let f = var_fixture(10_000, _ => 100.0)
  var_frame(f)
  var_frame(f)
  var_frame(f)
  assert_true((f.list.est_pt() - 100.0).abs() < 1.0)
  assert_true(f.list.mounted_rows() <= 12)
  f.list.restore_anchor(500, 30.0)
  var_frame(f)
  var_frame(f)
  let (row, off) = f.list.anchor()
  assert_eq(row, 500)
  assert_true((off - 30.0).abs() < 0.01)
  // Keyboard: End reveals the last row at the bottom.
  assert_true(f.list.handle_key(@signal.KeyInput::key(@engine.vk_end)))
  var_frame(f)
  var_frame(f)
  assert_eq(f.list.active_row(), 9999)
  let last = f.driver.scene().abs_rect(f.list.row_id(9999).unwrap()).unwrap()
  assert_true((last.y + last.h - 400.0).abs() < 0.05)
}
