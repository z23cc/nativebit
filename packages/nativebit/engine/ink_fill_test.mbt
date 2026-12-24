///|
/// A text node as the only child of the root, and the packet it draws.
fn ink_scene(
  text : String,
  style : @engine.TextStyle,
  layout : @engine.LayoutStyle,
  fill : @engine.BoxFill,
) -> (@engine.Scene, @engine.StableId) {
  let (scene, root, _) = direct_ext_scene()
  let node = scene.create_text(3UL, layout, text, style, paint={
    ..@engine.PaintStyle::default(),
    fill,
  })
  scene.replace_children(root, [node]) |> ignore
  (scene, node)
}

///|
fn ink_entries(
  scene : @engine.Scene,
  scale~ : Float = 1,
  caps~ : UInt32 = @engine.host_cap_all,
) -> (@engine.DecodedPacket, Array[@engine.SidecarEntry]) raise {
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let (base, bytes, _) = fill_frame(scene, scale~, caps~)
  let (packet, side) = @engine.decode_sidecar_ext(base, bytes, caps)
  (packet, if side is Some(s) { s.entries } else { [] })
}

///|
/// Where `shape` puts a point `x`, `y` from its own centre, by the rule of `box_fill_wire.mbt`.
fn fill_place(shape : @engine.FillShape, x : Double, y : Double) -> Double {
  let d = Float::to_double
  let turn = (v : Double) => v - v.floor()
  match shape {
    Linear(at, a, b) => d(at) + x * d(a) + y * d(b)
    Radial(at, cx, cy, sx, sy) => {
      let u = (x - d(cx)) * d(sx)
      let v = (y - d(cy)) * d(sy)
      d(at) + (u * u + v * v).sqrt()
    }
    Conic(at, cx, cy) =>
      turn(d(at) + @math.atan2(x - d(cx), d(cy) - y) / (2.0 * @math.PI))
    Stripes(at, _, period) =>
      turn((d(at) + (x + y) / 2.0.sqrt()) / d(period)) * d(period)
  }
}

///|
test "every line of a text fill continues the fill of the box" {
  let style = @engine.TextStyle::{
    ..@engine.TextStyle::default(),
    wrap: true,
    color: fill_blue,
  }
  let right = style.with_format(align=End, max_lines=2, ellipsis=true)
  let box = {
    ..@engine.LayoutStyle::default().with_w(Pt(90)),
    pad_l: 7,
    pad_t: 5,
    border_width: 1,
  }
  let words = "one gradient runs on through every line of a paragraph"
  let gradient = @engine.BoxFill::gradient
  let fills = [
    gradient(Linear(120, fill_pair())),
    gradient(Radial(center_x=0.25, center_y=0.75, circle=false, fill_pair())),
    gradient(Conic(center_x=0.75, center_y=0.25, from=30, fill_pair())),
    @engine.BoxFill::stripes(3, 5, fill_red),
  ]
  for fill in fills {
    for
      (what, style, scale, zoom, scroll) in [
        ("wrapped", style, (1.0 : Float), (1.0 : Float), (0.0 : Float)),
        ("right with an ellipsis", right, 2, 1, 0),
        ("scrolled", style, 2, 1, 13.5),
        ("zoomed", style, 1, 1.5, 0),
      ] {
      let shapes = (fill : @engine.BoxFill) => {
        let (scene, node) = ink_scene(words, style, box, fill)
        if zoom != 1 {
          scene.set_node_transform(
            node,
            {
              ..@engine.TransformStyle::default(),
              scale_x: zoom,
              scale_y: zoom,
              zooms_text: true,
            },
            [],
          )
          |> ignore
        }
        fill_frame(scene) |> ignore
        if scroll != 0 {
          scene.set_scroll_offset(scene.root_id(), 0, scroll)
        }
        ink_entries(scene, scale~)
      }
      let (packet, body) = shapes(fill)
      let (_, text) = shapes(fill.on_text())
      guard body is [FillQuad(quad, over_box, _)] &&
        packet.cmds[quad.reinterpret_as_int()] is DrawQuadRange(first, _) else {
        fail("\{what}: no box fill")
      }
      let q = packet.quads[first.reinterpret_as_int()]
      let cx = (q.x + q.w * 0.5).to_double()
      let cy = (q.y + q.h * 0.5).to_double()
      let (packet, _) = shapes(fill.on_text())
      assert_true(text.length() > 1, msg="\{what}: \{text.length()} lines")
      let mut lines = 0
      for cmd in packet.cmds {
        guard cmd is DrawShape(_, _, _, x, y, color, _, _) else { continue }
        assert_eq(color, fill_blue)
        guard text[lines] is FillText(ord, over_line, stops) &&
          packet.cmds[ord.reinterpret_as_int()] == cmd else {
          fail("\{what}: line \{lines} has no fill")
        }
        lines += 1
        // The stops lie over the text colour, without the node's opacity.
        assert_eq(stops, [(0.0, fill_blue), (1.0, @nb.Color::rgb(128, 0, 127))])
        for at in [(0.0, 0.0), (31.0, 4.0), (-12.0, 60.0)] {
          let whole = fill_place(
            over_box,
            x.to_double() + at.0 - cx,
            y.to_double() + at.1 - cy,
          )
          let own = fill_place(over_line, at.0, at.1)
          let gap = (whole - own).abs()
          let period = if over_box is Stripes(_, _, p) {
            p.to_double()
          } else {
            1.0
          }
          assert_true(
            gap < 0.0002 ||
            (
              !(over_box is (Linear(_, _, _) | Radial(_, _, _, _, _))) &&
              (gap - period).abs() < 0.0002
            ),
            msg="\{what} line \{lines}: \{whole} and \{own}",
          )
        }
      }
      assert_eq(lines, text.length())
    }
  }
}

///|
test "a fill on the border or the text leaves the rest of the packet as it was" {
  let fill = @engine.BoxFill::stripes(3, 5, fill_red)
  let layout = {
    ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
    border_width: 2,
  }
  let boxes = (fill : @engine.BoxFill, opacity : Float) => {
    let (scene, _, card) = direct_ext_scene()
    scene.set_layout(card, layout) |> ignore
    scene.set_paint(
      card,
      Some({
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(9, 9, 9),
        border_color: fill_blue,
        opacity,
        fill,
      }),
    )
    |> ignore
    scene
  }
  let (flat, _) = ink_entries(boxes(@engine.BoxFill::none(), 0.5))
  let (packet, entries) = ink_entries(boxes(fill.on_border(), 0.5))
  assert_eq(packet.quads, flat.quads)
  // Opacity and the border colour, not `bg`, are in the stops.
  assert_true(
    entries is [FillBorder(_, Stripes(_, 3.0, 8.0), [(0.0, a), (1.0, b)])] &&
    a == @nb.Color::rgba(0, 0, 255, 128) &&
    b == @nb.Color::rgba(128, 0, 127, 128),
  )
  // Text on a box node, a border of no width, and the flat packet of a host without the bit.
  for f in [fill.on_text(), fill.on_text().on_border().on_text()] {
    assert_eq(ink_entries(boxes(f, 0.5)), (flat, []))
  }
  assert_eq(ink_entries(boxes(fill.on_border(), 0.5), caps=15U), (flat, []))
  assert_eq(ink_entries(boxes(fill.on_border(), 0.5), caps=23U), (flat, []))
  let style = { ..@engine.TextStyle::default(), color: fill_blue, }
  let text = (fill : @engine.BoxFill) => {
    ink_scene("ink", style, @engine.LayoutStyle::default(), fill).0
  }
  let (flat, _) = ink_entries(text(@engine.BoxFill::none()))
  let (packet, entries) = ink_entries(text(fill.on_text()))
  assert_eq(packet.cmds, flat.cmds)
  assert_true(entries is [FillText(_, _, _)])
  // A border fill on a node without a border.
  assert_eq(ink_entries(text(fill.on_border())), (flat, []))
  assert_eq(ink_entries(text(fill.on_text()), caps=15U), (flat, []))
  assert_true(@engine.BoxFill::none().on_text().is_none())
  assert_true(fill.on_text() != fill && fill.on_text() != fill.on_border())
}

///|
test "a moving fill on ink asks for frames only while that ink is in view" {
  let fill = @engine.BoxFill::stripes(3, 5, fill_red)
  let motion : @engine.FillMotion = { from: 0, to: 1, period_ns: 10UL, }
  // The box is 80 x 40 pt with a border of 4 pt, moved under a clip of 300 x 200 pt.
  for
    (what, x, y, w, h, radius, color, moving) in [
      ("in view", 0, 0, 80, 40, 0, fill_blue, true),
      ("left side alone", 297, 0, 80, 40, 0, fill_blue, true),
      ("past the clip", 300, 0, 80, 40, 0, fill_blue, false),
      ("ring outside on every side", -4, -4, 308, 208, 0, fill_blue, false),
      ("ring just inside", -3, -3, 306, 206, 0, fill_blue, true),
      ("round corner in view", -4, -4, 308, 208, 40, fill_blue, true),
      ("round corners outside", -4, -40, 308, 280, 40, fill_blue, false),
      ("the colour it has", 0, 0, 80, 40, 0, fill_red, false),
    ] {
    let (scene, _, card) = direct_ext_scene()
    scene.set_layout(card, {
      ..@engine.LayoutStyle::default()
      .with_w(Pt(Float::from_int(w)))
      .with_h(Pt(Float::from_int(h))),
      border_width: 4,
      flex_shrink: 0,
    })
    |> ignore
    let lines = @nb.Color::rgb(255, 0, 0)
    scene.set_paint(
      card,
      Some({
        ..@engine.PaintStyle::default(),
        border_color: if color == fill_red {
          lines
        } else {
          color
        },
        radius: @nb.Corners::all(Float::from_int(radius)),
        fill: @engine.BoxFill::stripes(3, 5, lines).on_border(),
      }),
    )
    |> ignore
    scene.set_node_transform(
      card,
      {
        ..@engine.TransformStyle::default(),
        translate_x_pt: Float::from_int(x),
        translate_y_pt: Float::from_int(y),
      },
      [],
    )
    |> ignore
    scene.set_fill_motion(card, Some(motion)) |> ignore
    scene.set_fill_clock(5UL, still=false)
    ink_entries(scene) |> ignore
    assert_eq(scene.has_moving_fill(), moving, msg=what)
  }
  let style = { ..@engine.TextStyle::default(), color: fill_blue, }
  let own = (start, end) => @engine.TextRun::colored(start, end, fill_blue)
  let bold = @engine.TextRun::new(0, 3, weight=Bold)
  for
    (text, runs, moving) in [
      ("ink", [bold], true),
      ("ink", [own(0, 3)], false),
      ("ink", [own(0, 1), own(1, 3)], false),
      ("ink", [own(0, 2)], true),
      ("ink", [own(1, 3)], true),
      ("a b", [own(0, 1), own(2, 3)], false),
      (" \u{3000}\u{a0}", [], false),
      ("😀 👩‍💻👍🏽 ❤\u{fe0f}", [], false),
      ("😀a", [], true),
      // Characters that a font may draw as plain ink.
      ("❤", [], true),
      ("😀\u{fe0e}", [], true),
      ("©", [], true),
      ("𝒳", [], true),
    ] {
    let (scene, node) = ink_scene(
      text,
      style.with_runs(runs),
      @engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(20)),
      fill.on_text(),
    )
    scene.set_fill_motion(node, Some(motion)) |> ignore
    scene.set_fill_clock(5UL, still=false)
    ink_entries(scene) |> ignore
    assert_eq(scene.has_moving_fill(), moving, msg=text)
  }
  for
    (what, text, x, caps, still, moving) in [
      ("text", "ink", 0, 31U, false, true),
      ("text past the clip", "ink", 300, 31U, false, false),
      ("text of an old host", "ink", 0, 15U, false, false),
      ("text held still", "ink", 0, 31U, true, false),
      ("no text", "", 0, 31U, false, false),
      // The box is in view and all of its letters are left of the clip.
      ("letters outside", "ink", -60, 31U, false, false),
    ] {
    let (scene, node) = ink_scene(
      text,
      style,
      @engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(20)),
      fill.on_text(),
    )
    scene.set_node_transform(
      node,
      {
        ..@engine.TransformStyle::default(),
        translate_x_pt: Float::from_int(x),
      },
      [],
    )
    |> ignore
    scene.set_fill_motion(node, Some(motion)) |> ignore
    scene.set_fill_clock(5UL, still~)
    ink_entries(scene, caps~) |> ignore
    assert_eq(scene.has_moving_fill(), moving, msg=what)
  }
}

///|
test "a decoder without the ink bit refuses fills on borders and text for good" {
  let fill = @engine.BoxFill::stripes(3, 5, fill_red)
  let (boxed, _, card) = direct_ext_scene()
  boxed.set_layout(card, {
    ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
    border_width: 2,
  })
  |> ignore
  boxed.set_paint(
    card,
    Some({ ..@engine.PaintStyle::default(), fill: fill.on_border(), }),
  )
  |> ignore
  let (words, _) = ink_scene(
    "ink",
    @engine.TextStyle::default(),
    @engine.LayoutStyle::default(),
    fill.on_text(),
  )
  let answer = (b : FixedArray[Byte], e : FixedArray[Byte], caps : UInt32) => {
    try @engine.decode_sidecar_ext(b, e, caps) |> ignore catch {
      e => e.to_submit_result()
    } noraise {
      _ => @engine.SubmitResult::Accepted
    }
  }
  for on_border, scene in [words, boxed] {
    let (base, side, caps) = fill_frame(scene)
    assert_eq(caps, 24U)
    assert_eq(side[32 + 36].to_int(), on_border)
    assert_eq(answer(base, side, 31U), Accepted)
    assert_eq(answer(base, side, 24U), Accepted)
    for old in [15U, 8U, 16U] {
      assert_eq(answer(base, side, old), UnsupportedFeature)
    }
    // A packet that claims to need no more than box fills is not read as one.
    let lying = side.copy()
    lying.unsafe_write_uint32_le(12, 8U)
    assert_eq(answer(base, lying, 31U), UnsupportedFeature)
    // Neither is a place that no version has.
    for place in [2U, 0x101U, 0xffffffffU] {
      let other = side.copy()
      other.unsafe_write_uint32_le(32 + 36, place)
      assert_eq(answer(base, other, 31U), UnsupportedFeature)
    }
  }
  // Text has no border.
  let (base, side, _) = fill_frame(words)
  side.unsafe_write_uint32_le(32 + 36, 1U)
  assert_eq(answer(base, side, 31U), UnsupportedFeature)
  // The bit without anything that needs it.
  let (base, side, _) = fill_frame(boxed)
  side.unsafe_write_uint32_le(32 + 36, 0U)
  assert_true(answer(base, side, 31U) != Accepted)
}

///|
test "an export names what a fill lies over" {
  let fill = @engine.BoxFill::stripes(3, 5, fill_red)
  let (scene, _) = ink_scene(
    "ink",
    @engine.TextStyle::default(),
    { ..@engine.LayoutStyle::default(), border_width: 1, },
    fill.on_text(),
  )
  let (base, side, _) = fill_frame(scene)
  assert_true(
    @engine.nbfp_to_svg_ext(base, side, 31U).contains(
      "<g data-fill-place=\"text\" data-fill=\"stripes\"",
    ),
  )
}
