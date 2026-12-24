///|
/// What a turn must not leave to the box around it, and what one frame must not leave to the next. The
/// helpers are in `turn_test.mbt`.
let quarters : Array[Float] = [0.0, 90.0, 180.0, 270.0]

///|
fn clear() -> @nb.Color {
  @nb.Color::rgb(0, 0, 0)
}

///|
test "a point on the edge of two rows is in the second one, whichever way they turn" {
  for angle in quarters {
    let scene = turn_scene([
      turn_box(-1, 400.0, 300.0),
      turn_box(0, 100.0, 100.0, top=100.0, left=100.0, xf=turned_by(angle)),
      turn_box(1, 100.0, 50.0),
      turn_box(1, 100.0, 50.0),
    ])
    turn_frame(scene) |> ignore
    let id = i => scene.find_unique_by_key(i)
    let page = scene.accepted_node(id(2UL)).unwrap()
    for
      at in (
        [(0.0, 3UL), (49.99, 3UL), (50.0, 4UL), (50.01, 4UL)] :
        Array[(Float, UInt64)]) {
      let (x, y) = page.window_point(40.0, at.0)
      let msg = "\{angle} at \{at.0}: (\{x}, \{y})"
      assert_eq(scene.hit_test_accepted_ext(x, y), id(at.1), msg~)
      // A press on the edge is one in the row, down and up.
      scene.apply_pointer_ext(9U, Down, x, y) |> ignore
      assert_true(
        scene.apply_pointer_ext(9U, Up, x, y) is ClickCompleted(at_id, _, _) &&
        at_id == id(at.1),
        msg~,
      )
    }
  }
}

///|
test "the inspector picks what a press hits on a turned box, round corners or not" {
  for radius in ([0.0, 10.0] : Array[Float]) {
    let boxes = [
      turn_box(-1, 400.0, 300.0),
      turn_box(
        0,
        200.0,
        40.0,
        top=130.0,
        left=100.0,
        clip=true,
        radius~,
        xf=turned_by(45.0),
      ),
      turn_box(1, 60.0, 60.0, top=-10.0, left=170.0, xf=turned_by(20.0)),
    ]
    let scene = turn_scene(boxes)
    let (base, sidecar, _) = turn_frame(scene)
    let snapshot = scene.capture_inspector_snapshot(base, sidecar, turn_caps)
    for iy in 0..<60 {
      for ix in 0..<80 {
        let (x, y) = (
          Float::from_int(ix * 5) + 0.3,
          Float::from_int(iy * 5) + 0.7,
        )
        assert_eq(
          snapshot.pick_node_at(x, y),
          scene.hit_test_accepted_ext(x, y),
          msg="\{radius}: (\{x}, \{y})",
        )
      }
    }
  }
}

///|
test "a turned node is no region to drag the window by, and still covers one" {
  let regions = (angle : Float, marked : UInt64) => {
    let scene = turn_scene([
      turn_box(-1, 400.0, 300.0),
      turn_box(0, 200.0, 40.0, top=130.0, left=100.0, xf=turned_by(angle)),
    ])
    turn_frame(scene) |> ignore
    let id = scene.find_unique_by_key(marked)
    scene
    .window_regions(
      @nb.Rect::new(0.0, 0.0, 400.0, 300.0),
      @nb.Rect::zero(),
      n => if n == id { Some(1) } else { None },
      _ => false,
    )
    .map(r => r.1)
  }
  assert_eq(regions(0.0, 2UL), [@nb.Rect::new(100.0, 130.0, 200.0, 40.0)])
  assert_eq(regions(45.0, 2UL), [])
  // The box in the middle of the window leaves what is beside the box around it.
  let holds = (rects : Array[@nb.Rect], x : Float, y : Float) => {
    rects
    .iter()
    .any(r => x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h)
  }
  let around = regions(45.0, 1UL)
  assert_true(holds(around, 5.0, 5.0) && !holds(around, 200.0, 150.0))
}

///|
test "what a round corner far out cuts off is not drawn, however it turns" {
  for angle in ([0.0, 1.0, 45.0, 90.0, 180.0] : Array[Float]) {
    // In the corner, half out of it, and in the middle.
    for
      at in ([(4.0, false), (30.0, true), (90.0, true)] : Array[(Float, Bool)]) {
      let scene = turn_scene([
        turn_box(-1, 400.0, 300.0),
        turn_box(0, 200.0, 200.0, top=50.0, left=100.0, clip=true, radius=100.0),
        turn_box(1, 200.0, 200.0, xf=turned_by(angle)),
        turn_box(2, 15.0, 15.0, top=at.0, left=at.0, xf=turned_by(-angle)),
      ])
      let watch = scene.watch_drawn(scene.find_unique_by_key(4UL), 0U)
      turn_frame(scene) |> ignore
      assert_eq(watch.shown(), at.1, msg="\{angle} at \{at.0}")
    }
  }
}

///|
test "a frame of the plain encoder leaves nothing of the turned one before it" {
  let boxes = [
    turn_box(-1, 400.0, 300.0),
    turn_box(0, 200.0, 40.0, top=130.0, left=100.0, xf=turned_by(90.0)),
  ]
  let flat = @nb.Rect::new(100.0, 130.0, 200.0, 40.0)
  let frame = (scene : @engine.Scene, how : Int32) => {
    scene.sync_spring_targets(0UL)
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    let base = if how == 0 {
      scene.encode_presented(400.0, 300.0, 1.0, clear())
    } else {
      scene.encode(400.0, 300.0, 1.0, clear())
    }
    if how == 2 {
      scene.on_submit_result_presented(Accepted, 400.0, 300.0)
    } else {
      scene.on_submit_result(Accepted, 400.0, 300.0)
    }
    @engine.decode_packet(base).quads[1]
  }
  for how in 0..<3 {
    for removed in [false, true] {
      let scene = turn_scene(boxes)
      let id = scene.find_unique_by_key(2UL)
      turn_frame(scene) |> ignore
      assert_eq(
        scene.accepted_node(id).unwrap().window_rect(),
        @nb.Rect::new(180.0, 50.0, 40.0, 200.0),
      )
      if removed {
        scene.set_node_transform(id, @engine.TransformStyle::default(), [])
        |> ignore
      }
      let q = frame(scene, how)
      let msg = "encoder \{how}, transform removed: \{removed}"
      assert_eq(@nb.Rect::new(q.x, q.y, q.w, q.h), flat, msg~)
      assert_eq(scene.accepted_node(id).unwrap().window_rect(), flat, msg~)
      for
        p in (
          [(110.0, 150.0, true), (200.0, 60.0, false)] :
          Array[(Float, Float, Bool)]) {
        assert_eq(scene.hit_test_accepted(p.0, p.1) == id, p.2, msg~)
        assert_eq(scene.hit_test_accepted_ext(p.0, p.1) == id, p.2, msg~)
      }
    }
  }
}

///|
test "text in a turned box of its field is found where it is drawn" {
  for angle in ([0.0, 90.0, 30.0] : Array[Float]) {
    for on_field in [false, true] {
      let scene = @engine.Scene::new()
      let edit = @engine.TextEditState::new(text="abc")
      let (_, outer, _) = build_overlay_owner(scene, edit, true, true)
      let inner = scene.find_unique_by_key(3UL)
      let field = @engine.ctrl_text_input | @engine.ctrl_focusable
      assert_true(scene.set_control_flags(outer, field))
      let turned = if on_field { outer } else { inner }
      scene.set_node_transform(turned, turned_by(angle), []) |> ignore
      scene.layout(400.0, 300.0, @engine.DeterministicMetricsShaper::new())
      turn_frame(scene) |> ignore
      let near = (x : Float, y : Float) => {
        assert_true(
          (x - 10.0).abs() < 0.01 && (y - 6.0).abs() < 0.01,
          msg="\{angle} \{on_field}: (\{x}, \{y})",
        )
      }
      let (x, y) = scene.accepted_node(inner).unwrap().window_point(10.0, 6.0)
      let at = scene.accepted_text(outer).unwrap().unmap_point(x, y)
      near(at.0, at.1)
      guard scene.apply_pointer_ext(8U, Down, x, y) is TextInputDown(id, x0, y0) else {
        fail("no press on the field")
      }
      assert_eq(id, outer)
      near(x0, y0)
      guard scene.apply_pointer_ext(8U, Move, x, y) is TextInputDrag(_, x1, y1) else {
        fail("no drag on the field")
      }
      near(x1, y1)
    }
  }
}

///|
test "an angle of many turns is the angle it is within one" {
  let turn = (angle : Float) => {
    let (base, sidecar, _) = turn_frame(
      turn_scene([
        turn_box(-1, 400.0, 300.0),
        turn_box(0, 200.0, 40.0, top=130.0, left=100.0, xf=turned_by(angle)),
      ]),
    )
    let (_, sidecar) = @engine.decode_sidecar_ext(base, sidecar, turn_caps)
    guard sidecar is Some({ entries: [Turn(_, t)], .. }) else {
      fail("\{angle} makes no turn")
    }
    (t.xy, t.xx)
  }
  for angle in ([1.0e12, -1.0e12, 1.0e20, 725.0] : Array[Float]) {
    assert_eq(
      turn(angle),
      turn(Float::from_double(angle.to_double() % 360.0)),
      msg="\{angle}",
    )
  }
  let (sin, cos) = turn(1.0e12)
  let want = (1.0e12 : Float).to_double() % 360.0 * @math.PI / 180.0
  assert_true(
    (sin.to_double() - @math.sin(want)).abs() < 1.0e-6 &&
    (cos.to_double() - @math.cos(want)).abs() < 1.0e-6,
  )
}

///|
test "a turn that would need one clip too many stays upright" {
  let build = (count : Int32, angle : Float) => {
    let boxes = [turn_box(-1, 400.0, 300.0, clip=true)]
    for i in 1..<count {
      boxes.push(
        turn_box(
          i - 1,
          200.0,
          200.0,
          clip=true,
          xf=turned_by(if i == 1 { angle } else { 0.0 }),
        ),
      )
    }
    boxes
  }
  // The turn takes a clip of its own: 63 boxes and it are the 64 there are.
  for case in [(63, true), (64, false)] {
    let (count, turns) = case
    let boxes = build(count, 15.0)
    let scene = turn_scene(boxes)
    let (base, sidecar, needs) = turn_frame(scene)
    assert_eq((needs & @engine.host_cap_turn) != 0U, turns)
    let id = scene.find_unique_by_key(count.to_uint64())
    assert_eq(
      scene.accepted_node(id).unwrap().window_rect() ==
      @nb.Rect::new(0.0, 0.0, 200.0, 200.0),
      !turns,
    )
    let warned = @engine.audit_scene_ext(scene, base, sidecar, turn_caps).issues
      .iter()
      .any(i => i.detail.has_prefix("not turned"))
    assert_eq(warned, !turns)
  }
}

///|
test "a blurred panel in a turned group is sent flat, and a packet that blurs one is refused" {
  let caps = turn_caps | @engine.host_cap_backdrop_blur
  let frame = (angle : Float) => {
    let scene = turn_scene([
      turn_box(-1, 400.0, 300.0),
      turn_box(0, 200.0, 140.0, top=10.0, left=100.0, xf=turned_by(angle)),
      turn_box(1, 100.0, 40.0, top=20.0, left=20.0),
      turn_box(0, 100.0, 40.0, top=20.0),
    ])
    let paint = (key : UInt64, paint : @engine.PaintStyle?) => {
      assert_true(scene.set_paint(scene.find_unique_by_key(key), paint))
    }
    let panel = Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(9, 90, 200),
      backdrop_blur_pt: 12.0,
    })
    paint(2UL, None)
    paint(3UL, panel)
    paint(4UL, panel)
    turn_frame(scene, caps~)
  }
  let entries = (base, sidecar) => {
    @engine.decode_sidecar_ext(base, sidecar, caps).1.unwrap().entries
  }
  let (base, sidecar, _) = frame(0.0)
  assert_true(
    entries(base, sidecar) is [BackdropBlur(_, _), BackdropBlur(_, _)],
  )
  let (base, sidecar, _) = frame(30.0)
  guard entries(base, sidecar) is [Turn(at, _), BackdropBlur(_, _)] else {
    fail("the turned panel is not flat")
  }
  // Half a turn more has the same scissor and other pixels behind the last panel.
  let key = (angle : Float) => {
    let (base, sidecar, _) = frame(angle)
    guard entries(base, sidecar) is [Turn(at, _), BackdropBlur(_, blur)] else {
      fail("no blur after the group")
    }
    (@engine.decode_packet(base).cmds[at.reinterpret_as_int()], blur.key)
  }
  let (one, two) = (key(30.0), key(210.0))
  assert_eq(one.0, two.0)
  assert_true(one.1 != two.1)
  // The blur moves from the last panel to the one in the group.
  assert_true(
    @engine.decode_packet(base).cmds[at.reinterpret_as_int() + 1]
    is DrawQuadRange(_, 1U),
  )
  let word = @engine.sidecar_header_bytes + @engine.sidecar_entry_bytes
  sidecar[word] = (at + 1U).to_byte()
  let refused = try entries(base, sidecar) catch {
    InvalidBlur(1) => true
    _ => false
  } noraise {
    _ => false
  }
  assert_true(refused)
}
