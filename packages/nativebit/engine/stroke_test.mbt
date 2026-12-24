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
  assert_true(many.length() > 3000 && many.length() <= 4096 + 200)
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
  near(line.distance(-3, -4), 4, 1.0e-6)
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
  near(arc.distance(0, 0), 100, 0.03)
  near(arc.distance(90, 90), 27.279, 0.03)
  let head = @engine.Stroke::line(0, 0, 10, 0, width=8, color=fill_blue).tapered(
    0,
  )
  near(head.distance(0, 5), 1, 0.2)
  assert_true(head.distance(9, 3) > 1.5)
  let list = [line, arc, line]
  assert_eq(@engine.hit_strokes(list, 15, 20, reach=4), Some(2))
  assert_eq(@engine.hit_strokes(list, 72, 72, reach=4), Some(1))
  assert_eq(@engine.hit_strokes(list, 40, 4, reach=4), None)
  assert_eq(@engine.hit_strokes([], 0, 0, reach=4), None)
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
}

///|
test "more strokes than an entry has go into several" {
  let line = @engine.Stroke::line(0, 10, 10, 10, width=2, color=fill_blue)
  let n = @engine.max_entry_strokes + 3
  let (scene, _) = stroke_scene(Array::make(n, line))
  let entries = stroke_entries(fill_frame(scene))
  assert_eq(entries.map(e => e.1.length()), [@engine.max_entry_strokes, 3])
}
