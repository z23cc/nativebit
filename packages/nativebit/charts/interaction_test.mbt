///|
/// NBAX v6 stores 72-byte records followed by a shared UTF-16 string pool.
fn assert_chart_ax(
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
  value : String,
  selectable~ : Bool = true,
  focused~ : Bool = false,
) -> Unit raise {
  let bytes = driver.encode_ax_packet_v6(1U).unwrap()
  let word = (off : Int32) => {
    bytes[off].to_int() |
    (bytes[off + 1].to_int() << 8) |
    (bytes[off + 2].to_int() << 16) |
    (bytes[off + 3].to_int() << 24)
  }
  let id = node.id()
  for i in 0..<word(16) {
    let record = 32 + i * 72
    if word(record) != id.idx ||
      word(record + 4).reinterpret_as_uint() != id.gen {
      continue
    }
    // The Slider must be focusable and offer steps. Noninteractive charts are Images.
    assert_eq(word(record + 12), if selectable { 28 } else { 33 })
    let flags = word(record + 56)
    assert_eq(flags & (512 | 8192), if selectable { 512 | 8192 } else { 0 })
    assert_eq((flags & 2) != 0, focused)
    assert_eq(word(12) == i, focused)
    for (offset, expected) in [(32, "Chart: Sales"), (40, value)] {
      let start = word(20) + word(record + offset)
      assert_eq(word(record + offset + 4), expected.length())
      for j in 0..<expected.length() {
        let k = start + 2 * j
        assert_eq(
          bytes[k].to_int() | (bytes[k + 1].to_int() << 8),
          expected[j].to_int(),
        )
      }
    }
    return
  }
  fail("missing chart AX record")
}

///|
fn chart_window(
  events : Array[@charts.Selection?],
  reads : Ref[Int32],
) -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @engine.MockPixelPort,
  @signal.Signal[Bool],
) {
  let (ui, root, port) = live_window()
  let d = ui.driver
  let sc = root.scope()
  let enabled = sc.signal(true)
  let node = @charts.chart(
    ui,
    sc,
    root,
    () => {
      reads.val += 1
      @charts.heatmap(
        4,
        ["A", "B"],
        ["X", "Y"],
        i => Some((i % 2).to_double()),
        i => Some((i / 2).to_double()),
        _ => Some(0.5),
      ).describe(s => "Sales #" + s.row.to_string())
    },
    alt="Sales",
    enabled=() => enabled.get(),
    on_hover=i => events.push(i),
  )
  (d, node, port, enabled)
}

///|
fn settle(d : @signal.SceneDriver) -> Unit raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    let out = d.frame_ext(shaper, viewport_w=300, viewport_h=200)
    assert_true(out is (Staged(_) | Unchanged))
    if !d.needs_frame() && !d.ext_needs_frame() {
      return
    }
  }
  fail("chart did not settle")
}

///|
test "chart exposes the app tooltip as the Slider value while a row is selected" {
  let (d, node, _, _) = chart_window([], Ref(0))
  settle(d)
  assert_chart_ax(d, node, "")
  d.push_pointer(100, 50, Move)
  settle(d)
  assert_chart_ax(d, node, "Sales #0")
  assert_true(d.focus_id(node.id()))
  settle(d)
  d.push_key(@signal.KeyInput::key(@engine.vk_end)) |> ignore
  settle(d)
  assert_chart_ax(d, node, "Sales #3", focused=true)
  d.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
  settle(d)
  assert_chart_ax(d, node, "", focused=true)
}

///|
test "hover and keyboard change rows without redrawing, disabled charts ignore input" {
  let events = []
  let reads = Ref(0)
  let (d, node, port, enabled) = chart_window(events, reads)
  settle(d)
  let uploads = port.upload_count()
  let initial_reads = reads.val
  assert_true(uploads > 0 && initial_reads > 0)
  d.push_pointer(100, 50, Move)
  settle(d)
  d.push_pointer(105, 55, Move)
  settle(d)
  assert_eq(events, [pick(0, 0)])
  d.push_pointer(240, 135, Move)
  settle(d)
  assert_eq(events, [pick(0, 0), pick(0, 3)])
  assert_eq(port.upload_count(), uploads)
  assert_true(d.focus_id(node.id()))
  settle(d)
  for
    (key, row) in [
      (@engine.vk_home, 0),
      (@engine.vk_right, 1),
      (@engine.vk_down, 3),
      (@engine.vk_left, 2),
      (@engine.vk_up, 0),
      (@engine.vk_end, 3),
    ] {
    d.push_key(@signal.KeyInput::key(key)) |> ignore
    settle(d)
    assert_eq(events[events.length() - 1], pick(0, row))
  }
  d.push_key(@signal.KeyInput::key(@engine.vk_escape)) |> ignore
  settle(d)
  assert_eq(events, [
    pick(0, 0),
    pick(0, 3),
    pick(0, 0),
    pick(0, 1),
    pick(0, 3),
    pick(0, 2),
    pick(0, 0),
    pick(0, 3),
    None,
  ])
  assert_eq(port.upload_count(), uploads)
  assert_eq(reads.val, initial_reads)
  enabled.set(false)
  settle(d)
  let count = events.length()
  d.push_pointer(100, 50, Move)
  d.push_key(@signal.KeyInput::key(@engine.vk_end), target=node.id()) |> ignore
  settle(d)
  assert_eq(events.length(), count)
}
