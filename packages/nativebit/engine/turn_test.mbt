///|
/// The turned nodes of a scene, worked out a second time: from the CSS definition of each transform and
/// full matrices, with nothing of `turn.mbt`.
priv struct Matrix {
  a : Double
  b : Double
  c : Double
  d : Double
  e : Double
  f : Double
}

///|
fn Matrix::point(self : Matrix, x : Double, y : Double) -> (Double, Double) {
  (self.a * x + self.c * y + self.e, self.b * x + self.d * y + self.f)
}

///|
/// `self` after `o`.
fn Matrix::after(self : Matrix, o : Matrix) -> Matrix {
  let (e, f) = self.point(o.e, o.f)
  {
    a: self.a * o.a + self.c * o.b,
    b: self.b * o.a + self.d * o.b,
    c: self.a * o.c + self.c * o.d,
    d: self.b * o.c + self.d * o.d,
    e,
    f,
  }
}

///|
fn Matrix::inverse(self : Matrix) -> Matrix {
  let { a, b, c, d, e, f, } = self
  let det = a * d - b * c
  {
    a: d / det,
    b: -b / det,
    c: -c / det,
    d: a / det,
    e: (c * f - d * e) / det,
    f: (b * e - a * f) / det,
  }
}

///|
fn css_matrix(xf : @engine.TransformStyle, r : @nb.Rect) -> Matrix {
  let radians = (degrees : Float) => degrees.to_double() * @math.PI / 180.0
  let move_by = (e, f) => { a: 1.0, b: 0.0, c: 0.0, d: 1.0, e, f, }
  let px = r.x.to_double() + r.w.to_double() * xf.pivot_x.to_double()
  let py = r.y.to_double() + r.h.to_double() * xf.pivot_y.to_double()
  let (sin, cos) = (
    @math.sin(radians(xf.rotate)),
    @math.cos(radians(xf.rotate)),
  )
  move_by(xf.translate_x_pt.to_double(), xf.translate_y_pt.to_double())
  .after(move_by(px, py))
  .after({ a: cos, b: sin, c: -sin, d: cos, e: 0.0, f: 0.0, })
  .after({
    a: 1.0,
    b: 0.0,
    c: @math.tan(radians(xf.skew)),
    d: 1.0,
    e: 0.0,
    f: 0.0,
  })
  .after({
    a: xf.scale_x.to_double(),
    b: 0.0,
    c: 0.0,
    d: xf.scale_y.to_double(),
    e: 0.0,
    f: 0.0,
  })
  .after(move_by(-px, -py))
}

///|
priv struct TurnBox {
  parent : Int32
  w : Float
  h : Float
  /// From the end of the box before it, and from the left.
  top : Float
  left : Float
  clip : Bool
  radius : Float
  xf : @engine.TransformStyle
}

///|
fn turn_box(
  parent : Int32,
  w : Float,
  h : Float,
  top~ : Float = 0.0,
  left~ : Float = 0.0,
  clip~ : Bool = false,
  radius~ : Float = 0.0,
  xf~ : @engine.TransformStyle = @engine.TransformStyle::default(),
) -> TurnBox {
  { parent, w, h, top, left, clip, radius, xf, }
}

///|
fn turned_by(
  rotate : Float,
  skew~ : Float = 0.0,
  scale~ : Float = 1.0,
  x~ : Float = 0.0,
  pivot~ : Float = 0.5,
) -> @engine.TransformStyle {
  {
    ..@engine.TransformStyle::default(),
    rotate,
    skew,
    scale_x: scale,
    scale_y: scale,
    translate_x_pt: x,
    pivot_x: pivot,
    pivot_y: pivot,
  }
}

///|
/// The boxes of a list as a scene, the first one the root. Box `i` has the key `i + 1`.
fn turn_scene(boxes : Array[TurnBox]) -> @engine.Scene {
  let arena = @engine.FrameArena::new()
  for i, b in boxes {
    let at = arena.push_box(
      b.parent,
      (i + 1).to_uint64(),
      {
        ..@engine.LayoutStyle::default().with_w(Pt(b.w)).with_h(Pt(b.h)),
        margin_t: b.top,
        margin_l: b.left,
        flex_shrink: 0.0,
        overflow: if b.clip {
          Clip
        } else {
          Visible
        },
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(20 * i, 90, 200),
        radius: @nb.Corners::all(b.radius),
      }),
      7,
      i,
      control_flags=if b.radius > 0.0 { @engine.ctrl_clip_rounded } else { 0U },
    )
    arena.set_transform(at, b.xf, [])
  }
  arena.set_root(0)
  let scene = @engine.Scene::new()
  scene.reconcile_with_springs(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  scene.layout(400.0, 300.0, @engine.DeterministicMetricsShaper::new())
  scene
}

///|
let turn_caps : UInt32 = @engine.host_cap_all

///|
fn turn_frame(
  scene : @engine.Scene,
  caps~ : UInt32 = turn_caps,
  scale~ : Float = 1.0,
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise {
  scene.sync_spring_targets(0UL)
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let packet = scene.encode_ext(
    400.0,
    300.0,
    scale,
    @nb.Color::rgb(0, 0, 0),
    caps,
  )
  @engine.decode_sidecar_ext(packet.0, packet.1, caps) |> ignore
  scene.on_submit_result_presented(Accepted, 400.0, 300.0)
  packet
}

///|
/// Which box is at a window point, `None` where an edge is nearer than about `near` points, as edges
/// are on whole pixels.
fn expected_hit(
  boxes : Array[TurnBox],
  rects : Array[@nb.Rect],
  back : Array[Matrix],
  x : Double,
  y : Double,
  near~ : Double = 1.0,
) -> Int32? {
  let inside = (i : Int32, grow : Double) => {
    let (lx, ly) = back[i].point(x, y)
    let r = rects[i]
    let (w, h) = (r.w.to_double(), r.h.to_double())
    let cx = (lx - r.x.to_double() - w / 2.0).abs()
    let cy = (ly - r.y.to_double() - h / 2.0).abs()
    let radius = boxes[i].radius.to_double()
    let qx = cx - (w / 2.0 - radius)
    let qy = cy - (h / 2.0 - radius)
    if qx > 0.0 && qy > 0.0 && radius > 0.0 {
      (qx * qx + qy * qy).sqrt() <= radius + grow
    } else {
      cx <= w / 2.0 + grow && cy <= h / 2.0 + grow
    }
  }
  let at = (grow : Double) => {
    let mut found = -1
    for i in 0..<boxes.length() {
      let mut ok = inside(i, grow)
      let mut up = boxes[i].parent
      while ok && up >= 0 {
        if boxes[up].clip {
          ok = inside(up, grow)
        }
        up = boxes[up].parent
      }
      if ok {
        found = i
      }
    }
    found
  }
  let found = at(near)
  if found == at(-near) {
    Some(found)
  } else {
    None
  }
}

///|
fn shown_matrices(
  boxes : Array[TurnBox],
  scene : @engine.Scene,
) -> Array[Matrix] {
  let shown : Array[Matrix] = []
  for i, b in boxes {
    let r = scene
      .abs_rect(scene.find_unique_by_key((i + 1).to_uint64()))
      .unwrap()
    let own = css_matrix(b.xf, r)
    shown.push(if b.parent < 0 { own } else { shown[b.parent].after(own) })
  }
  shown
}

///|
/// Compares every point of a grid over the window. How many points were in each box.
fn check_turn_grid(
  boxes : Array[TurnBox],
  scene : @engine.Scene,
  name : String,
) -> Array[Int32] raise {
  let ids = Array::makei(boxes.length(), i => {
    scene.find_unique_by_key((i + 1).to_uint64())
  })
  let rects = ids.map(id => scene.abs_rect(id).unwrap())
  let back = shown_matrices(boxes, scene).map(m => m.inverse())
  let seen = Array::make(boxes.length(), 0)
  let mut clear = 0
  for iy in 0..<75 {
    for ix in 0..<100 {
      let (x, y) = (ix.to_double() * 4.0 + 1.3, iy.to_double() * 4.0 + 1.7)
      guard expected_hit(boxes, rects, back, x, y) is Some(want) else {
        continue
      }
      clear += 1
      let got = scene.hit_test_accepted_ext(
        Float::from_double(x),
        Float::from_double(y),
      )
      let got = ids.search(got).unwrap_or(-1)
      guard got == want else {
        fail("\{name}: (\{x}, \{y}) hits box \{got} and not \{want}")
      }
      if want >= 0 {
        seen[want] += 1
      }
    }
  }
  assert_true(clear > 5000)
  seen
}

///|
/// In a zoom and a box with round corners that scrolls, a turned box with a turned box in it.
fn nested_turns(rotate : Float, skew : Float) -> Array[TurnBox] {
  [
    turn_box(-1, 400.0, 300.0),
    turn_box(0, 380.0, 280.0, xf=turned_by(0.0, scale=1.3, pivot=0.1)),
    turn_box(1, 210.0, 170.0, top=10.0, left=30.0, clip=true, radius=70.0),
    turn_box(2, 230.0, 400.0),
    turn_box(
      3,
      200.0,
      140.0,
      top=60.0,
      left=10.0,
      clip=true,
      radius=55.0,
      xf=turned_by(rotate, skew~, x=4.0),
    ),
    turn_box(4, 90.0, 40.0, top=4.0, left=-10.0),
    turn_box(
      4,
      190.0,
      90.0,
      top=-10.0,
      left=20.0,
      clip=true,
      radius=30.0,
      xf=turned_by(40.0, skew=10.0, scale=0.9, pivot=0.4),
    ),
    turn_box(6, 90.0, 120.0, top=12.0, left=120.0),
  ]
}

///|
fn scrolled_turns(boxes : Array[TurnBox]) -> @engine.Scene raise {
  let scene = turn_scene(boxes)
  let scroller = scene.find_unique_by_key(3UL)
  assert_true(scene.apply_scroll_request(scroller, 0.0, 33.0))
  scene
}

///|
/// The same boxes for a host that turns nothing.
fn upright(boxes : Array[TurnBox]) -> Array[TurnBox] {
  boxes.map(b => { ..b, xf: { ..b.xf, rotate: 0.0, skew: 0.0, }, })
}

///|
/// Checks that every quad of the packet has its corners where the matrices put its box.
fn check_turned_quads(
  boxes : Array[TurnBox],
  scene : @engine.Scene,
  packet : (FixedArray[Byte], FixedArray[Byte], UInt32),
  scale : Float,
) -> Int32 raise {
  let shown = shown_matrices(boxes, scene)
  let (base, sidecar) = @engine.decode_sidecar_ext(
    packet.0,
    packet.1,
    turn_caps,
  )
  let turns : Map[Int32, @engine.PacketTurn] = Map([])
  for e in sidecar.unwrap().entries {
    if e is Turn(at, turn) {
      turns[at.reinterpret_as_int()] = turn
    }
  }
  let open : Array[@engine.PacketTurn?] = [None]
  let mut quads = 0
  for i, cmd in base.cmds {
    match cmd {
      PushClip(_, _, _, _, _) =>
        open.push(
          match turns.get(i) {
            Some(t) => Some(t)
            None => open[open.length() - 1]
          },
        )
      PopClip => open.pop() |> ignore
      DrawQuadRange(first, count) =>
        for at in first..<(first + count) {
          let q = base.quads[at.reinterpret_as_int()]
          let i = (q.fill.to_uint() & 0xFFU).reinterpret_as_int() / 20
          let r = scene
            .abs_rect(scene.find_unique_by_key((i + 1).to_uint64()))
            .unwrap()
          for
            corner in [
              (q.x, q.y, r.x, r.y),
              (q.x + q.w, q.y + q.h, r.x + r.w, r.y + r.h),
            ] {
            let (x, y, lx, ly) = corner
            let (x, y) = match open[open.length() - 1] {
              Some(t) =>
                (x * t.xx + y * t.yx + t.tx, x * t.xy + y * t.yy + t.ty)
              None => (x, y)
            }
            let (wx, wy) = shown[i].point(lx.to_double(), ly.to_double())
            let dx = x.to_double() - wx * scale.to_double()
            let dy = y.to_double() - wy * scale.to_double()
            guard dx * dx + dy * dy < 2.0 else {
              fail("box \{i} is off by (\{dx}, \{dy})")
            }
          }
          quads += 1
        }
      _ => ()
    }
  }
  quads
}

///|
test "each point over turned boxes hits what the inverse matrix says, and is drawn there" {
  let poses : Array[(Float, Float)] = [
    (5.0, 0.0),
    (30.0, 0.0),
    (90.0, 0.0),
    (0.0, 25.0),
    (-140.0, -35.0),
  ]
  for i, pose in poses {
    let (rotate, skew) = pose
    let boxes = nested_turns(rotate, skew)
    let scene = scrolled_turns(boxes)
    let scale : Float = if i % 2 == 0 { 1.0 } else { 2.0 }
    let packet = turn_frame(scene, scale~)
    let seen = check_turn_grid(boxes, scene, "\{rotate}, \{skew}")
    for at in [4, 5, 6, 7] {
      assert_true(seen[at] > 5)
    }
    assert_eq(check_turned_quads(boxes, scene, packet, scale), 8)
  }
}

///|
test "without the bit of the host a turned box is upright, drawn, hit and described" {
  let boxes = nested_turns(30.0, 15.0)
  let scene = scrolled_turns(boxes)
  let straight = scrolled_turns(upright(boxes))
  let caps = turn_caps ^ @engine.host_cap_turn
  let packet = turn_frame(scene, caps~)
  assert_eq(packet, turn_frame(straight, caps~))
  check_turn_grid(upright(boxes), scene, "no bit") |> ignore
  let rects = (scene : @engine.Scene) => {
    scene.collect_ax_scene_nodes().map(n => n.presented_rect)
  }
  assert_eq(rects(scene), rects(straight))
  // The bit alone changes nothing either.
  let (base, sidecar, needs) = turn_frame(straight)
  let (same, same_sidecar, _) = turn_frame(scene, caps~)
  assert_eq((base, sidecar), (same, same_sidecar))
  assert_eq(needs & @engine.host_cap_turn, 0U)
  // A host can lose the bit, and a turned box is described by the upright box around it.
  turn_frame(scene) |> ignore
  check_turn_grid(boxes, scene, "bit") |> ignore
  assert_true(rects(scene) != rects(straight))
  turn_frame(scene, caps~) |> ignore
  check_turn_grid(upright(boxes), scene, "bit gone") |> ignore
}

///|
test "a fifth turn in turns is not made, and the audit says so" {
  let boxes = [turn_box(-1, 400.0, 300.0)]
  for i in 0..<5 {
    boxes.push(
      turn_box(
        i,
        230.0 - Float::from_int(i * 30),
        200.0 - Float::from_int(i * 30),
        top=if i == 0 { 50.0 } else { 15.0 },
        left=if i == 0 { 80.0 } else { 15.0 },
        clip=true,
        xf=turned_by(20.0),
      ),
    )
  }
  let audit = (scene : @engine.Scene) => {
    let (base, sidecar, _) = turn_frame(scene)
    @engine.audit_scene_ext(scene, base, sidecar, turn_caps).issues
    .filter(i => i.detail.has_prefix("not turned"))
    .map(i => i.node)
  }
  let scene = turn_scene(boxes)
  assert_eq(audit(scene), [Some(scene.find_unique_by_key(6UL))])
  let last = boxes[5]
  boxes[5] = { ..last, xf: @engine.TransformStyle::default(), }
  assert_true(check_turn_grid(boxes, scene, "fifth")[5] > 50)
  assert_eq(audit(turn_scene(boxes)), [])
}

///|
test "a turn stretched or moved too far is not made" {
  let made = (rotate : Float, stretch : Float, x : Float, y : Float) => {
    let boxes = [
      turn_box(-1, 400.0, 300.0),
      turn_box(0, 100.0, 100.0, xf={
        ..@engine.TransformStyle::default(),
        scale_x: stretch,
      }),
      turn_box(1, 50.0, 50.0, xf={ ..turned_by(rotate, x~), translate_y_pt: y, }),
    ]
    let (_, _, needs) = turn_frame(turn_scene(boxes))
    (needs & @engine.host_cap_turn) != 0U
  }
  assert_true(made(45.0, 60.0, 0.0, 0.0) && !made(45.0, 120.0, 0.0, 0.0))
  // A quarter turn moves by the sum and by the difference of the two.
  for y in [(1.0 : Float), -1.0] {
    assert_true(made(90.0, 1.0, 4.0e8, y * 4.0e8))
    assert_true(!made(90.0, 1.0, 6.0e8, y * 6.0e8))
  }
}

///|
test "a quarter turn moves by whole pixels, and its command has the scissor in the window" {
  let boxes = [
    turn_box(-1, 400.0, 300.0),
    turn_box(
      0,
      101.0,
      40.0,
      top=100.0,
      left=100.0,
      clip=true,
      xf=turned_by(90.0),
    ),
    turn_box(1, 30.0, 11.0, top=5.0, left=80.0, xf=turned_by(90.0)),
  ]
  let (base, sidecar, _) = turn_frame(turn_scene(boxes))
  let (base, sidecar) = @engine.decode_sidecar_ext(base, sidecar, turn_caps)
  let groups = []
  for e in sidecar.unwrap().entries {
    if e is Turn(at, { xx, xy, yx, yy, tx, ty, .. }) &&
      base.cmds[at.reinterpret_as_int()] is PushClip(x, y, w, h, _) {
      groups.push(([xx, xy, yx, yy, tx, ty], [x, y, w, h]))
    }
  }
  // Around (150.5, 120), and (195, 110.5) that the first turn puts at (160.5, 165).
  assert_eq(groups, [
    ([0.0, 1.0, -1.0, 0.0, 271.0, -30.0], [0, 0, 400, 300]),
    ([-1.0, 0.0, 0.0, -1.0, 356.0, 276.0], [131, 70, 40, 101]),
  ])
}

///|
test "the border and the shadow of a turned box turn with the picture they lie on" {
  let frame = shows => {
    let scene = turn_scene([
      turn_box(-1, 400.0, 300.0),
      turn_box(
        0,
        60.0,
        40.0,
        top=80.0,
        left=120.0,
        xf=turned_by(30.0, scale=1.5),
      ),
    ])
    let node = scene.find_unique_by_key(2UL)
    scene.set_paint(
      node,
      Some({
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(0, 0, 255),
        border_color: @nb.Color::rgb(255, 0, 0),
        shadows: [
          @engine.Shadow::new(
            @nb.Color::rgb(0, 0, 0),
            blur_pt=4.0,
            offset_y_pt=2.0,
          ),
        ],
      }),
    )
    |> ignore
    scene.set_layout(node, {
      ..@engine.LayoutStyle::default().with_w(Pt(60)).with_h(Pt(40)),
      border_width: 3.0,
    })
    |> ignore
    scene.layout(400.0, 300.0, @engine.DeterministicMetricsShaper::new())
    if shows {
      let surface = @engine.SurfaceRef::{ id: 7U, gen: 3U, }
      scene.set_node_surface(
        node,
        Some({ surface, fit: Stretch, straight_alpha: true, }),
      )
      |> ignore
    }
    let packet = turn_frame(scene, scale=2.0)
    let (base, sidecar) = @engine.decode_sidecar_ext(
      packet.0,
      packet.1,
      turn_caps,
    )
    let turns = sidecar.unwrap().entries.filter_map(e => {
      if e is Turn(at, t) {
        Some((at, t))
      } else {
        None
      }
    })
    // The quads of the group, in the order they are drawn.
    let inside = []
    let mut open = false
    for i, cmd in base.cmds {
      match cmd {
        PushClip(_, _, _, _, _) =>
          open = open || turns.any(t => t.0.reinterpret_as_int() == i)
        PopClip => open = false
        DrawQuadRange(first, count) if open =>
          for at in first..<(first + count) {
            inside.push(base.quads[at.reinterpret_as_int()])
          }
        _ => ()
      }
    }
    (turns.map(t => t.1), inside)
  }
  let (turn, whole) = frame(false)
  let (turn_shown, shown) = frame(true)
  assert_eq(turn.length(), 1)
  assert_eq(turn_shown, turn)
  guard whole is [whole] && shown is [picture, border] else {
    fail("one quad for the box, and one more for the picture")
  }
  assert_eq(border, { ..whole, fill: @nb.Color::transparent(), })
  assert_eq(
    (picture.x, picture.y, picture.w, picture.h),
    (whole.x, whole.y, whole.w, whole.h),
  )
  assert_true(whole.border_width > 0.0 && whole.shadow_blur > 0.0)
}

///|
test "a press on a turned box clicks where the box is, not in the upright box around it" {
  let boxes = [
    turn_box(-1, 400.0, 300.0),
    turn_box(0, 200.0, 40.0, top=130.0, left=100.0, xf=turned_by(45.0)),
  ]
  let scene = turn_scene(boxes)
  turn_frame(scene) |> ignore
  let id = scene.find_unique_by_key(2UL)
  for up in [((250.0 : Float), (200.0 : Float), true), (250.0, 100.0, false)] {
    let (x, y, clicks) = up
    assert_true(
      scene.apply_pointer_ext(9U, Down, 160.0, 110.0) is Captured(at, _, _) &&
      at == id,
    )
    scene.apply_pointer_ext(9U, Move, x, y) |> ignore
    assert_eq(
      scene.apply_pointer_ext(9U, Up, x, y) is ClickCompleted(_, _, _),
      clicks,
    )
  }
}

///|
/// The words of turn entries. `check_wire_abi_parity.py` puts the same ones through `nb_wire.h`.
let turn_words : Array[(String, Array[Float])] = [
  // turn words begin
  (
    "30 degrees",
    [0.8660254, 0.5, -0.5, 0.8660254, 10.0, -20.0, -5.0, 0.0, 30.0, 40.0],
  ),
  ("an empty clip", [0.0, 1.0, -1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
  (
    "the most",
    [
      1.0, 64.0, 0.0, 1.0, 1.0e9, -1.0e9, -16777216.0, 16777216.0, 33554432.0, 33554432.0,
    ],
  ),
  (
    "not a side too long, 1",
    [65.0, 0.0, 0.0, 0.015384615, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0],
  ),
  (
    "not a side too long, 2",
    [1.0, 65.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0],
  ),
  (
    "not a side too long, 3",
    [1.0, 0.0, -65.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0],
  ),
  (
    "not a side too long, 4",
    [0.015384615, 0.0, 0.0, 65.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0],
  ),
  ("not too far, 1", [1.0, 0.0, 0.0, 1.0, 1.1e9, 0.0, 0.0, 0.0, 9.0, 9.0]),
  ("not too far, 2", [1.0, 0.0, 0.0, 1.0, 0.0, -1.1e9, 0.0, 0.0, 9.0, 9.0]),
  (
    "not a clip too far, 1",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, -16777218.0, 0.0, 9.0, 9.0],
  ),
  (
    "not a clip too far, 2",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 16777218.0, 9.0, 9.0],
  ),
  (
    "not a clip too large, 1",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 33554436.0, 9.0],
  ),
  (
    "not a clip too large, 2",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 33554436.0],
  ),
  (
    "not less than nothing, 1",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, -1.0, 9.0],
  ),
  (
    "not less than nothing, 2",
    [1.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, -1.0],
  ),
  ("not a smaller area", [0.98, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0]),
  ("not a larger area", [1.02, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0]),
  ("not a mirror", [1.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 9.0, 9.0]),
  // turn words end
]

///|
test "the entry of a turn that breaks a rule is refused" {
  let refusal = (base, sidecar, caps) => {
    try @engine.decode_sidecar_ext(base, sidecar, caps) catch {
      e => Some(e)
    } noraise {
      _ => None
    }
  }
  let (base, sidecar, _) = turn_frame(
    turn_scene([
      turn_box(-1, 400.0, 300.0),
      turn_box(0, 200.0, 140.0, top=50.0, left=100.0, xf=turned_by(30.0)),
    ]),
  )
  let refused = (words : Array[Float]) => {
    let changed = sidecar.copy()
    for i, v in words {
      let bits = v.reinterpret_as_uint()
      for at in 0..<4 {
        changed[40 + i * 4 + at] = (bits >> (at * 8)).to_byte()
      }
    }
    refusal(base, changed, turn_caps) is Some(InvalidTurn(0))
  }
  for row in turn_words {
    let (name, words) = row
    guard refused(words) == name.has_prefix("not ") else { fail(name) }
  }
  for word in 0..<10 {
    for v in [(0.0 : Float) / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
      let words = turn_words[0].1.copy()
      words[word] = v
      assert_true(refused(words))
    }
  }
  assert_true(
    refusal(base, sidecar, turn_caps ^ @engine.host_cap_turn)
    is Some(UnsupportedCaps(512, _)),
  )
}

///|
test "a box turned in a stretched one is turned before it is stretched" {
  let boxes = [
    turn_box(-1, 400.0, 300.0),
    turn_box(0, 180.0, 280.0, xf={
      ..@engine.TransformStyle::default(),
      scale_x: 2.0,
      scale_y: 0.8,
      pivot_x: 0.0,
      pivot_y: 0.0,
    }),
    turn_box(
      1,
      120.0,
      120.0,
      top=60.0,
      left=30.0,
      clip=true,
      xf=turned_by(35.0),
    ),
    turn_box(2, 60.0, 150.0, left=40.0, clip=true, xf=turned_by(50.0)),
    turn_box(3, 90.0, 40.0, top=50.0, left=-15.0),
  ]
  let scene = turn_scene(boxes)
  turn_frame(scene) |> ignore
  let seen = check_turn_grid(boxes, scene, "stretched")
  assert_true(seen[2] > 20 && seen[3] > 20 && seen[4] > 20)
}
