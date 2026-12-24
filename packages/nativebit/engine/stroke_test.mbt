///|
/// An edge from the left to the right, and the arrow head it runs into.
fn stroke_edge() -> Array[@engine.Stroke] {
  [
    @engine.Stroke::curve(
      10,
      20,
      50,
      20,
      50,
      80,
      90,
      80,
      width=2,
      color=fill_blue,
    ),
    @engine.Stroke::line(90, 80, 99, 80, width=8, color=fill_blue).tapered(0),
  ]
}

///|
fn stroke_scene(
  strokes : Array[@engine.Stroke],
) -> (@engine.Scene, @engine.StableId) {
  let (scene, root, _) = direct_ext_scene()
  let node = scene.create_box(
    5UL,
    @engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(100)),
  )
  assert_true(scene.replace_children(root, [node])) catch {
    _ => ()
  }
  scene.set_strokes(node, strokes) |> ignore
  (scene, node)
}

///|
fn stroke_entries(
  frame : (FixedArray[Byte], FixedArray[Byte], UInt32),
) -> Array[(@engine.StrokePlace, @engine.StrokeRun)] raise {
  let (_, side) = @engine.decode_sidecar_ext(
    frame.0,
    frame.1,
    @engine.host_cap_all,
  )
  side.unwrap().entries.filter_map(e => {
    match e {
      Strokes(_, place, run) => Some((place, run))
      _ => None
    }
  })
}

///|
test "strokes reach the packet as they are, and a zoom changes the entry alone" {
  let edge = stroke_edge()
  let (scene, node) = stroke_scene(edge)
  let one = fill_frame(scene)
  assert_eq(one.2 & @engine.host_cap_strokes, @engine.host_cap_strokes)
  assert_eq(one.1.length(), 32 + 48 + 2 * 64)
  // Slots of eight bytes in the header, two records.
  assert_eq(one.1[28].to_int(), 16)
  guard stroke_entries(one) is [(place, run)] else { fail("one entry") }
  assert_eq(place, { x: 0, y: 0, sx: 1, sy: 1, opacity_u16: 65535U, })
  assert_eq(run.strokes(), edge)
  let table = one.1[80:].to_owned()
  scene.set_node_zoom(node, 2.5, 7.0, -3.0) |> ignore
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let two = fill_frame(scene, scale=2)
  guard stroke_entries(two) is [(place, _)] else { fail("one entry") }
  assert_eq(place, { x: 14, y: -6, sx: 5, sy: 5, opacity_u16: 65535U, })
  assert_eq(two.1[80:].to_owned(), table)
}

///|
test "strokes that go on from one another are joined, others are not" {
  let a = @engine.Stroke::line(0, 10, 10, 10, width=2, color=fill_blue)
  let b = @engine.Stroke::line(10, 10, 10, 20, width=2, color=fill_blue)
  let c = @engine.Stroke::line(10, 20, 10, 30, width=3, color=fill_blue)
  let (scene, _) = stroke_scene([a, b, c])
  let (_, bytes, _) = fill_frame(scene)
  let ends = (i : Int32) => bytes[80 + 64 * i + 56].to_int()
  assert_eq([ends(0), ends(1), ends(2)], [2, 1, 0])
  // Round ends lie over each other instead.
  let (scene, _) = stroke_scene([a.round_ends(), b.round_ends(), b])
  let (base, bytes, caps) = fill_frame(scene)
  let ends = (i : Int32) => bytes[80 + 64 * i + 56].to_int()
  assert_eq([ends(0), ends(1), ends(2)], [4, 4, 0])
  guard stroke_entries((base, bytes, caps)) is [(_, run)] else { fail("entry") }
  assert_eq(run.strokes().map(s => s.round), [true, true, false])
  // Only a solid line of one width has them.
  assert_false(a.tapered(0).round_ends().round)
  assert_false(a.dashed(2, 2).round_ends().round)
  assert_false(a.round_ends().tapered(0).round)
  assert_false(a.round_ends().dashed(2, 2).round)
}

///|
/// What every decoder refuses, as `(word, bits)` of the packet below: the same list is in
/// `test_web_js_unit.mjs` and `test_win_render_dwrite.cpp`.
let bad_strokes : Array[(Int32, UInt32)] = [
  // The entry: count, first slot, place, opacity, spare words.
  (10, 0U),
  (10, 1U),
  (10, 3U),
  (10, 65537U),
  (10, 0xFFFFFFFFU),
  (11, 1U),
  (12, 0x7FC00000U),
  (13, 0x7F800000U),
  (14, 0U),
  (15, 0xBF800000U),
  (14, 0x7F800000U),
  (16, 65536U),
  (17, 1U),
  (18, 1U),
  (19, 1U),
  // The first record: points, widths, dashes, joins, the spare word.
  (20, 0x7FC00000U),
  (27, 0xFF800000U),
  (23, 0x501502F9U), // 1e10
  (28, 0xBF800000U),
  (29, 0x7F800000U),
  (30, 0xBF800000U),
  (30, 0U),
  (31, 0xBF800000U),
  (31, 0U),
  (32, 0xBF800000U),
  (32, 0x41200000U), // a phase of 10 in a pattern of 7
  (32, 0x7FC00000U),
  (29, 0x40800000U), // a dashed taper
  (34, 4U), // round ends with dashes, with a taper, and joined
  (50, 4U),
  (34, 5U),
  (35, 1U),
]

///|
test "a decoder refuses every broken stroke for good" {
  let edge = stroke_edge()
  edge[0] = edge[0].dashed(4, 3, phase=1)
  let (scene, _) = stroke_scene(edge)
  let (base, bytes, _) = fill_frame(scene)
  let answer = (side : FixedArray[Byte], caps : UInt32) => {
    try @engine.decode_sidecar_ext(base, side, caps) catch {
      e => Some(e)
    } noraise {
      _ => None
    }
  }
  let all = @engine.host_cap_all
  assert_true(answer(bytes, all) is None)
  for bad in bad_strokes {
    let side = bytes.copy()
    side.unsafe_write_uint32_le(bad.0 * 4, bad.1)
    let got = answer(side, all)
    guard got is Some(InvalidStrokes(0) | InvalidFill(1) as e) else {
      fail("word \{bad.0} = \{bad.1} was taken")
    }
    assert_eq(e.to_submit_result(), UnsupportedFeature)
  }
  // A table that does not match its count.
  let short = bytes.copy()
  short.unsafe_write_uint32_le(28, 15U)
  assert_true(answer(short, all) is Some(InvalidLength(_, _)))
  let spare = FixedArray::make(bytes.length() + 8, b'\x00')
  bytes.blit_to(spare, len=bytes.length())
  spare.unsafe_write_uint32_le(28, 17U)
  spare.unsafe_write_uint32_le(24, spare.length().reinterpret_as_uint())
  assert_true(answer(spare, all) is Some(InvalidFill(1)))
  // An older host.
  assert_true(answer(bytes, 15U) is Some(UnsupportedCaps(256U, 15U)))
}

///|
test "a stroke no packet can carry is left out" {
  let nan = 0.0 / 0.0
  let good = @engine.Stroke::line(0, 10, 9, 10, width=2, color=fill_blue)
  let line = (x : Double, w : Double) => {
    @engine.Stroke::line(0, 10, x, 10, width=w, color=fill_blue)
  }
  let (scene, node) = stroke_scene([
    line(nan, 1),
    line(1.0 / 0.0, 1),
    line(1.0e12, 1),
    line(10, -1),
    line(10, nan),
    good,
    good.dashed(1.0e-60, 1.0e-60),
    @engine.Stroke::line(0, 0, 9, 9, width=1, color=@nb.Color::transparent()),
  ])
  guard stroke_entries(fill_frame(scene)) is [(_, run)] else { fail("entry") }
  // Lengths too small for the packet are no dashes.
  assert_eq(run.strokes(), [good, good])
  assert_true(scene.set_strokes(node, [line(nan, 1)]))
  assert_eq(scene.stroke_node_count(), 0)
}

///|
test "strokes outside the clip send nothing, and may rise above their node" {
  let up = @engine.Stroke::line(0, -150, 100, -150, width=2, color=fill_blue)
  let (scene, root, _) = direct_ext_scene()
  let rows = Array::makei(5, i => {
    scene.create_box((50 + i).to_uint64(), {
      ..@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(100)),
      flex_shrink: 0,
    })
  })
  assert_true(scene.replace_children(root, rows))
  assert_true(scene.set_strokes(rows[4], [up]))
  // The last row begins at 400 of 200 visible points: its strokes are at 250.
  assert_eq(fill_frame(scene).1.length(), 0)
  assert_true(
    scene.set_strokes(rows[4], [
      @engine.Stroke::line(0, -350, 100, -350, width=2, color=fill_blue),
    ]),
  )
  assert_eq(stroke_entries(fill_frame(scene)).length(), 1)
}

///|
test "the same strokes ask for no frame, and they go with their node" {
  let (scene, node) = stroke_scene(stroke_edge())
  fill_frame(scene) |> ignore
  scene.clear_dirty(@engine.dirty_paint)
  assert_false(scene.set_strokes(node, stroke_edge()))
  assert_eq(scene.dirty_flags() & @engine.dirty_paint, 0U)
  assert_true(scene.set_strokes(node, stroke_edge()[:1]))
  assert_true((scene.dirty_flags() & @engine.dirty_paint) != 0U)
  assert_true(scene.set_strokes(node, []))
  assert_false(scene.set_strokes(node, []))
  assert_false(scene.needs_ext_encode())
  assert_true(scene.set_strokes(node, stroke_edge()))
  assert_true(scene.remove_subtree(node))
  assert_false(scene.set_strokes(node, stroke_edge()))
  assert_eq(fill_frame(scene).1.length(), 0)
  assert_eq(scene.stroke_node_count(), 0)
}

///|
test "a host without strokes gets boxes along every line" {
  let quads = (strokes : Array[@engine.Stroke]) => {
    let (scene, _) = stroke_scene(strokes)
    let (base, side, caps) = fill_frame(scene, caps=15U)
    assert_eq((side.length(), caps), (0, 0U))
    @engine.decode_packet(base).quads.filter(q => q.fill == fill_blue)
  }
  let flat = @engine.Stroke::line(10, 20, 90, 20, width=2, color=fill_blue)
  guard quads([flat]) is [q] else { fail("one box for a straight line") }
  assert_eq((q.x, q.y, q.w, q.h), (10, 19, 80, 2))
  guard quads([flat.round_ends()]) is [q] else {
    fail("one box for a straight line")
  }
  assert_eq((q.x, q.y, q.w, q.h, q.r_tl), (9, 19, 82, 2, 1))
  let thin = @engine.Stroke::line(30, 90, 30, 10, width=0.25, color=fill_blue)
  guard quads([thin]) is [q] else { fail("one box for a straight line") }
  assert_eq((q.x, q.y, q.w, q.h), (29.5, 10, 1, 80))
  // Along a curve no two dots are farther apart than they are wide.
  let edge = stroke_edge()[0]
  let dots = quads([edge])
  assert_true(dots.length() > 90 && dots.length() < 120)
  for i in 1..<dots.length() {
    let dx = (dots[i].x - dots[i - 1].x).to_double()
    let dy = (dots[i].y - dots[i - 1].y).to_double()
    assert_true(@math.hypot(dx, dy) < 2.0)
  }
  for q in dots {
    let x = (q.x + q.w * 0.5).to_double()
    let y = (q.y + q.h * 0.5).to_double()
    assert_true(edge.distance(x, y) < 0.01)
  }
  // The gaps stay free: 2 of 6 points are drawn.
  let dashed = quads([flat.dashed(2, 4)])
  assert_true(dashed.length() * 5 < dots.length() * 2)
  assert_true(dashed.all(q => (q.x + q.w * 0.5 - 10.0) % 6.0 <= 2.01))
  // Never more than so many, however long the lines are.
  let many = quads(
    Array::makei(200, i => {
      let y = i.to_double() * 0.5
      @engine.Stroke::line(0, y, 100, y + 40.0, width=1, color=fill_blue)
    }),
  )
  assert_true(many.length() > 2000 && many.length() <= 4096)
  let slope = @engine.Stroke::line(10, 10, 90, 90, width=8, color=fill_blue)
  let many = quads(Array::make(8000, slope))
  assert_true(many.length() > 2000 && many.length() <= 4096)
  // A long line costs no more than what is in view.
  let long = @engine.Stroke::line(
    -1000000,
    10,
    1000000,
    30,
    width=2,
    color=fill_blue,
  )
  let long = quads([long])
  assert_true(long.length() > 90 && long.length() < 500)
}

///|
test "without strokes a host paints the same order, closed curves and every dash" {
  let red = @nb.Color::rgb(255, 0, 0)
  let quads = (strokes : Array[@engine.Stroke]) => {
    let (scene, _) = stroke_scene(strokes)
    @engine.decode_packet(fill_frame(scene, caps=15U).0).quads.filter(q => {
      q.fill == fill_blue || q.fill == red
    })
  }
  let line = @engine.Stroke::line(10, 50, 90, 50, width=10, color=red)
  let slope = @engine.Stroke::line(10, 10, 90, 90, width=8, color=fill_blue)
  assert_eq(quads([slope, line]).last().unwrap().fill, red)
  assert_eq(quads([line, slope]).last().unwrap().fill, fill_blue)
  let curve = (x1 : Double, y1 : Double, x2 : Double, y2 : Double) => {
    @engine.Stroke::curve(
      50,
      60,
      x1,
      y1,
      x2,
      y2,
      50,
      60,
      width=4,
      color=fill_blue,
    )
  }
  assert_true(quads([curve(0, 0, 100, 0)]).length() > 30)
  // Out along an axis and back is no box from end to end.
  assert_true(quads([curve(0, 60, 0, 60)]).length() > 10)
  // One box for each dash along an axis: from 1 before the start every 4 points.
  let dashes = quads([
    @engine.Stroke::line(10, 10, 90, 10, width=8, color=fill_blue).dashed(
      2,
      2,
      phase=3,
    ),
  ])
  assert_eq(dashes.length(), 20)
  assert_eq((dashes[0].x, dashes[0].w, dashes[0].h), (11, 2, 8))
  // One dot at least for each on a slope.
  assert_eq(
    quads([slope.dashed(2, 6)]).length(),
    (slope.length() / 8).ceil().to_int(),
  )
}

///|
test "a frame holds so many strokes, draws the first ones and says so" {
  let line = (y : Double) => {
    @engine.Stroke::line(0, y, 90, y, width=2, color=fill_blue)
  }
  let most = @engine.max_frame_strokes
  let list = Array::make(most + 5, line(50))
  list[0] = line(10)
  list[most - 1] = line(20)
  list[most] = line(80)
  let (scene, root, _) = direct_ext_scene()
  let size = @engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(90))
  let first = scene.create_box(5UL, { ..size, flex_shrink: 0, })
  let second = scene.create_box(6UL, { ..size, flex_shrink: 0, })
  assert_true(scene.replace_children(root, [first, second]))
  assert_true(scene.set_strokes(first, list))
  assert_true(scene.set_strokes(second, [line(10)]))
  let (base, side, caps) = fill_frame(scene)
  let runs = stroke_entries((base, side, caps)).map(e => e.1.length())
  assert_eq(runs, Array::make(4, @engine.max_entry_strokes))
  scene.on_submit_result_presented(Accepted, 200, 200)
  let at = (node : @engine.StableId, y : Float) => {
    let r = scene.accepted_node(node).unwrap().window_rect()
    scene.stroke_at(node, r.x + 50, r.y + y, reach=2)
  }
  assert_eq(at(first, 10), Some(0))
  assert_eq(at(first, 20), Some(most - 1))
  assert_eq(at(first, 80), None)
  assert_eq(at(second, 10), None)
  let report = @engine.audit_scene_ext(scene, base, side, @engine.host_cap_all)
  assert_eq(report.packet_status, Warn)
  assert_true(report.format_summary().contains("6 strokes left out"))
  // A decoder counts all entries together. One stroke more in the last of five:
  assert_true(
    scene.set_strokes(first, list[:3 * @engine.max_entry_strokes + 1]),
  )
  assert_true(scene.set_strokes(second, list[:@engine.max_entry_strokes - 1]))
  let (base, side, _) = fill_frame(scene)
  let decode = (side : FixedArray[Byte]) => {
    try @engine.decode_sidecar_ext(base, side, @engine.host_cap_all) catch {
      e => Some(e)
    } noraise {
      _ => None
    }
  }
  assert_true(decode(side) is None)
  let n = side.length()
  let more = FixedArray::make(n + 64, b'\x00')
  side.blit_to(more, len=n)
  side.blit_to(more, len=64, src_offset=n - 64, dst_offset=n)
  let word = (at : Int32, v : Int32) => {
    more.unsafe_write_uint32_le(at, v.reinterpret_as_uint())
  }
  word(24, n + 64)
  word(28, (most + 1) * 8)
  word(32 + 4 * 48 + 8, @engine.max_entry_strokes)
  assert_true(decode(more) is Some(InvalidStrokes(4)))
}

///|
test "length, distance and hits follow the curve" {
  let near = (a : Double, b : Double, by : Double) => {
    if (a - b).abs() > by {
      fail("\{a} is not \{b}")
    }
  }
  let line = @engine.Stroke::line(0, 0, 30, 40, width=2, color=fill_blue)
  near(line.length(), 50, 1.0e-9)
  near(line.distance(15, 20), 0, 0)
  // A flat end ends there, a round one is half a circle more.
  near(line.distance(-3, -4), 5, 1.0e-6)
  near(line.round_ends().distance(-3, -4), 4, 1.0e-6)
  // A quarter circle with the usual control points: within 0.03% of the circle.
  let k = 0.5522847498 * 100.0
  let arc = @engine.Stroke::curve(
    100,
    0,
    100,
    k,
    k,
    100,
    0,
    100,
    width=0,
    color=fill_blue,
  )
  near(arc.length(), 157.0796, 0.05)
  near(arc.distance(0, 0), 100, 0.25)
  near(arc.distance(0, 0, scale=16), 100, 0.04)
  near(arc.distance(90, 90, scale=16), 27.279, 0.04)
  let head = @engine.Stroke::line(0, 0, 10, 0, width=8, color=fill_blue).tapered(
    0,
  )
  near(head.distance(0, 5), 1, 1.0e-9)
  near(head.distance(5, 1.9), 0, 0)
  near(head.distance(5, 4), 2 / 1.16.sqrt(), 1.0e-9)
  // Nothing at all without a length, and a dot with round ends.
  let none = @engine.Stroke::line(4, 4, 4, 4, width=8, color=fill_blue)
  assert_true(none.distance(4, 4) > 1.0e6)
  near(none.round_ends().distance(4, 10), 2, 1.0e-9)
  // Two branches side by side: each point of the curve is on it.
  let back = @engine.Stroke::curve(
    40,
    55,
    40,
    -245,
    50,
    -45,
    50,
    55,
    width=4,
    color=fill_blue,
  )
  for i in 0..<=640 {
    let p = back.point_at(i.to_double() / 640)
    near(back.distance(p.0, p.1), 0, 0)
  }
  // A tapered loop covers nothing far from it, although its ends are one point.
  let looped = @engine.Stroke::curve(
    48,
    50,
    18,
    14,
    78,
    14,
    48,
    50,
    width=8,
    color=fill_blue,
  ).tapered(0)
  assert_true(looped.distance(95, 71) > 40)
  let list = [line, arc, line]
  assert_eq(@engine.hit_strokes(list, 15, 20, reach=4), Some(2))
  assert_eq(@engine.hit_strokes(list, 72, 72, reach=4), Some(1))
  assert_eq(@engine.hit_strokes(list, 40, 4, reach=4), None)
  assert_eq(@engine.hit_strokes([], 0, 0, reach=4), None)
  let clear = @engine.Stroke::line(
    0,
    0,
    30,
    40,
    width=2,
    color=@nb.Color::transparent(),
  )
  assert_eq(@engine.hit_strokes([line, clear], 15, 20, reach=4), Some(0))
}

///|
test "dashes go on from one stroke of a route to the next" {
  let line = (x0 : Double, x1 : Double) => {
    @engine.Stroke::line(x0, 0, x1, 0, width=1, color=fill_blue)
  }
  let route = @engine.dash_route(
    [line(0, 25), line(25, 32), line(32, 40)],
    6,
    4,
  )
  let phases = route.map(s => (s.phase * 1000.0).round() / 1000.0)
  assert_eq(phases, [0, 5, 2])
  assert_eq(line(0, 9).dashed(6, 4, phase=-1).phase, 9)
  assert_eq(line(0, 9).dashed(0, 4), line(0, 9))
  assert_eq(line(0, 9).dashed(4, 0), line(0, 9))
  assert_eq(line(0, 9).dashed(6, 4).tapered(3).dash, 0)
  assert_eq(line(0, 9).tapered(3).dashed(6, 4).dash, 0)
}

///|
test "strokes export as paths" {
  let edge = stroke_edge()
  edge[0] = edge[0].dashed(4, 3, phase=1)
  let (scene, _) = stroke_scene(edge)
  let (base, side, _) = fill_frame(scene)
  let svg = @engine.nbfp_to_svg_ext(base, side, @engine.host_cap_all)
  assert_true(svg.contains("M10 20C50 20 50 80 90 80"))
  assert_true(svg.contains("stroke-dasharray=\"4 3\" stroke-dashoffset=\"1\""))
  assert_true(svg.contains("data-widths=\"8 0\""))
  assert_true(svg.contains(" opacity=\"1\""))
}

///|
test "more strokes than an entry has go into several" {
  let line = @engine.Stroke::line(0, 10, 10, 10, width=2, color=fill_blue)
  let n = @engine.max_entry_strokes + 3
  let (scene, _) = stroke_scene(Array::make(n, line))
  let entries = stroke_entries(fill_frame(scene))
  assert_eq(entries.map(e => e.1.length()), [@engine.max_entry_strokes, 3])
}
