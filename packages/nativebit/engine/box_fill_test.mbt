///|
let fill_blue : @nb.Color = @nb.Color::rgb(0, 0, 255)

///|
let fill_red : @nb.Color = @nb.Color::rgba(255, 0, 0, 128)

///|
fn fill_pair() -> Array[@nb.Stop] {
  [{ offset: 0.0, color: fill_blue, }, { offset: 1.0, color: fill_red, }]
}

///|
test "box fill compares content, orders offsets and bounds the input" {
  let gradient = @engine.BoxFill::gradient
  let stops = fill_pair()
  let base = gradient(Linear(45, stops))
  assert_false(base.is_none())
  assert_true(base == gradient(Linear(45, fill_pair())))
  assert_true(base != gradient(Linear(46, stops)))
  stops[1] = { ..stops[1], offset: 0.75, }
  assert_true(base != gradient(Linear(45, stops)))
  stops[1] = { offset: 1, color: fill_blue, }
  assert_true(base != gradient(Linear(45, stops)))
  let radial = (x : Double) => {
    gradient(Radial(center_x=x, center_y=0.5, circle=false, stops))
  }
  assert_true(radial(0.25) != radial(0.5))
  for n in [0, 1, 2, 8, 9] {
    assert_eq(
      gradient(Linear(0, Array::make(n, stops[0]))).is_none(),
      n != 2 && n != 8,
    )
  }
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(radial(nan) == radial(0))
  assert_true(radial(inf) == radial(1000))
  assert_true(radial(-inf) == radial(-1000))
  let line = (a : Double, x : Double, y : Double) => {
    gradient(
      Linear(a, [
        { offset: x, color: fill_blue, },
        { offset: y, color: fill_red, },
      ]),
    )
  }
  assert_true(line(0, 0.7, -1) == line(0, 0.7, 0.7))
  assert_true(line(inf, nan, inf) == line(0, 0, 1000))
  for width in [(0.0 : Float), -1.0, Float::from_double(nan)] {
    assert_true(@engine.BoxFill::stripes(width, 2, fill_red).is_none())
  }
}

///|
fn fill_frame(
  scene : @engine.Scene,
  scale~ : Float = 1,
  caps~ : UInt32 = @engine.host_cap_all,
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise {
  scene.prune_direct_ext()
  if scene.needs_layout() {
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    scene.clear_dirty(@engine.dirty_layout)
  }
  scene.encode_ext(300, 200, scale, fill_blue, caps)
}

///|
test "box fill packet maps CSS geometry to pixels and bakes stops in command order" {
  let gradient = @engine.BoxFill::gradient
  let stops = fill_pair()
  let eight = Array::makei(8, i => @nb.Stop::{
    offset: i.to_double() / 8,
    color: @nb.Color::rgb(i, 10, 20),
  })
  let fills = [
    gradient(Linear(0, stops)),
    gradient(Linear(45, eight)),
    gradient(Linear(90, stops)),
    gradient(Linear(217, stops)),
    gradient(Radial(center_x=0.5, center_y=0.5, circle=false, stops)),
    gradient(Radial(center_x=0.5, center_y=0.5, circle=true, stops)),
    gradient(Radial(center_x=0.25, center_y=0.75, circle=false, stops)),
    gradient(Conic(center_x=0.75, center_y=0.25, from=90, stops)),
    @engine.BoxFill::stripes(3, 5, fill_red),
  ]
  for s in [(1.0 : Float), 2.0] {
    let (scene, root, _) = direct_ext_scene()
    // Use three rows so the last fill is in the viewport too.
    let rows = []
    for row in 0..<3 {
      let parent = scene.create_box((10 + row).to_uint64(), {
        ..@engine.LayoutStyle::default().with_w(Pt(240)).with_h(Pt(40)),
        direction: Row,
      })
      let children = []
      for col in 0..<3 {
        let i = row * 3 + col
        children.push(
          scene.create_box(
            (20 + i).to_uint64(),
            @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
            paint={
              ..@engine.PaintStyle::default(),
              bg: fill_blue,
              opacity: 0.5,
              fill: fills[i],
            },
          ),
        )
      }
      assert_true(scene.replace_children(parent, children))
      rows.push(parent)
    }
    assert_true(scene.replace_children(root, rows))
    let (base, bytes, _) = fill_frame(scene, scale=s)
    let (_, side) = @engine.decode_sidecar_ext(base, bytes, 8U)
    let entries = side.unwrap().entries
    assert_eq(entries.length(), fills.length())
    assert_eq(bytes.length(), 32 + 9 * 48 + 24 * 8)
    // Project the 80 x 40 rectangle onto each axis. At 217 degrees the
    // direction is (-tan(37), 1) divided by 80*tan(37) + 40.
    let expected : Array[Array[Float]] = [
      [0.5, 0, -0.025 / s],
      [0.5, 1 / (120 * s), -1 / (120 * s)],
      [0.5, 0.0125 / s, 0],
      [0.5, -0.0075141759 / s, 0.0099716482 / s],
      [0, 0, 0, 0.01767767 / s, 0.03535534 / s],
      [0, 0, 0, 0.02236068 / s, 0.02236068 / s],
      [0, -20 * s, 10 * s, 0.01178511 / s, 0.02357023 / s],
      [-0.25 + 1.0 / 32768.0, 20 * s, -10 * s],
      [0, 3 * s, 8 * s],
    ]
    let mut first = 0
    for i, entry in entries {
      guard entry is FillQuad(ord, shape, colors) else { fail("missing fill") }
      assert_eq(bytes[32 + i * 48 + 12].to_int(), first)
      assert_eq(bytes[32 + i * 48 + 4].to_int(), 4)
      assert_eq(ord, (i + 1).reinterpret_as_uint()) // root clip at ordinal zero
      if i == 1 {
        assert_eq(
          colors,
          Array::makei(8, k => {
            (Float::from_int(k) / 8, @nb.Color::rgba(k, 10, 20, 128))
          }),
        )
      } else {
        assert_eq(colors, [
          (0.0, @nb.Color::rgba(0, 0, 255, 128)),
          (1.0, @nb.Color::rgba(128, 0, 127, 128)),
        ])
      }
      first += colors.length()
      let (tag, values) = match shape {
        Linear(a, b, c) => (0, [a, b, c])
        Radial(a, b, c, d, e) => (1, [a, b, c, d, e])
        Conic(a, b, c) => (2, [a, b, c])
        Stripes(a, b, c) => (3, [a, b, c])
      }
      assert_eq(tag, [0, 0, 0, 0, 1, 1, 1, 2, 3][i])
      for j, value in values {
        assert_true(
          (value - expected[i][j]).abs() < 0.000001,
          msg="shape \{i}, field \{j} at \{s}x: \{value}",
        )
      }
    }
  }
}

///|
test "box fill preserves plain packets, falls back to bg and leaves surfaces alone" {
  let (plain, _, _) = direct_ext_scene()
  let (scene, _, card) = direct_ext_scene()
  let paint = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(30, 60, 90),
    fill: @engine.BoxFill::none(),
  }
  scene.set_paint(card, Some(paint)) |> ignore
  let before = fill_frame(plain)
  let after = fill_frame(scene)
  assert_eq(before.0, after.0)
  assert_eq(before.1, after.1)
  assert_eq(after.1.length(), 0)
  assert_true(
    scene.set_paint(
      card,
      Some({ ..paint, fill: @engine.BoxFill::stripes(2, 4, fill_red), }),
    ),
  )
  let (base, side, _) = fill_frame(scene, caps=7U)
  assert_eq(side.length(), 0)
  assert_eq(@engine.decode_packet(base).quads[0].fill, paint.bg)
  assert_true(
    scene.set_node_surface(
      card,
      Some({
        surface: { id: 3U, gen: 1U, },
        fit: Stretch,
        straight_alpha: false,
      }),
    ),
  )
  let (b, e, _) = fill_frame(scene)
  assert_true(
    @engine.decode_sidecar_ext(b, e, 15U).1.unwrap().entries
    is [SurfaceQuad(_, 3U, 1U, _, _)],
  )
  assert_true(scene.set_node_surface(card, None))
  assert_true(
    scene.set_layout(
      card,
      @engine.LayoutStyle::default().with_w(Pt(0)).with_h(Pt(40)),
    ),
  )
  assert_eq(fill_frame(scene).1.length(), 0)
}

///|
test "fill motion changes only paint, wraps its clock and dies with the node" {
  let (scene, _, card) = direct_ext_scene()
  let fill = @engine.BoxFill::gradient(Linear(90, fill_pair()))
  scene.set_paint(card, Some({ ..@engine.PaintStyle::default(), fill, }))
  |> ignore
  direct_ext_frame(scene, 0UL, Accepted)
  let motion : @engine.FillMotion = { from: -0.25, to: 0.75, period_ns: 100UL, }
  assert_true(scene.set_fill_motion(card, Some(motion)))
  assert_eq(scene.dirty_flags(), @engine.dirty_paint)
  assert_false(scene.set_fill_motion(card, Some(motion)))
  for
    (now, still, phase) in [
      (0UL, false, -0.25),
      (25UL, false, 0.0),
      (175UL, false, 0.5),
      (175UL, true, -0.25),
    ] {
    scene.set_fill_clock(now, still~)
    let (b, e, _) = fill_frame(scene)
    guard @engine.decode_sidecar_ext(b, e, 8U).1.unwrap().entries
      is [FillQuad(_, Linear(t, _, _), _)] else {
      fail("missing linear fill")
    }
    assert_eq(t.to_double(), 0.5 - phase)
    assert_eq(scene.has_moving_fill(), !still)
  }
  for m in [{ ..motion, to: motion.from, }, { ..motion, period_ns: 0UL, }] {
    scene.set_fill_motion(card, Some(m)) |> ignore
    scene.set_fill_clock(25UL, still=false)
    fill_frame(scene) |> ignore
    assert_false(scene.has_moving_fill())
  }
  assert_true(scene.set_fill_motion(card, Some(motion)))
  assert_true(scene.remove_subtree(card))
  scene.prune_direct_ext()
  assert_false(scene.has_fill_loops())
  assert_false(scene.set_fill_motion(card, Some(motion)))
}

///|
test "invisible or unsupported fills never ask for a frame" {
  for reason in ["clipped", "opacity", "unsupported", "transparent"] {
    let (scene, _, card) = direct_ext_scene()
    let ink = if reason == "transparent" {
      @nb.Color::transparent()
    } else {
      fill_red
    }
    scene.set_paint(
      card,
      Some({
        ..@engine.PaintStyle::default(),
        opacity: if reason == "opacity" {
          0
        } else {
          1
        },
        fill: @engine.BoxFill::stripes(3, 2, ink),
      }),
    )
    |> ignore
    if reason == "clipped" {
      scene.set_node_transform(
        card,
        { ..@engine.TransformStyle::default(), translate_x_pt: 400, },
        [],
      )
      |> ignore
    }
    scene.set_fill_motion(card, Some({ from: 0, to: 1, period_ns: 10UL, }))
    |> ignore
    scene.set_fill_clock(5UL, still=false)
    scene.prune_direct_ext()
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    scene.clear_dirty(@engine.dirty_layout)
    scene.evaluate_springs_and_xforms(5UL) |> ignore
    fill_frame(scene, caps=if reason == "unsupported" { 7U } else { 15U })
    |> ignore
    assert_false(scene.has_moving_fill(), msg=reason)
  }
}

///|
test "a loop asks for frames only while a pixel inside the border can change" {
  let solid = @nb.Color::rgb(255, 0, 0)
  let clear = @nb.Color::transparent()
  let faint = @nb.Color::rgba(255, 0, 0, 0)
  let flat = @engine.BoxFill::gradient(
    Linear(90, [
      { offset: 0, color: solid, },
      { offset: 0.5, color: solid, },
      { offset: 1, color: solid, },
    ]),
  )
  let unseen = @engine.BoxFill::gradient(
    Linear(90, [{ offset: 0, color: clear, }, { offset: 1, color: faint, }]),
  )
  let stripes = @engine.BoxFill::stripes
  // The card is 80 x 40 pt at the origin of a clip of 300 x 200 pt.
  for
    (what, fill, bg, border, shift, moving) in [
      ("lines", stripes(3, 5, solid), fill_blue, 0, 0, true),
      ("clear lines on a colour", stripes(3, 5, clear), fill_blue, 0, 0, false),
      ("lines in the colour of bg", stripes(3, 5, solid), solid, 0, 0, false),
      ("lines without a gap", stripes(3, 0, solid), fill_blue, 0, 0, false),
      ("one colour", flat, fill_blue, 0, 0, false),
      ("two clear colours", unseen, clear, 0, 0, false),
      ("border over all of it", stripes(3, 5, solid), fill_blue, 20, 0, false),
      ("border over most of it", stripes(3, 5, solid), fill_blue, 19, 0, true),
      ("border alone in view", stripes(3, 5, solid), fill_blue, 10, 290, false),
      ("inside in view", stripes(3, 5, solid), fill_blue, 10, 289, true),
    ] {
    let (scene, _, card) = direct_ext_scene()
    scene.set_layout(card, {
      ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
      border_width: Float::from_int(border),
    })
    |> ignore
    scene.set_paint(card, Some({ ..@engine.PaintStyle::default(), bg, fill, }))
    |> ignore
    if shift != 0 {
      scene.set_node_transform(
        card,
        {
          ..@engine.TransformStyle::default(),
          translate_x_pt: Float::from_int(shift),
        },
        [],
      )
      |> ignore
    }
    scene.set_fill_motion(card, Some({ from: 0, to: 1, period_ns: 10UL, }))
    |> ignore
    scene.set_fill_clock(5UL, still=false)
    scene.evaluate_springs_and_xforms(5UL) |> ignore
    let (_, side, _) = fill_frame(scene)
    assert_true(side.length() > 0, msg=what)
    assert_eq(scene.has_moving_fill(), moving, msg=what)
  }
}

///|
test "a zoomed shape and a sidecar go in one packet, under the base decoder's rule" {
  let enc = @engine.PacketEncoder::new(7U, 300, 200, 1, fill_blue)
  let side = @engine.SidecarEncoder::new(7U, 0U)
  enc.push_clip(0, 0, 300, 200)
  side.push_rounded_clip(0U, 0, 0, 300, 200, 8, 8, 8, 8)
  enc.push_shape(1U, 0U, 1U, 0, 0, fill_blue, 1, zoom=2.0)
  enc.pop_clip()
  let base = enc.finish()
  let ext = side.finish()
  guard @engine.decode_sidecar_ext(base, ext, 15U).0.cmds
    is [_, DrawShape(_, _, _, _, _, _, _, zoom), _] else {
    fail("missing shape")
  }
  let at = 64 + 32 + 28
  for bits in [0U, 0x3ffU, 0x400U, zoom, 0x7bffU, 0x7c00U, 0x8000U, 0xffffU] {
    let b = base.copy()
    b.unsafe_write_uint32_le(at, 0xffffU | (bits << 16))
    let plain = (Some(@engine.decode_packet(b)) catch { _ => None }) is Some(_)
    let extended = (Some(@engine.decode_sidecar_ext(b, ext, 15U)) catch {
        _ => None
      })
      is Some(_)
    assert_eq(plain, bits == 0U || (bits >= 0x400U && bits < 0x7c00U))
    assert_eq(extended, plain)
  }
}

///|
test "a broken fill is refused for good, so its bytes are not sent again" {
  let (scene, _, card) = direct_ext_scene()
  scene.set_paint(
    card,
    Some({
      ..@engine.PaintStyle::default(),
      fill: @engine.BoxFill::stripes(3, 5, fill_red),
    }),
  )
  |> ignore
  let (base, side, _) = fill_frame(scene)
  let answer = (b : FixedArray[Byte], e : FixedArray[Byte]) => {
    try @engine.decode_sidecar_ext(b, e, 15U) |> ignore catch {
      e => e.to_submit_result()
    } noraise {
      _ => @engine.SubmitResult::Accepted
    }
  }
  assert_eq(answer(base, side), Accepted)
  let half = (0.5 : Float).reinterpret_as_uint()
  for
    (at, word) in [
      (32, 0U), // the entry points at the clip
      (40, 0x204U),
      (40, 0x103U),
      (44, 1U),
      (48, 0x7fc00000U),
      (52, 0U),
      (60, 1U),
      (76, 1U),
      (80, 0x7fc00000U),
      // Stripes have their stops at 0 and 1.
      (80, 0x80000001U),
      (80, half),
      (88, half),
      (88, 0x40000000U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at, word)
    assert_eq(answer(base, bad), UnsupportedFeature, msg="word at \{at}")
  }
  // One stop more than the entries use.
  let extra = FixedArray::makei(side.length() + 8, i => {
    if i < side.length() {
      side[i]
    } else {
      b'\x00'
    }
  })
  extra.unsafe_write_uint32_le(24, extra.length().reinterpret_as_uint())
  extra.unsafe_write_uint32_le(28, 3U)
  assert_eq(answer(base, extra), UnsupportedFeature)
  let empty = base.copy()
  let quads = 64 + 32 * @engine.decode_packet(base).cmds.length()
  empty.unsafe_write_uint32_le(quads + 8, 0U)
  assert_eq(answer(empty, side), UnsupportedFeature)
}

///|
test "box fill decoder rejects malformed tables, geometry and command targets" {
  let (scene, _, card) = direct_ext_scene()
  let stops = fill_pair()
  stops.push({ offset: 1.5, color: fill_blue, })
  scene.set_paint(
    card,
    Some({
      ..@engine.PaintStyle::default(),
      fill: @engine.BoxFill::gradient(Linear(90, stops)),
    }),
  )
  |> ignore
  let (base, bytes, _) = fill_frame(scene)
  let (packet, side) = @engine.decode_sidecar_ext(base, bytes, 8U)
  assert_eq(bytes.length(), 104)
  assert_true(side.unwrap().entries is [FillQuad(1U, _, _)])
  let reject = fn(b : FixedArray[Byte], e : FixedArray[Byte]) raise {
    try @engine.decode_sidecar_ext(b, e, 15U) |> ignore catch {
      _ => return
    }
    fail("accepted malformed fill")
  }
  for n in 1..<bytes.length() {
    reject(base, FixedArray::makei(n, i => bytes[i]))
  }
  let mutations : Array[(Int32, UInt32)] = [
    (12, 0U),
    (24, 103U),
    (24, 105U),
    (28, 0U),
    (28, 4U),
    (28, 0xffffffffU),
    (32, 99U),
    (40, 0x304U),
    (40, 0x200U),
    (44, 1U),
    (44, 4U),
    (60, 1U),
    (64, 1U),
    (68, 1U),
    (72, 1U),
    (76, 1U),
    (88, 0xbf800000U),
  ]
  for (at, v) in mutations {
    let e = bytes.copy()
    e.unsafe_write_uint32_le(at, v)
    reject(base, e)
  }
  // Keep the table and geometry consistent while varying the stop count.
  for (tag, n) in [(0U, 1), (0U, 9), (3U, 3)] {
    let e = FixedArray::makei(80 + 8 * n, i => {
      if i < 80 {
        bytes[i]
      } else {
        b'\x00'
      }
    })
    e.unsafe_write_uint32_le(24, e.length().reinterpret_as_uint())
    e.unsafe_write_uint32_le(28, n.reinterpret_as_uint())
    e.unsafe_write_uint32_le(40, tag | (n.reinterpret_as_uint() << 8))
    e.unsafe_write_uint32_le(56, 0x3f800000U)
    reject(base, e)
  }
  let radial = bytes.copy()
  radial.unsafe_write_uint32_le(40, 0x301U)
  radial.unsafe_write_uint32_le(60, 0x3f800000U)
  radial.unsafe_write_uint32_le(64, 0x3f800000U)
  @engine.decode_sidecar_ext(base, radial, 8U) |> ignore
  for at in [48, 52, 56, 60, 64, 80, 88, 96] {
    let invalid = [0x7fc00000U, 0x7f800000U, 0xff800000U]
    if at == 60 || at == 64 {
      invalid.push(0U)
      invalid.push(0xbf800000U)
    }
    for v in invalid {
      let e = radial.copy()
      e.unsafe_write_uint32_le(at, v)
      reject(base, e)
    }
  }
  for
    (tag, x, y) in [
      (0x300U, 0U, 0U),
      (0x203U, 0x40000000U, 0x3f800000U),
      (0x203U, 0U, 0x3f800000U),
    ] {
    let e = bytes.copy()
    if tag == 0x203U {
      e.unsafe_write_uint32_le(24, 96U)
      e.unsafe_write_uint32_le(28, 2U)
    }
    e.unsafe_write_uint32_le(40, tag)
    e.unsafe_write_uint32_le(52, x)
    e.unsafe_write_uint32_le(56, y)
    reject(
      base,
      FixedArray::makei(if tag == 0x203U { 96 } else { 104 }, i => e[i]),
    )
  }
  let enc = @engine.PacketEncoder::new(
    packet.header.frame_id,
    300,
    200,
    1,
    fill_blue,
  )
  enc.push_clip(0, 0, 300, 200)
  for _ in 0..<2 {
    enc.push_quad({ ..packet.quads[0], fill: fill_blue, }, 1)
  }
  enc.pop_clip()
  let multi = enc.finish()
  assert_true(@engine.decode_packet(multi).cmds[1] is DrawQuadRange(_, 2U))
  reject(multi, bytes)
  for field in [8, 12] {
    let b = base.copy()
    b.unsafe_write_uint32_le(64 + 32 * packet.cmds.length() + field, 0U)
    @engine.decode_packet(b) |> ignore
    reject(b, bytes)
  }
  let (old_base, old) = p211_make_valid_ext_pair()
  @engine.decode_sidecar_ext(old_base, old, 15U) |> ignore
  old.unsafe_write_uint32_le(12, 11U)
  reject(old_base, old)
}
