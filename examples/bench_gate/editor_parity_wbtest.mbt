///|
fn exercise_editor_frames(
  workload : Workload,
  nodes : Array[Int32],
  visible : Int32,
) -> Unit raise {
  let (elm, signal) = deterministic_fixtures(workload)
  defer (elm.dispose)()
  defer (signal.dispose)()
  let (width, height) = workload.viewport()
  let mut prior_digest = ""
  let warmup = workload.warmup()
  for index in 0..<(warmup + workload.frames()) {
    let input = workload.input(index)
    let now = 1_000_000_000UL + index.to_uint64() * workload.interval()
    let elm_result = (elm.step)(input, now)
    let signal_result = (signal.step)(input, now)
    if index >= warmup {
      let msg = "at sampled frame \{index - warmup}"
      assert_true(elm_result is Some(Accepted), msg~)
      assert_true(signal_result is Some(Accepted), msg~)
      let a = summarize_frame(elm.scene, width~, height~)
      let b = summarize_frame(signal.scene, width~, height~)
      assert_true(nodes.contains(a.nodes), msg~)
      assert_eq(b.nodes, a.nodes, msg~)
      assert_eq(a.visible_texts, visible, msg~)
      assert_eq(b.visible_texts, visible, msg~)
      assert_eq(b.text_digest, a.text_digest, msg~)
      assert_true(a.text_digest != prior_digest, msg~)
      prior_digest = a.text_digest
    }
  }
  if workload is W6 {
    let a = (elm.ime)().unwrap()
    let b = (signal.ime)().unwrap()
    assert_eq(a.discard, 0)
    assert_eq(b.discard, 0)
    assert_true(a.preserved && b.preserved)
    assert_eq(b.dispatches, Some(0))
  }
}

///|
test "W3 120 stream bursts and simultaneous typing produce matching frames" {
  exercise_editor_frames(W3, [13], 10)
}

///|
test "W5 after 15 warmup keys the 60 typed frames match" {
  exercise_editor_frames(W5, [3], 1)
}

///|
test "W6 60 scroll frames match without losing composition or dispatching a key action" {
  exercise_editor_frames(W6, [145, 157], 32)
}

///|
fn check_editor_parity_counterexample(workload : Workload) -> Unit raise {
  let (elm, signal) = deterministic_fixtures(workload)
  defer (elm.dispose)()
  defer (signal.dispose)()
  for index in 0..<=workload.warmup() {
    let t = 1_000_000_000UL + index.to_uint64() * workload.interval()
    ignore((elm.step)(workload.input(index), t))
    ignore((signal.step)(workload.input(index), t))
  }
  let (width, height) = workload.viewport()
  let expected = summarize_frame(elm.scene, width~, height~)
  assert_eq(
    summarize_frame(signal.scene, width~, height~).text_digest,
    expected.text_digest,
  )
  let field = signal.scene.text_slot_of(
    signal.scene.find_unique_by_key(field_key),
  )
  let (text, style) = signal.scene.text_of(field).unwrap()
  assert_true(
    signal.scene.set_text_style(field, {
      ..style,
      color: @nb.Color::rgb(255, 0, 0),
    }),
  )
  let actual = summarize_frame(signal.scene, width~, height~)
  assert_eq(signal.scene.text_of(field).unwrap().0, text)
  assert_eq(actual.nodes, expected.nodes)
  assert_eq(actual.visible_texts, expected.visible_texts)
  assert_true(actual.text_digest != expected.text_digest)
}

///|
test "W3 rejects otherwise identical frames after a Signal field color change" {
  check_editor_parity_counterexample(W3)
}

///|
test "W5 rejects otherwise identical frames after a Signal field color change" {
  check_editor_parity_counterexample(W5)
}

///|
test "W6 rejects otherwise identical frames after a Signal field color change" {
  check_editor_parity_counterexample(W6)
}
