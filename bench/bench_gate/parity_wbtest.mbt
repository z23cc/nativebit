///|
fn deterministic_signal(
  workload : Workload,
  submit~ : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult = (
    _,
    _,
  ) => Accepted,
) -> BenchFixture {
  signal_fixture(workload, @engine.DeterministicMetricsShaper::new(), submit)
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
    bundle_roots=["_build/bench_tsx", "../_build/bench_tsx"],
  )
}

///|
fn deterministic_packet_fixtures(
  workload : Workload,
  name : String,
) -> (BenchFixture, BenchFixture, TsxCounts, Array[FixedArray[Byte]]) raise {
  let packets : Array[FixedArray[Byte]] = [[], []]
  let signal = deterministic_signal(workload, submit=(packet, _) => {
    packets[0] = packet
    Accepted
  })
  let (tsx, counts) = deterministic_tsx(workload, name, submit=(packet, _) => {
    packets[1] = packet
    Accepted
  })
  (signal, tsx, counts, packets)
}

///|
fn assert_packet_parity(
  packets : Array[FixedArray[Byte]],
  index : Int32,
) -> Unit raise {
  let digests = packets.map(packet => {
    packet_parity_digests(packet, editor=false).0
  })
  assert_eq(digests[1], digests[0], msg="TSX packet at input \{index}")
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
/// The fixture budgets include main. Only the driver's private stack is outside them.
fn application_nodes(scene : @engine.Scene) -> Int32 raise {
  assert_true(scene.has_layer_stack())
  let main = scene.layer_main_root()
  assert_true(scene.is_valid(main))
  assert_eq(scene.children_ids(scene.root_id()), [main])
  scene.live_node_count() - 1
}

///|
fn assert_benchmark_frame(
  signal : BenchFixture,
  workload : Workload,
  index : Int32,
  expected_texts : Array[String],
  tsx~ : BenchFixture? = None,
) -> Int32 raise {
  let input = workload.input(index)
  let now_ns = 1_000_000_000UL + index.to_uint64() * 8_333_333UL
  let msg = "at input \{index}"
  assert_true((signal.step)(input, now_ns) is Some(Accepted), msg~)
  let reference = summarize_frame(signal.scene)
  let nodes = application_nodes(signal.scene)
  assert_true(nodes > 0, msg~)
  assert_eq(reference.visible_texts, expected_texts.length(), msg~)
  assert_eq(visible_scene_texts(signal.scene), expected_texts, msg~)
  if tsx is Some(tsx) {
    assert_true((tsx.step)(input, now_ns) is Some(Accepted), msg~)
    let summary = summarize_frame(tsx.scene)
    assert_eq(summary.nodes, reference.nodes, msg~)
    assert_eq(application_nodes(tsx.scene), nodes, msg~)
    assert_eq(summary.visible_texts, expected_texts.length(), msg~)
    assert_eq(visible_scene_texts(tsx.scene), expected_texts, msg~)
    assert_eq(summary.text_digest, reference.text_digest, msg~)
  }
  nodes
}

///|
test "W2 Signal and TSX render the same virtualized rows across scroll buckets" {
  let workload : Workload = W2
  let (signal, tsx, counts, packets) = deterministic_packet_fixtures(
    workload, "W2",
  )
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
      signal,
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
  let signal = deterministic_signal(W2)
  defer (signal.dispose)()

  let expected_texts = Array::makei(35, row => "Row \{row}")
  ignore(assert_benchmark_frame(signal, W2, 0, expected_texts))
  let before = summarize_frame(signal.scene)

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

  let after = summarize_frame(signal.scene)
  assert_eq(visible_scene_texts(signal.scene), expected_texts)
  assert_eq(after.nodes, before.nodes)
  assert_eq(after.visible_texts, before.visible_texts)
  assert_true(after.text_digest != before.text_digest)
}

///|
test "W8 Signal and TSX render all 1000 texts and rotate single-cell edits" {
  let workload : Workload = W8
  let (signal, tsx, counts, packets) = deterministic_packet_fixtures(
    workload, "W8",
  )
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
        signal,
        workload,
        index,
        texts,
        tsx=Some(tsx),
      )
      assert_packet_parity(packets, index)
      assert_eq(nodes, 1 + 20 + 1000, msg="at input \{index}")
    } else {
      let input = workload.input(index)
      for fixture in [signal, tsx] {
        ignore((fixture.step)(input, 0UL))
      }
    }
  }
  assert_eq(counts.handler_calls, Array::make(1001, 1))
}

///|
test "submitted packet parity detects missing shapes, scale, extra quads and clear color" {
  let mut packet : FixedArray[Byte] = []
  let signal = deterministic_signal(W3, submit=(bytes, _) => {
    packet = bytes
    Accepted
  })
  defer (signal.dispose)()
  let workload : Workload = W3
  for index in 0..<=workload.warmup() {
    ignore(
      (signal.step)(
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
