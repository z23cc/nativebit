///|
const Nodes = 1000

///|
const Warmup = 20

///|
const Samples = 300

///|
fn report(name : String, durations : Array[Double]) -> Unit raise {
  assert_eq(durations.length(), Samples)
  durations.sort()
  let at = p => durations[Samples * p / 100]
  println("\{name} us n=\{Samples} p50=\{at(50)} p95=\{at(95)} p99=\{at(99)}")
}

///|
fn cell_key(i : Int32) -> UInt64 {
  @element.virtual_list_row_key(@element.hash_key_str("bench/cell"), i)
}

///|
fn elm_view(counter : Int32) -> @element.Element[Int32] {
  let kids = Array(capacity=Nodes)
  for i in 0..<Nodes {
    let value = if i == 0 { counter } else { i }
    kids.push(@element.text("cell \{value}").key(cell_key(i)).h_pt(12.0))
  }
  @element.div()
  .children(kids)
  .key(@element.hash_key_str("bench/root"))
  .w_pt(900.0)
  .h_pt(600.0)
  .col()
  .overflow(Clip)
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
    .mount_root(@element.hash_key_str("bench/root"), layout={
      ..@engine.LayoutStyle::default().with_w(Pt(900.0)).with_h(Pt(600.0)),
      direction: Column,
      overflow: Clip,
    })
    .unwrap()
  let cells = Array(capacity=Nodes)
  for i in 0..<Nodes {
    let cell = scope.signal(i)
    cells.push(cell)
    let node = @signal.NodeHandle::text(
      scope,
      driver.scene(),
      cell_key(i),
      "cell \{i}",
      layout=@engine.LayoutStyle::default().with_h(Pt(12.0)),
    )
    node.bind_text(() => "cell \{cell.get()}")
    assert_true(root.append(node))
  }
  assert_true(driver.frame(shaper) is Staged(_))
  let frames = []
  for i in 0..<(Warmup + Samples) {
    cells[0].set(1_000_000 + i)
    let start = @bench.monotonic_clock_start()
    let result = driver.frame(shaper)
    let dt = @bench.monotonic_clock_end(start)
    assert_true(result is Staged(_))
    assert_eq(driver.effect_runs_in_frame(), 1)
    if i >= Warmup {
      frames.push(dt)
    }
  }
  assert_eq(driver.scene().live_node_count(), Nodes + 1)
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
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let elm = []
  for i in 0..<(Warmup + Samples) {
    let counter = 1_000_000 + i
    let start = @bench.monotonic_clock_start()
    let prev_focus = scene.focused_id()
    ignore(@element.lower(elm_view(counter), arena))
    scene.reconcile(arena)
    scene.sync_cold_after_reconcile(arena, prev_focus)
    scene.layout(900.0, 600.0, shaper)
    ignore(scene.encode(900.0, 600.0, 1.0, @nb.Color::rgb(0, 0, 0)))
    scene.on_submit_result(Accepted, 900.0, 600.0)
    let dt = @bench.monotonic_clock_end(start)
    if i >= Warmup {
      elm.push(dt)
    }
  }
  assert_eq(scene.live_node_count(), Nodes + 1)
  report("Signal", frames)
  report("Propagation", propagation)
  report("Elm", elm)
}
