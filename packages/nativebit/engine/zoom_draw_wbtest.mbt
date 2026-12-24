///|
test "large text in a small box is drawn when its glyphs reach into the window" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(100.0, 50.0))
  let label = scene.create_text(
    2UL,
    { ..cull_fixed(100.0, 20.0), overflow: Visible, },
    "abcdefghij",
    TextStyle::default(),
  )
  scene.set_root_node(root) |> ignore
  scene.append_child(root, label) |> ignore
  scene.layout(100.0, 50.0, DeterministicMetricsShaper::new())
  // The box is drawn at its own size, 24 pt past the left edge; the glyphs are 4 times as large.
  scene.set_node_zoom(root, 4.0, 0.0, 0.0) |> ignore
  scene.set_node_transform(
    label,
    {
      ..TransformStyle::default(),
      translate_x_pt: -56.0,
      scale_x: 0.25,
      scale_y: 0.25,
      pivot_x: 0.0,
      pivot_y: 0.0,
    },
    [],
  )
  |> ignore
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let clear = @nb.Color::transparent()
  let shapes = (bytes : FixedArray[Byte]) => {
    decode_packet(bytes).cmds
    .filter(c => c is DrawShape(_, _, _, _, _, _, _, _))
    .length()
  }
  assert_eq(shapes(scene.encode_presented(100.0, 50.0, 1.0, clear)), 1)
  assert_eq(shapes(scene.encode_ext(100.0, 50.0, 1.0, clear, 0U).0), 1)
}

///|
test "the clip of a zoomed text that fits keeps its last row of ink" {
  for zoom in [0.5, 1.0, 2.0] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, {
      ..cull_fixed(128.0, 128.0),
      overflow: Clip,
    })
    let text = scene.create_text(
      2UL,
      {
        ..LayoutStyle::default(),
        margin_t: 0.625,
        flex_shrink: 0.0,
        overflow: Clip,
      },
      "gyjp",
      { ..TextStyle::default(), font_size_pt: 16.7, wrap: false, },
    )
    scene.set_root_node(root) |> ignore
    scene.append_child(root, text) |> ignore
    scene.layout(128.0, 128.0, DeterministicMetricsShaper::new())
    scene.set_node_zoom(root, zoom, 0.0, 0.0) |> ignore
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    let line = scene.shaped_paragraph(text).unwrap().lines[0]
    let ink = line.baseline_y_pt.to_double() + line.ink_bottom_pt.to_double()
    let clear = @nb.Color::transparent()
    for
      bytes in [
        scene.encode_ext(128.0, 128.0, 1.0, clear, 0U).0,
        scene.encode_presented(128.0, 128.0, 1.0, clear),
      ] {
      guard decode_packet(bytes).cmds
        is [
          PushClip(_, _, _, _, _),
          PushClip(_, top, _, h, _),
          DrawShape(_, _, _, _, anchor, _, _, _),
          PopClip,
          PopClip,
        ] else {
        fail("unexpected commands")
      }
      assert_true(
        top + h >= anchor.to_int() + (ink * zoom).ceil().to_int(),
        msg="zoom \{zoom}: clip ends at \{top + h}",
      )
    }
  }
}

///|
test "glyphs larger than their box are clipped to the box" {
  // The box shows 10 pt; the glyphs, twice that, do not fit and get no extra row.
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(128.0, 128.0))
  let text = scene.create_text(
    2UL,
    { ..cull_fixed(100.0, 20.0), overflow: Clip, },
    "gyjp",
    TextStyle::default(),
  )
  scene.set_root_node(root) |> ignore
  scene.append_child(root, text) |> ignore
  scene.layout(128.0, 128.0, DeterministicMetricsShaper::new())
  scene.set_node_zoom(root, 2.0, 0.0, 0.0) |> ignore
  scene.set_node_transform(
    text,
    {
      ..TransformStyle::default(),
      scale_x: 0.25,
      scale_y: 0.25,
      pivot_x: 0.0,
      pivot_y: 0.0,
    },
    [],
  )
  |> ignore
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let bytes = scene.encode_presented(
    128.0,
    128.0,
    1.0,
    @nb.Color::transparent(),
  )
  guard decode_packet(bytes).cmds is [PushClip(_, 0, _, h, _), ..] else {
    fail("unexpected commands")
  }
  assert_eq(h, 10)
}
