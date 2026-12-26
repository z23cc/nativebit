///|
/// 100 columns of 20 rows with four fixed-size text nodes per row.
/// Update one visible cell in the first column and include the write in the timing.
fn visible_cell_fixture(
  extended : Bool,
) -> (
  @signal.SceneDriver,
  @signal.Signal[Int32],
  @signal.NodeHandle,
  () -> @signal.FrameOutcome,
  @signal.WorkbenchExt?,
) {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let layout = {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
  }
  let root = d.mount_root(1UL, layout~).unwrap()
  let sc = d.root_scope()
  let n = sc.signal(0)
  let mut cell = None
  for i in 0..<100 {
    let col = @signal.NodeHandle::box(sc, d.scene(), 0UL, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
      flex_shrink: 0.0,
    })
    root.append(col) |> ignore
    for j in 0..<20 {
      let row = @signal.NodeHandle::box(sc, d.scene(), 0UL, layout={
        ..@engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(20.0)),
        direction: Row,
        flex_shrink: 0.0,
      })
      col.append(row) |> ignore
      for k in 0..<4 {
        let t = @signal.NodeHandle::text(
          sc,
          d.scene(),
          0UL,
          "cell",
          layout=@engine.LayoutStyle::default()
            .with_w(Pt(80.0))
            .with_h(Pt(18.0)),
        )
        row.append(t) |> ignore
        if i == 0 && j == 10 && k == 2 {
          cell = Some(t)
          t.bind_text(() => "v \{n.get()}")
        }
      }
    }
  }
  let sh = @engine.DeterministicMetricsShaper::new()
  let ext = if extended {
    let ext = @signal.WorkbenchExt::new(d)
    try! assert_true(ext.install())
    Some(ext)
  } else {
    None
  }
  let frame = () => if extended { d.frame_ext(sh) } else { d.frame(sh) }
  for _ in 0..<3 {
    frame() |> ignore
  }
  (d, n, cell.unwrap(), frame, ext)
}

///|
fn root_frame_bench(b : @bench.T, extended : Bool) -> Unit {
  let (d, n, _, frame, ext) = visible_cell_fixture(extended)
  let before = d.accepted_frames()
  let mut updates = 0
  b.bench(fn() {
    n.update(v => v + 1)
    frame() |> ignore
    updates += 1
  })
  try! assert_true(updates > 0)
  try! assert_eq(d.accepted_frames() - before, updates)
  if ext is Some(hook) {
    try! assert_eq(hook.accepted_frames(), d.accepted_frames())
  }
  d.root_scope().dispose()
}

///|
test "visible text update" (b : @bench.T) {
  root_frame_bench(b, false)
}

///|
test "visible text update with WorkbenchExt" (b : @bench.T) {
  root_frame_bench(b, true)
}
