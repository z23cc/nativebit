///|
fn deterministic_fixtures(
  workload : Workload,
  elm_submit~ : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult = (
    _,
    _,
  ) => Accepted,
  signal_submit~ : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult = (
    _,
    _,
  ) => Accepted,
) -> (BenchFixture, BenchFixture) {
  (
    elm_fixture(
      workload,
      @engine.DeterministicMetricsShaper::new(),
      @engine.DeterministicIconPort::new(),
      0U,
      elm_submit,
    ),
    signal_fixture(
      workload,
      @engine.DeterministicMetricsShaper::new(),
      signal_submit,
    ),
  )
}

///|
fn collect_scene_texts(
  scene : @engine.Scene,
  id : @engine.StableId,
  viewport : @nb.Rect,
  texts : Array[String],
) -> Unit {
  if scene.text_of(id) is Some((value, _)) &&
    scene.abs_rect(id) is Some(bounds) &&
    bounds.intersect(viewport) is Some(_) {
    texts.push(value)
  }
  for child in scene.children_ids(id) {
    collect_scene_texts(scene, child, viewport, texts)
  }
}

///|
fn visible_scene_texts(scene : @engine.Scene) -> Array[String] {
  let texts = []
  let viewport = @nb.Rect::new(0.0, 0.0, viewport_w, viewport_h)
  collect_scene_texts(scene, scene.root_id(), viewport, texts)
  texts
}

///|
fn assert_benchmark_frame(
  fixtures : (BenchFixture, BenchFixture),
  workload : Workload,
  index : Int32,
  expected_texts : Array[String],
) -> Int32 raise {
  let (elm, signal) = fixtures
  let input = workload.input(index)
  let now_ns = 1_000_000_000UL + index.to_uint64() * 8_333_333UL
  let msg = "at input \{index}"
  assert_true((elm.step)(input, now_ns) is Some(Accepted), msg~)
  assert_true((signal.step)(input, now_ns) is Some(Accepted), msg~)

  let elm_summary = summarize_frame(elm.scene)
  let signal_summary = summarize_frame(signal.scene)
  assert_true(elm_summary.nodes > 0, msg~)
  assert_eq(signal_summary.nodes, elm_summary.nodes, msg~)
  assert_eq(elm_summary.visible_texts, expected_texts.length(), msg~)
  assert_eq(signal_summary.visible_texts, expected_texts.length(), msg~)
  assert_eq(visible_scene_texts(elm.scene), expected_texts, msg~)
  assert_eq(visible_scene_texts(signal.scene), expected_texts, msg~)
  assert_eq(signal_summary.text_digest, elm_summary.text_digest, msg~)
  elm_summary.nodes
}

///|
test "W2 Elm and Signal render the same virtualized rows across scroll buckets" {
  let workload : Workload = W2
  let (elm, signal) = deterministic_fixtures(workload)
  defer (elm.dispose)()
  defer (signal.dispose)()

  assert_eq(workload.warmup(), 20)
  assert_eq(workload.frames(), 240)
  // Root and list, then a row box, an inner box and text per visible or
  // prefetched row.
  let max_nodes = 2 + 3 * (35 + 2 * 8 + 4)
  for
    checkpoint in [(0, 0), (1, 9), (19, 171), (20, 200), (21, 221), (259, 5219)] {
    let (index, first_row) = checkpoint
    let texts = Array::makei(35, offset => "Row \{first_row + offset}")
    let nodes = assert_benchmark_frame((elm, signal), workload, index, texts)
    assert_true(
      nodes <= max_nodes,
      msg="at input \{index}, expected a virtualized scene",
    )
  }
}

///|
test "W2 frame parity detects a color change with identical text content" {
  let (elm, signal) = deterministic_fixtures(W2)
  defer (elm.dispose)()
  defer (signal.dispose)()

  let expected_texts = Array::makei(35, row => "Row \{row}")
  ignore(assert_benchmark_frame((elm, signal), W2, 0, expected_texts))

  let label = signal.scene.find_unique_by_key(list_label_key(10))
  guard signal.scene.text_of(label) is Some((value, style)) else {
    fail("missing Signal label for row 10")
  }
  assert_eq(value, "Row 10")
  assert_true(
    signal.scene.set_text_style(label, {
      ..style,
      color: @nb.Color::rgba(255, 0, 0, 255),
    }),
  )

  let elm_summary = summarize_frame(elm.scene)
  let signal_summary = summarize_frame(signal.scene)
  assert_eq(visible_scene_texts(signal.scene), visible_scene_texts(elm.scene))
  assert_eq(signal_summary.nodes, elm_summary.nodes)
  assert_eq(signal_summary.visible_texts, elm_summary.visible_texts)
  assert_true(signal_summary.text_digest != elm_summary.text_digest)
}

///|
test "W8 Elm and Signal render all 1000 texts and rotate single-cell edits" {
  let workload : Workload = W8
  let (elm, signal) = deterministic_fixtures(workload)
  defer (elm.dispose)()
  defer (signal.dispose)()

  assert_eq(workload.warmup(), 60)
  assert_eq(workload.frames(), 600)
  let texts = Array::makei(1000, index => index.to_string())
  for
    checkpoint in [
      (0, 0, "1000"),
      (1, 1, "1001"),
      (49, 49, "1049"),
      (50, 50, "1050"),
      (59, 59, "1059"),
      (60, 60, "1060"),
      (659, 659, "1659"),
      (999, 999, "1999"),
      (1000, 0, "2000"),
    ] {
    let (index, cell, value) = checkpoint
    texts[cell] = value
    let nodes = assert_benchmark_frame((elm, signal), workload, index, texts)
    assert_eq(nodes, 1 + 20 + 1000, msg="at input \{index}")
  }
}
