///|
struct VarParityItem {
  id : UInt64
  height : Float
}

///|
struct VarParityFx {
  driver : @signal.SceneDriver
  ext : @signal.WorkbenchExt
  list : @signal.VarListHandle
  items : @signal.Signal[Array[VarParityItem]]
  log : @signal.Signal[@engine.VarListEditLog]
}

///|
fn make_var_items(
  start_id : Int32,
  n : Int32,
  h : (Int32) -> Float,
) -> Array[VarParityItem] {
  Array::makei(n, i => {
    id: (start_id + i + 1).to_uint64() * 0x9E37_79B9UL,
    height: h(i),
  })
}

///|
fn var_parity_fx(
  init_items : Array[VarParityItem],
  initial_est_pt~ : Double = 40.0,
  overscan_pt~ : Double = 240.0,
  anchor_mode~ : @engine.VarListAnchorMode = TopAnchor,
  use_row_key~ : Bool = true,
  viewport_h~ : Double = 400.0,
  key~ : UInt64 = 0x5033_0001UL,
) -> VarParityFx {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=400.0,
    viewport_h=Float::from_double(viewport_h),
  )
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default()
        .with_w(Pt(400.0))
        .with_h(Pt(Float::from_double(viewport_h))),
    )
    .unwrap()
  let ext = @signal.WorkbenchExt::new(driver)
  let items = root.scope().signal(init_items)
  let log = root.scope().signal(@engine.VarListEditLog::empty())
  let row_key : ((Int32) -> UInt64)? = if use_row_key {
    Some(r => {
      let arr = items.peek()
      if r >= 0 && r < arr.length() {
        arr[r].id
      } else {
        0UL
      }
    })
  } else {
    None
  }
  let list = @signal.mount_var_list(
    ext,
    root.scope(),
    root,
    key,
    viewport_h~,
    () => items.get().length(),
    (sc, row_node, row) => {
      let rh = items.peek()[row].height
      let cell = @signal.NodeHandle::box(
        sc,
        driver.scene(),
        0UL,
        layout=@engine.LayoutStyle::default().with_h(Pt(rh)),
        paint={
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(28, 34, 46),
        },
      )
      ignore(row_node.append(cell))
    },
    edit_log=() => log.get(),
    initial_est_pt~,
    overscan_pt~,
    anchor_mode~,
    row_key?,
  )
  assert_true(ext.install()) catch {
    _ => panic()
  }
  { driver, ext, list, items, log, }
}

///|
fn var_parity_frame(f : VarParityFx) -> @signal.FrameOutcome {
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
  out
}

///|
fn var_parity_first_visible(f : VarParityFx) -> (Int32, UInt64, Float) {
  let (s, e) = f.list.window()
  let arr = f.items.peek()
  for row = s; row < e; row = row + 1 {
    let r = f.driver.scene().abs_rect(f.list.row_id(row).unwrap()).unwrap()
    if r.y >= 0.0 && r.y < 400.0 {
      return (row, arr[row].id, r.y)
    }
  }
  (-1, 0UL, 0.0)
}

///|
fn var_parity_prepend(
  f : VarParityFx,
  new_items : Array[VarParityItem],
  max_keep~ : Int32 = 64,
) -> Unit {
  let merged = new_items.copy()
  merged.append(f.items.peek())
  f.items.set(merged)
  f.log.set(f.log.peek().push(Splice(0, 0, new_items.length()), max_keep~))
}

///|
fn var_parity_append(
  f : VarParityFx,
  new_items : Array[VarParityItem],
  max_keep~ : Int32 = 64,
) -> Unit {
  let merged = f.items.peek().copy()
  merged.append(new_items)
  f.items.set(merged)
  f.log.set(f.log.peek().push(Append(new_items.length()), max_keep~))
}

///|
fn var_parity_burst_prepend_gap(f : VarParityFx, count : Int32) -> Unit {
  let mut cur_items = f.items.peek().copy()
  let mut cur_log = f.log.peek()
  for k = 0; k < count; k = k + 1 {
    let next : Array[VarParityItem] = [
      { id: (900_000 + k).to_uint64() * 0x9E37_79B9UL, height: 60.0, },
    ]
    next.append(cur_items)
    cur_items = next
    cur_log = cur_log.push(Splice(0, 0, 1), max_keep=2)
  }
  f.items.set(cur_items)
  f.log.set(cur_log)
}

///|
test "var_list_parity: k=10 estimate (10pt -> 100pt) converges within 3 frames, mounts <= 12, audit 0 hard/warn" {
  let f = var_parity_fx(
    make_var_items(0, 10_000, _ => 100.0),
    initial_est_pt=10.0,
    overscan_pt=240.0,
    use_row_key=false,
  )
  let mut frames = 0
  for _ in 0..<3 {
    frames = frames + 1
    ignore(var_parity_frame(f))
    if !f.driver.ext_needs_frame() {
      break
    }
  }
  assert_true(frames <= 3)
  assert_false(f.list.is_unconverged())
  assert_false(f.driver.ext_needs_frame())
  assert_true((f.list.est_pt() - 100.0).abs() < 0.5)
  assert_true(f.list.mounted_rows() > 0 && f.list.mounted_rows() <= 12)
  let (pkt, side, _) = f.ext.last_accepted().unwrap()
  let rep = @engine.audit_scene_ext(
    f.driver.scene(),
    pkt,
    side.unwrap_or(FixedArray::make(0, b'\x00')),
    0U,
  )
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
}

///|
test "var_list_parity: prepend 50 tall rows + scroll up into unmeasured rows zero drift, and explicit scroll wins same frame" {
  let f = var_parity_fx(
    make_var_items(1, 200, i => Float::from_int(28 + i % 5 * 24)),
    initial_est_pt=40.0,
    overscan_pt=240.0,
    use_row_key=true,
  )
  ignore(var_parity_frame(f))
  f.list.scroll_to(1200.0)
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let (row_before, id_before, y_before) = var_parity_first_visible(f)
  assert_true(row_before > 0 && id_before != 0UL)

  // Prepend 50x140pt rows -> exact same item stays within 0.05pt.
  var_parity_prepend(f, make_var_items(10_000, 50, _ => 140.0))
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let expected_row = row_before + 50
  assert_eq(f.items.peek()[expected_row].id, id_before)
  let y_after = f.driver
    .scene()
    .abs_rect(f.list.row_id(expected_row).unwrap())
    .unwrap().y
  assert_true((y_after - y_before).abs() <= 0.05)

  // Scroll UP into newly prepended unmeasured 140pt rows, then settle -> <= 0.05pt drift.
  for step = 0; step < 4; step = step + 1 {
    ignore(
      f.driver.push_scroll(
        100.0,
        100.0,
        0.0,
        -180.0,
        now_ns=(step + 1).to_uint64() * 16_000_000UL,
        phase=Changed,
      ),
    )
    ignore(var_parity_frame(f))
  }
  let (up_row, _, up_y) = var_parity_first_visible(f)
  assert_true(up_row >= 0 && up_row < expected_row)
  ignore(var_parity_frame(f))
  let up_y_after = f.driver
    .scene()
    .abs_rect(f.list.row_id(up_row).unwrap())
    .unwrap().y
  assert_true((up_y_after - up_y).abs() <= 0.05)

  // Explicit scroll_to(0.0) in the same frame as another 50-row prepend MUST land at 0.0.
  var_parity_prepend(f, make_var_items(20_000, 50, _ => 60.0))
  f.list.scroll_to(0.0)
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  assert_true(f.list.scroll_y().abs() <= 0.5)
}

///|
test "var_list_parity: BottomAnchor 4pt hysteresis unpins above 4pt and re-pins within 4pt" {
  let f = var_parity_fx(
    make_var_items(0, 5, _ => 60.0), // 300pt < 400pt -> pinned
    initial_est_pt=60.0,
    overscan_pt=240.0,
    anchor_mode=BottomAnchor,
    use_row_key=true,
  )
  ignore(var_parity_frame(f))
  assert_true(f.list.pinned_bottom())

  // Append 20x80pt -> stays pinned at bottom (total 1900, max_sy = 1500).
  var_parity_append(f, make_var_items(100, 20, _ => 80.0))
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  assert_true(f.list.pinned_bottom())
  let max1 = f.list.row_top(f.list.total_rows()) - 400.0
  assert_true((f.list.scroll_y() - max1).abs() <= 0.5)

  // Scroll up by 200pt (> 4pt) -> unpins; appending 5 more rows must NOT yank back to bottom.
  ignore(f.driver.push_scroll(100.0, 100.0, 0.0, -200.0, phase=Changed))
  ignore(var_parity_frame(f))
  while f.driver.ext_needs_frame() {
    ignore(var_parity_frame(f))
  }
  assert_false(f.list.pinned_bottom())
  let (unp_row, _, unp_y) = var_parity_first_visible(f)
  let (anc_row0, anc_off0) = f.list.anchor()
  assert_true(f.list.scroll_y() < max1 - 100.0)
  var_parity_append(f, make_var_items(200, 5, _ => 80.0))
  ignore(var_parity_frame(f))
  let (anc_row1, anc_off1) = f.list.anchor()
  assert_eq(anc_row1, anc_row0)
  assert_true((anc_off1 - anc_off0).abs() <= 0.05)
  assert_true(f.list.scroll_y() < max1 - 100.0)
  let unp_y_after = f.driver
    .scene()
    .abs_rect(f.list.row_id(unp_row).unwrap())
    .unwrap().y
  assert_true((unp_y_after - unp_y).abs() <= 0.05)
  assert_false(f.list.pinned_bottom())

  // Scroll back to within 2pt of bottom (<= 4pt hysteresis) -> re-pins and follows next Append.
  let max2 = f.list.row_top(f.list.total_rows()) - 400.0
  f.list.scroll_to(max2 - 2.0)
  ignore(var_parity_frame(f))
  assert_true(f.list.pinned_bottom())
  var_parity_append(f, make_var_items(250, 3, _ => 80.0))
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let max3 = f.list.row_top(f.list.total_rows()) - 400.0
  assert_true((f.list.scroll_y() - max3).abs() <= 0.5)
  assert_true(f.list.pinned_bottom())
}

///|
test "var_list_parity: sliding-window edit log gap re-anchors by row_key; keyless preserves pixel offset" {
  // 1. With row_key: 5 single prepends with max_keep=2 (missed=5 > 2) re-anchors to exact item.
  let f = var_parity_fx(
    make_var_items(0, 60, i => Float::from_int(40 + i % 4 * 20)),
    initial_est_pt=60.0,
    overscan_pt=240.0,
    use_row_key=true,
  )
  ignore(var_parity_frame(f))
  f.list.scroll_to(800.0)
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let (row0, id0, y0) = var_parity_first_visible(f)
  assert_true(row0 > 0)
  var_parity_burst_prepend_gap(f, 5)
  ignore(var_parity_frame(f))
  ignore(var_parity_frame(f))
  let row1 = row0 + 5
  assert_eq(f.items.peek()[row1].id, id0)
  let y1 = f.driver.scene().abs_rect(f.list.row_id(row1).unwrap()).unwrap().y
  assert_true((y1 - y0).abs() <= 0.5)

  // 2. Without row_key (initial_est_pt=10 vs actual 60pt): gap preserves sy=600 (never rescales to 3600).
  let fk = var_parity_fx(
    make_var_items(0, 100, _ => 60.0),
    initial_est_pt=10.0,
    overscan_pt=240.0,
    use_row_key=false,
    key=0x5033_0002UL,
  )
  ignore(var_parity_frame(fk))
  ignore(var_parity_frame(fk))
  fk.list.scroll_to(600.0)
  ignore(var_parity_frame(fk))
  ignore(var_parity_frame(fk))
  assert_true((fk.list.scroll_y() - 600.0).abs() <= 0.5)
  var_parity_burst_prepend_gap(fk, 5)
  ignore(var_parity_frame(fk))
  ignore(var_parity_frame(fk))
  assert_true((fk.list.scroll_y() - 600.0).abs() <= 0.5)
}

///|
test "var_list_parity: PageDown/PageUp follow measured geometry and reveal active row" {
  // 100pt rows in 400pt viewport -> PageDown steps by 4 rows (not fixed 10 or 20).
  let f = var_parity_fx(
    make_var_items(0, 50, _ => 100.0),
    initial_est_pt=100.0,
    overscan_pt=100.0,
    use_row_key=true,
  )
  ignore(var_parity_frame(f))
  assert_true(f.list.set_active_row(0))
  ignore(var_parity_frame(f))
  assert_eq(f.list.page_target(1), 4)
  assert_true(f.list.handle_key(@signal.KeyInput::key(@engine.vk_page_down)))
  ignore(var_parity_frame(f))
  assert_eq(f.list.active_row(), 4)
  // Row 4 is [400, 500], so revealing at bottom of 400pt viewport sets sy = 100.
  assert_true((f.list.scroll_y() - 100.0).abs() <= 0.5)

  // PageUp returns to row 0 and reveals top (sy = 0).
  assert_eq(f.list.page_target(-1), 0)
  assert_true(f.list.handle_key(@signal.KeyInput::key(@engine.vk_page_up)))
  ignore(var_parity_frame(f))
  assert_eq(f.list.active_row(), 0)
  assert_true(f.list.scroll_y().abs() <= 0.5)

  // Giant rows (> viewport_h = 400pt) still advance by at least 1 row on PageDown.
  let fg = var_parity_fx(
    make_var_items(0, 10, _ => 600.0),
    initial_est_pt=600.0,
    overscan_pt=0.0,
    use_row_key=false,
    key=0x5033_0003UL,
  )
  ignore(var_parity_frame(fg))
  assert_true(fg.list.set_active_row(0))
  assert_eq(fg.list.page_target(1), 1)
  assert_true(fg.list.handle_key(@signal.KeyInput::key(@engine.vk_page_down)))
  assert_eq(fg.list.active_row(), 1)
}

///|
test "var_list_parity: restore_anchor outranks BottomAnchor pin" {
  let f = var_parity_fx(
    [],
    initial_est_pt=60.0,
    overscan_pt=240.0,
    anchor_mode=BottomAnchor,
    use_row_key=true,
  )
  ignore(var_parity_frame(f))
  assert_true(f.list.pinned_bottom())

  // Load 100x60pt rows AND restore row 10 (+15pt) -> must land at ~615pt, NOT 5600pt bottom!
  let loaded = make_var_items(0, 100, _ => 60.0)
  f.items.set(loaded)
  f.log.set(f.log.peek().push(Reset(100)))
  f.list.restore_anchor(10, 15.0)
  let mut steps = 0
  ignore(var_parity_frame(f))
  while f.driver.ext_needs_frame() && steps < 10 {
    steps = steps + 1
    ignore(var_parity_frame(f))
  }
  assert_false(f.list.is_unconverged())
  assert_false(f.list.pinned_bottom())
  let (row, off) = f.list.anchor()
  assert_eq(row, 10)
  assert_true((off - 15.0).abs() <= 0.5)
  assert_true((f.list.scroll_y() - 615.0).abs() <= 0.5)
}

///|
test "var_list_parity: unconverged stays awake via ext_needs_frame until viewport covered, then idles" {
  // 1. Short rows after tall row 0 (100pt, then 20pt), overscan=0, initial_est=100pt.
  let f = var_parity_fx(
    make_var_items(0, 60, i => if i == 0 { 100.0 } else { 20.0 }),
    initial_est_pt=100.0,
    overscan_pt=0.0,
    use_row_key=false,
  )
  ignore(var_parity_frame(f))
  let mut ticks = 0
  while f.driver.ext_needs_frame() && ticks < 10 {
    ticks = ticks + 1
    ignore(var_parity_frame(f))
  }
  assert_false(f.list.is_unconverged())
  assert_false(f.driver.ext_needs_frame())
  let (_, e) = f.list.window()
  let last_rect = f.driver
    .scene()
    .abs_rect(f.list.row_id(e - 1).unwrap())
    .unwrap()
  assert_true(last_rect.y + last_rect.h >= 400.0)
  // Once converged, an idle frame stages nothing.
  assert_eq(var_parity_frame(f), Unchanged)

  // 2. Tall (100pt) -> short (10pt) jump to y=10_050 with overscan=0 converges and lands at 10_050.
  let fj = var_parity_fx(
    make_var_items(0, 3_000, i => if i < 100 { 100.0 } else { 10.0 }),
    initial_est_pt=100.0,
    overscan_pt=0.0,
    use_row_key=false,
    key=0x5033_0004UL,
  )
  ignore(var_parity_frame(fj))
  fj.list.scroll_to(10_050.0)
  ignore(var_parity_frame(fj))
  let mut jt = 0
  while fj.driver.ext_needs_frame() && jt < 15 {
    jt = jt + 1
    ignore(var_parity_frame(fj))
  }
  assert_false(fj.list.is_unconverged())
  assert_false(fj.driver.ext_needs_frame())
  assert_true((fj.list.scroll_y() - 10_050.0).abs() <= 0.5)
  let (js, je) = fj.list.window()
  let first_r = fj.driver.scene().abs_rect(fj.list.row_id(js).unwrap()).unwrap()
  let last_r = fj.driver
    .scene()
    .abs_rect(fj.list.row_id(je - 1).unwrap())
    .unwrap()
  assert_true(first_r.y <= 0.5)
  assert_true(last_r.y + last_r.h >= 400.0)
}
