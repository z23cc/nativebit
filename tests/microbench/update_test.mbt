///|
const Nodes = 1000

///|
fn report(name : String, durations : Array[Double]) -> Unit raise {
  assert_eq(durations.length(), Samples)
  durations.sort()
  let at = p => durations[Samples * p / 100]
  println("\{name} us n=\{Samples} p50=\{at(50)} p95=\{at(95)} p99=\{at(99)}")
}

///|
/// A3 measures frame work after the write. The separate propagation series
/// includes the write. W8's rotating write-to-submit window is a different test.
test "A3 single-point update on 1000 text nodes" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(graph)
  let scope = driver.root_scope()
  let root = driver
    .mount_root(1UL, layout={
      ..@engine.LayoutStyle::default().with_w(Pt(900.0)).with_h(Pt(600.0)),
      direction: Column,
      overflow: Clip,
    })
    .unwrap()
  let mounted = driver.scene().live_node_count()
  let cells = Array(capacity=Nodes)
  for i in 0..<Nodes {
    let cell = scope.signal(i)
    cells.push(cell)
    let node = @signal.NodeHandle::text(
      scope,
      driver.scene(),
      (i + 2).to_uint64(),
      "cell \{i}",
      layout=@engine.LayoutStyle::default().with_h(Pt(12.0)),
    )
    node.bind_text(() => "cell \{cell.get()}")
    assert_true(root.append(node))
  }
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let frames = []
  for i in 0..<(Warmup + Samples) {
    cells[0].set(1_000_000 + i)
    let start = @bench.monotonic_clock_start()
    let result = driver.frame(shaper)
    let dt = @bench.monotonic_clock_end(start)
    assert_true(result is Staged(Accepted))
    assert_eq(driver.effect_runs_in_frame(), 1)
    if i >= Warmup {
      frames.push(dt)
    }
  }
  assert_eq(driver.scene().live_node_count(), mounted + Nodes)
  let propagation = []
  for i in 0..<(Warmup + Samples) {
    let start = @bench.monotonic_clock_start()
    cells[0].set(2_000_000 + i)
    let ran = graph.flush()
    let dt = @bench.monotonic_clock_end(start)
    assert_eq(ran, 1)
    if i >= Warmup {
      propagation.push(dt)
    }
  }
  scope.dispose()
  report("Signal", frames)
  report("Propagation", propagation)
}

///|
test "one visible cell changes without full layout, focus walk or hit rebuild" {
  for extended in [false, true] {
    let (d, value, cell, frame, ext) = visible_cell_fixture(extended)
    let scene = d.scene()
    assert_true(scene.has_layer_stack())
    let (w, h) = d.viewport()
    let rect = scene.presented_rect(cell.id()).unwrap()
    assert_true(rect.intersect(@nb.Rect::new(0, 0, w, h)) is Some(_))
    let layouts = scene.layout_count()
    let work = scene.tree_work()
    let builds = scene.accepted_hits_rebuilds()
    let before = d.accepted_frames()
    for i in 1..<=3 {
      value.set(i)
      assert_true(frame() is Staged(Accepted))
      assert_eq(d.accepted_frames(), before + i)
      assert_eq(scene.text_of(cell.id()).unwrap().0, "v \{i}")
      assert_eq(scene.presented_rect(cell.id()), Some(rect))
      assert_eq(scene.layout_count(), layouts)
      assert_eq(scene.tree_work(), work)
      assert_eq(scene.accepted_hits_rebuilds(), builds)
      if ext is Some(hook) {
        assert_eq(hook.accepted_frames(), before + i)
      }
    }
    d.root_scope().dispose()
  }
}
