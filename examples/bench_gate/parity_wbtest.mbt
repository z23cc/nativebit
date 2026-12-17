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
/// The TSX implementation on the deterministic shaper. It loads the bundles
/// `tsx/build.sh` writes; the CI gate runs it before these tests.
fn deterministic_tsx(
  workload : Workload,
  name : String,
  submit~ : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult = (
    _,
    _,
  ) => Accepted,
) -> (BenchFixture, TsxCounts) raise {
  tsx_fixture(
    workload,
    name,
    @engine.DeterministicMetricsShaper::new(),
    submit,
    bundle_roots=["_build/bench_tsx", "../../_build/bench_tsx"],
  )
}

///|
fn deterministic_packet_fixtures(
  workload : Workload,
  name : String,
) -> (
  BenchFixture,
  BenchFixture,
  BenchFixture,
  TsxCounts,
  Array[FixedArray[Byte]],
) raise {
  let packets : Array[FixedArray[Byte]] = [[], [], []]
  let (elm, signal) = deterministic_fixtures(
    workload,
    elm_submit=(packet, _) => {
      packets[0] = packet
      Accepted
    },
    signal_submit=(packet, _) => {
      packets[1] = packet
      Accepted
    },
  )
  let (tsx, counts) = deterministic_tsx(workload, name, submit=(packet, _) => {
    packets[2] = packet
    Accepted
  })
  (elm, signal, tsx, counts, packets)
}

///|
fn assert_packet_parity(
  packets : Array[FixedArray[Byte]],
  index : Int32,
) -> Unit raise {
  let digests = packets.map(packet => {
    packet_parity_digests(packet, editor=false).0
  })
  assert_eq(digests[1], digests[0], msg="Signal packet at input \{index}")
  assert_eq(digests[2], digests[0], msg="TSX packet at input \{index}")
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
  tsx~ : BenchFixture? = None,
) -> Int32 raise {
  let (elm, signal) = fixtures
  let input = workload.input(index)
  let now_ns = 1_000_000_000UL + index.to_uint64() * 8_333_333UL
  let msg = "at input \{index}"
  assert_true((elm.step)(input, now_ns) is Some(Accepted), msg~)
  let elm_summary = summarize_frame(elm.scene)
  assert_true(elm_summary.nodes > 0, msg~)
  assert_eq(elm_summary.visible_texts, expected_texts.length(), msg~)
  assert_eq(visible_scene_texts(elm.scene), expected_texts, msg~)
  for other in [Some(signal), tsx] {
    guard other is Some(other) else { continue }
    assert_true((other.step)(input, now_ns) is Some(Accepted), msg~)
    let summary = summarize_frame(other.scene)
    assert_eq(summary.nodes, elm_summary.nodes, msg~)
    assert_eq(summary.visible_texts, expected_texts.length(), msg~)
    assert_eq(visible_scene_texts(other.scene), expected_texts, msg~)
    assert_eq(summary.text_digest, elm_summary.text_digest, msg~)
  }
  elm_summary.nodes
}

///|
test "W2 Elm, Signal and TSX render the same virtualized rows across scroll buckets" {
  let workload : Workload = W2
  let (elm, signal, tsx, counts, packets) = deterministic_packet_fixtures(
    workload, "W2",
  )
  defer (elm.dispose)()
  defer (signal.dispose)()
  defer (tsx.dispose)()

  assert_eq(workload.warmup(), 20)
  assert_eq(workload.frames(), 240)
  // Root and list, then a row box, an inner box and text per visible or
  // prefetched row.
  let max_nodes = 2 + 3 * (35 + 2 * 8 + 4)
  for
    checkpoint in [(0, 0), (1, 9), (19, 171), (20, 200), (21, 221), (259, 5219)] {
    let (index, first_row) = checkpoint
    let texts = Array::makei(35, offset => "Row \{first_row + offset}")
    let nodes = assert_benchmark_frame(
      (elm, signal),
      workload,
      index,
      texts,
      tsx=Some(tsx),
    )
    assert_packet_parity(packets, index)
    assert_true(
      nodes <= max_nodes,
      msg="at input \{index}, expected a virtualized scene",
    )
  }
  assert_eq(counts.handler_calls, Array::make(6, 0))
  assert_eq(counts.js_entries, Array::make(6, 0L))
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
test "W8 Elm, Signal and TSX render all 1000 texts and rotate single-cell edits" {
  let workload : Workload = W8
  let (elm, signal, tsx, counts, packets) = deterministic_packet_fixtures(
    workload, "W8",
  )
  defer (elm.dispose)()
  defer (signal.dispose)()
  defer (tsx.dispose)()

  assert_eq(workload.warmup(), 60)
  assert_eq(workload.frames(), 600)
  let texts = Array::makei(1000, index => index.to_string())
  // TSX counts its writes, so every implementation takes every input.
  let checkpoints = [0, 1, 49, 50, 59, 60, 659, 999, 1000]
  for index in 0..<=1000 {
    texts[index % 1000] = (1000 + index).to_string()
    if checkpoints.contains(index) {
      let nodes = assert_benchmark_frame(
        (elm, signal),
        workload,
        index,
        texts,
        tsx=Some(tsx),
      )
      assert_packet_parity(packets, index)
      assert_eq(nodes, 1 + 20 + 1000, msg="at input \{index}")
    } else {
      let input = workload.input(index)
      for fixture in [elm, signal, tsx] {
        ignore((fixture.step)(input, 0UL))
      }
    }
  }
  assert_eq(counts.handler_calls, Array::make(1001, 1))
}

///|
test "submitted packet parity detects missing shapes, scale, extra quads and clear color" {
  let mut packet : FixedArray[Byte] = []
  let (elm, signal) = deterministic_fixtures(W3, elm_submit=(bytes, _) => {
    packet = bytes
    Accepted
  })
  defer (elm.dispose)()
  defer (signal.dispose)()
  let workload : Workload = W3
  for index in 0..<=workload.warmup() {
    ignore(
      (elm.step)(
        workload.input(index),
        1_000_000_000UL + index.to_uint64() * workload.interval(),
      ),
    )
  }
  let expected = packet_parity_digests(packet, editor=false).0
  let decoded = @engine.decode_packet(packet)
  let digest = candidate => {
    packet_parity_digests(@engine.encode_decoded(candidate), editor=false).0
  }
  let no_shapes = decoded.cmds.filter(cmd => {
    !(cmd is DrawShape(_, _, _, _, _, _, _, _))
  })
  assert_true(no_shapes.length() < decoded.cmds.length())
  assert_true(
    digest({ ..decoded, cmds: no_shapes, }) != expected,
    msg="zero DrawShape",
  )
  assert_eq(decoded.header.scale_factor, 2.0)
  assert_true(
    digest({ ..decoded, header: { ..decoded.header, scale_factor: 1.0, }, }) !=
    expected,
    msg="scale 1.0",
  )
  let black = @nb.Color::rgb(0, 0, 0)
  assert_true(decoded.header.clear_color != black)
  assert_true(
    digest({ ..decoded, header: { ..decoded.header, clear_color: black, }, }) !=
    expected,
    msg="wrong clear color",
  )

  let quads = decoded.quads.copy()
  let cmds = decoded.cmds.copy()
  cmds.push(DrawQuadRange(quads.length().reinterpret_as_uint(), 1U))
  quads.push({ ..quads[0], fill: black, })
  assert_true(digest({ ..decoded, cmds, quads, }) != expected, msg="extra quad")

  let renumbered = []
  for cmd in decoded.cmds {
    match cmd {
      PushClip(_, _, _, _, _) | PopClip => ()
      DrawShape(id, start, count, ox, oy, color, op, flags) =>
        renumbered.push(
          @engine.DecodedCmd::DrawShape(
            id + 1U,
            start,
            count,
            ox,
            oy,
            color,
            op,
            flags,
          ),
        )
      _ => renumbered.push(cmd)
    }
  }
  let normalized = {
    ..decoded,
    cmds: renumbered,
    header: { ..decoded.header, frame_id: decoded.header.frame_id + 1U, },
  }
  assert_eq(
    digest(normalized),
    expected,
    msg="ignore shape IDs, frame ID, and clips",
  )
}
