///|
fn exercise_editor_frames(
  workload : Workload,
  name : String,
  nodes : Array[Int32],
  visible : Int32,
) -> Unit raise {
  let mut elm_packet : FixedArray[Byte] = []
  let mut signal_packet : FixedArray[Byte] = []
  let mut tsx_packet : FixedArray[Byte] = []
  let (elm, signal) = deterministic_fixtures(
    workload,
    elm_submit=(packet, _) => {
      elm_packet = packet
      Accepted
    },
    signal_submit=(packet, _) => {
      signal_packet = packet
      Accepted
    },
  )
  let (tsx, counts) = deterministic_tsx(workload, name, submit=(packet, _) => {
    tsx_packet = packet
    Accepted
  })
  defer (elm.dispose)()
  defer (signal.dispose)()
  defer (tsx.dispose)()
  let (width, height) = workload.viewport()
  let mut prior_digest = ""
  let warmup = workload.warmup()
  for index in 0..<(warmup + workload.frames()) {
    let input = workload.input(index)
    let now = 1_000_000_000UL + index.to_uint64() * workload.interval()
    let elm_result = (elm.step)(input, now)
    let signal_result = (signal.step)(input, now)
    let tsx_result = (tsx.step)(input, now)
    if index >= warmup {
      let msg = "at sampled frame \{index - warmup}"
      assert_true(elm_result is Some(Accepted), msg~)
      let a = summarize_frame(elm.scene, width~, height~)
      assert_true(nodes.contains(a.nodes), msg~)
      assert_eq(a.visible_texts, visible, msg~)
      assert_true(!@engine.decode_packet(elm_packet).quads.is_empty(), msg~)
      let packet_parity = packet_parity_digests(elm_packet, editor=true)
      for
        other in [
          (signal, signal_result, signal_packet),
          (tsx, tsx_result, tsx_packet),
        ] {
        let (fixture, result, packet) = other
        assert_true(result is Some(Accepted), msg~)
        let b = summarize_frame(fixture.scene, width~, height~)
        assert_eq(b.nodes, a.nodes, msg~)
        assert_eq(b.visible_texts, visible, msg~)
        assert_eq(b.text_digest, a.text_digest, msg~)
        assert_eq(
          packet_parity_digests(packet, editor=true),
          packet_parity,
          msg~,
        )
      }
      assert_true(a.text_digest != prior_digest, msg~)
      prior_digest = a.text_digest
    }
  }
  assert_true(counts.handler_calls.iter().all(calls => calls == 0))
  assert_eq(
    counts.js_entries[warmup:].to_owned(),
    Array::make(workload.frames(), 0L),
  )
  if workload is W6 {
    let (a, b, c) = (
      (elm.ime)().unwrap(),
      (signal.ime)().unwrap(),
      (tsx.ime)().unwrap(),
    )
    assert_eq([a.discard, b.discard, c.discard], [0, 0, 0])
    assert_true(a.preserved && b.preserved && c.preserved)
    assert_eq(b.dispatches, Some(0))
    assert_eq(c.dispatches, Some(0))
  }
}

///|
test "W3 120 stream bursts and simultaneous typing produce matching frames" {
  exercise_editor_frames(W3, "W3", [13], 10)
}

///|
test "W5 after 15 warmup keys the 60 typed frames match" {
  exercise_editor_frames(W5, "W5", [3], 1)
}

///|
test "W6 60 scroll frames match without losing composition or dispatching a key action" {
  exercise_editor_frames(W6, "W6", [145, 157], 32)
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
  let field = signal.scene.find_unique_by_key(editor_text_key)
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

///|
test "W6 parity rejects a frame with the caret and marked underline removed" {
  let mut elm_packet : FixedArray[Byte] = []
  let mut signal_packet : FixedArray[Byte] = []
  let (elm, signal) = deterministic_fixtures(
    W6,
    elm_submit=(packet, _) => {
      elm_packet = packet
      Accepted
    },
    signal_submit=(packet, _) => {
      signal_packet = packet
      Accepted
    },
  )
  defer (elm.dispose)()
  defer (signal.dispose)()
  let w6 = Workload::W6
  for index in 0..<=w6.warmup() {
    let t = 1_000_000_000UL + index.to_uint64() * w6.interval()
    let input = w6.input(index)
    ignore((elm.step)(input, t))
    ignore((signal.step)(input, t))
  }
  let (width, height) = w6.viewport()
  let before = summarize_frame(signal.scene, width~, height~)
  let with_overlay = @shared.editor_overlay_digest(elm_packet)
  assert_eq(@shared.editor_overlay_digest(signal_packet), with_overlay)
  assert_eq(@engine.decode_packet(signal_packet).quads.length(), 2)

  signal.scene.clear_all_text_overlays()
  let after = summarize_frame(signal.scene, width~, height~)
  let packet = signal.scene.encode(width, height, scale, clear_color)
  assert_eq(after.nodes, before.nodes)
  assert_eq(after.text_digest, before.text_digest)
  assert_eq(@engine.decode_packet(packet).quads, [])
  assert_true(@shared.editor_overlay_digest(packet) != with_overlay)
}
