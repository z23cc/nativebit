///|
fn bench_rows(start : Int32) -> @engine.FrameArena {
  let arena = @engine.FrameArena::new()
  let layout = @engine.LayoutStyle::default()
  let paint = @engine.PaintStyle::{
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(32, 64, 128),
    opacity: 0.75,
  }
  let root = arena.push_box(-1, 1UL, layout, None, -1, -1)
  arena.set_root(root)
  for i in 0..<128 {
    let row = arena.push_box(
      root,
      (start + i).to_uint64(),
      layout,
      Some(paint),
      0,
      i,
    )
    let _ = arena.push_box(row, 0UL, layout, None, -1, -1)
  }
  arena
}

///|
test "reconcile 128 stable rows" (b : @bench.T) {
  let scene = @engine.Scene::new()
  let rows = bench_rows(1)
  scene.reconcile(rows)
  b.bench(fn() { scene.reconcile(rows) })
}

///|
test "reconcile 128 rows shifting by one" (b : @bench.T) {
  let scene = @engine.Scene::new()
  let rows = [bench_rows(1), bench_rows(2)]
  scene.reconcile(rows[0])
  let mut index = 0
  b.bench(fn() {
    index = 1 - index
    scene.reconcile(rows[index])
  })
}

///|
test "encode 128 visible rows" (b : @bench.T) {
  let scene = @engine.Scene::new()
  scene.reconcile(bench_rows(1))
  for i, id in scene.children_ids(scene.root_id()) {
    scene.set_layout_rect(id, {
      ..@engine.LayoutRect::zero(),
      y: Float::from_int(i * 12),
      w: 640.0,
      h: 12.0,
    })
  }
  let clear = @nb.Color::transparent()
  let packet = scene.encode(640.0, 1536.0, 2.0, clear)
  assert_eq(@engine.decode_packet(packet).header.quad_count, 128U)
  b.bench(fn() { b.keep(try! scene.encode(640.0, 1536.0, 2.0, clear)) })
}

///|
test "reconcile and layout 128 rows shifting by one" (b : @bench.T) {
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let rows = [bench_rows(1), bench_rows(2)]
  scene.reconcile(rows[0])
  scene.layout(640.0, 1536.0, shaper)
  let mut index = 0
  b.bench(fn() {
    index = 1 - index
    scene.reconcile(rows[index])
    scene.layout(640.0, 1536.0, shaper)
  })
}
