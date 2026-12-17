///|
fn deterministic_fixtures(workload : Workload) -> (BenchFixture, BenchFixture) {
  let submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult = (
    _,
    _,
  ) => Accepted
  (
    elm_fixture(
      workload,
      @engine.DeterministicMetricsShaper::new(),
      @engine.DeterministicIconPort::new(),
      0U,
      submit,
    ),
    signal_fixture(workload, @engine.DeterministicMetricsShaper::new(), submit),
  )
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
  let text = StringBuilder()
  for value in expected_texts {
    text.write_string("\{value.length()}:\{value}")
  }
  let expected_digest = @element.hash_key_str(text.to_string()).to_string(
    radix=16,
  )

  assert_true(elm_summary.nodes > 0, msg~)
  assert_eq(signal_summary.nodes, elm_summary.nodes, msg~)
  assert_eq(elm_summary.visible_texts, expected_texts.length(), msg~)
  assert_eq(signal_summary.visible_texts, expected_texts.length(), msg~)
  assert_eq(elm_summary.text_digest, expected_digest, msg~)
  assert_eq(signal_summary.text_digest, expected_digest, msg~)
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
  // Root and list, then a box and text per visible or prefetched row.
  let max_nodes = 2 + 2 * (35 + 2 * 8 + 4)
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
