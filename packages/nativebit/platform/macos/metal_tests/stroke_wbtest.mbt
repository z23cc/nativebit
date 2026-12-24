///|
/// The strokes of the pixel tests; `bench/web/render.mjs` and `test_win_render_dwrite.cpp` have the
/// same.
fn metal_strokes() -> Array[@engine.Stroke] {
  let blue = @nb.Color::rgb(0, 0, 255)
  [
    @engine.Stroke::curve(10, 14, 50, 14, 50, 58, 80, 58, width=3, color=blue),
    @engine.Stroke::line(80, 58, 89, 58, width=10, color=blue).tapered(0),
    @engine.Stroke::curve(
      10,
      62,
      10,
      40,
      24,
      30,
      40,
      40,
      width=2,
      color=@nb.Color::rgb(0, 255, 0),
    ).tapered(9),
    @engine.Stroke::line(50, 8, 86, 8, width=4, color=@nb.Color::rgb(255, 0, 0)).dashed(
      6,
      5,
      phase=2,
    ),
    @engine.Stroke::curve(
      66,
      26,
      78,
      20,
      90,
      24,
      86,
      36,
      width=8,
      color=@nb.Color::rgb(0, 255, 0),
    ).round_ends(),
  ]
}

///|
/// The scene of one node with `strokes`, drawn at `zoom` with its corner at `(x, y)`.
fn metal_stroke_frame(
  strokes : Array[@engine.Stroke],
  zoom : Double,
  x : Double,
  y : Double,
  caps~ : UInt32 = @engine.host_cap_all,
  opacity~ : Float = 1,
) -> (FixedArray[Byte], FixedArray[Byte]) raise {
  let scene = @engine.Scene::new()
  let root = scene.create_box(
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(96)).with_h(Pt(72)),
    paint={ ..@engine.PaintStyle::default(), opacity, },
  )
  scene.set_root_node(root) |> ignore
  scene.layout(96, 72, @engine.DeterministicMetricsShaper::new())
  scene.set_node_zoom(root, zoom, x, y) |> ignore
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  scene.set_strokes(root, strokes) |> ignore
  let (base, side, _) = scene.encode_ext(
    96,
    72,
    1,
    @nb.Color::rgb(255, 255, 255),
    caps,
  )
  (base, side)
}

///|
/// What the middle of the pixel shows: `None` near an edge, where it is a mix.
fn metal_stroke_want(
  samples : Array[Array[(Double, Double, Double, Double)]],
  strokes : Array[@engine.Stroke],
  zoom : Double,
  x : Double,
  y : Double,
) -> @nb.Color? {
  let mut want : @nb.Color? = Some(@nb.Color::rgb(255, 255, 255))
  for n, s in strokes {
    let points = samples[n]
    let mut best = 1.0e9
    let mut near = 0
    for i, p in points {
      let d = @math.hypot(p.0 - x, p.1 - y) - p.2
      if d < best {
        best = d
        near = i
      }
    }
    // The circles of a taper reach a little over its slanted sides.
    let margin = 1.0 + 0.08 * (s.width - s.end_width).abs() * zoom
    if best > margin {
      continue
    }
    if best > -margin || (!s.round && (near < 18 || near > 582)) {
      want = None
      continue
    }
    if s.dash > 0.0 {
      let period = s.dash + s.gap
      let u = (points[near].3 + s.phase) % period
      let edge = u.min((u - s.dash).abs()).min(period - u) * zoom
      if edge < 1.2 {
        want = None
        continue
      }
      if u > s.dash {
        continue
      }
    }
    want = Some(s.color)
  }
  want
}

///|
test "Metal draws strokes where the curve is, at every zoom" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  let strokes = metal_strokes()
  for
    (zoom, x, y) in [
      (1.0, 0.0, 0.0),
      (0.25, 20, 10),
      (8, -300, -200),
      (8, -560, -400),
      (8, -400, -20),
    ] {
    let (base, side) = metal_stroke_frame(strokes, zoom, x, y)
    assert_eq(target.submit_packet_ext(base, side), Accepted)
    let samples = strokes.map(s => {
      let mut along = 0.0
      let mut last = s.point_at(0)
      Array::makei(601, i => {
        let t = i.to_double() / 600.0
        let p = s.point_at(t)
        along += @math.hypot(p.0 - last.0, p.1 - last.1)
        last = p
        let half = 0.5 * (s.width + (s.end_width - s.width) * t) * zoom
        (
          p.0 * zoom + x,
          p.1 * zoom + y,
          if s.width == s.end_width {
            half.max(0.5)
          } else {
            half
          },
          along,
        )
      })
    })
    let mut inside = 0
    let mut ink = 0
    for py in 0..<72 {
      for px in 0..<96 {
        let got = target.read_pixel(px, py)
        if got != @nb.Color::rgb(255, 255, 255) {
          ink += 1
        }
        guard metal_stroke_want(
            samples,
            strokes,
            zoom,
            px.to_double() + 0.5,
            py.to_double() + 0.5,
          )
          is Some(want) else {
          continue
        }
        if want != @nb.Color::rgb(255, 255, 255) {
          inside += 1
        }
        p34_near(got, (want.r(), want.g(), want.b()), within=2)
      }
    }
    assert_true(ink > 20 && (zoom < 1 || inside > 20))
  }
  target.destroy()
  app.destroy()
}

///|
test "Metal covers the seam of two strokes once, smooths ends, and dashes evenly" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  let half = @nb.Color::rgba(0, 0, 0, 128)
  let line = (x0 : Double, x1 : Double) => {
    @engine.Stroke::line(x0, 20, x1, 20, width=8, color=half)
  }
  let draw = (strokes : Array[@engine.Stroke], opacity : Float) => {
    let (base, side) = metal_stroke_frame(strokes, 1, 0, 0, opacity~)
    assert_eq(target.submit_packet_ext(base, side), Accepted)
  }
  // The seam lies in the middle of a pixel. Every pixel is the same translucent grey.
  draw([line(10, 40.5), line(40.5, 80)], 1)
  let grey = target.read_pixel(20, 20)
  p34_near(grey, (187, 187, 187), within=2)
  for x in 11..<79 {
    assert_eq(target.read_pixel(x, 20), grey)
  }
  // An end in the middle of a pixel covers half of it, a width between pixels too.
  draw([line(10.5, 40)], 1)
  p34_near(target.read_pixel(10, 20), (225, 225, 225), within=2)
  // The opacity of the node counts once.
  draw([line(10, 40)], 0.5)
  p34_near(target.read_pixel(20, 20), (225, 225, 225), within=2)
  // Three of eight pixels, and half a pixel at both ends of a shifted dash.
  let black = @nb.Color::rgb(0, 0, 0)
  let rule = @engine.Stroke::line(8, 20, 88, 20, width=2, color=black)
  draw([rule.dashed(3, 5)], 1)
  for x in 9..<87 {
    let want = if (x - 8) % 8 < 3 { 0 } else { 255 }
    p34_near(target.read_pixel(x, 20), (want, want, want), within=2)
  }
  draw([rule.dashed(3, 5, phase=0.5)], 1)
  p34_near(target.read_pixel(18, 20), (188, 188, 188), within=2)
  p34_near(target.read_pixel(15, 20), (188, 188, 188), within=2)
  target.destroy()
  app.destroy()
}

///|
test "Metal refuses broken strokes for good and repaints a moved control point" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  let strokes = metal_strokes()
  let (base, side) = metal_stroke_frame(strokes, 1, 0, 0)
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let accepted = target.read_all_rgba()
  let nan = 0x7fc00000U
  let minus = 0xbf800000U
  for
    (word, bits) in [
      (10, 0U),
      (10, 6U),
      (10, 65537U),
      (10, 0xffffffffU),
      (11, 1U),
      (12, nan),
      (14, 0U),
      (15, minus),
      (16, 65536U),
      (17, 1U),
      (19, 1U),
      (20, nan),
      (23, 0x501502f9U),
      (27, 0x7f800000U),
      (28, minus),
      (29, nan),
      (30, 0x3f800000U),
      (32, 0x3f800000U),
      (34, 5U),
      (50, 4U),
      (82, 4U),
      (35, 1U),
      (78, minus),
      (79, 0U),
      (80, 0x41800000U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(word * 4, bits)
    assert_eq(
      target.submit_packet_ext(base, bad),
      UnsupportedFeature,
      msg="word \{word}",
    )
  }
  assert_eq(target.read_all_rgba(), accepted)
  let moved = side.copy()
  moved.unsafe_write_uint32_le(23 * 4, (30.0 : Float).reinterpret_as_uint())
  assert_eq(target.submit_packet_ext(base, moved), Accepted)
  assert_true(target.read_all_rgba() != accepted)
  target.destroy()
  app.destroy()
}

///|
/// The shapes a stroke can have at scale 1, black. `render.mjs` and `test_win_render_dwrite.cpp` go
/// through the same rows, which `check_wire_abi_parity.py` compares: add one to all three.
///
/// Eight coordinates, the width at both ends, dash, gap, phase, and 1 for round ends. Then what is
/// seen: the first and last column and row with ink (left, top, right, bottom), how many pixels are
/// black at least, and how many have ink at most.
let stroke_shapes : Array[(String, Array[Double])] = [
  // stroke shapes begin
  (
    "loop",
    [48, 50, 18, 14, 78, 14, 48, 50, 8, 8, 0, 0, 0, 0, 34, 18, 61, 53, 416, 630],
  ),
  (
    "tapered loop",
    [48, 50, 18, 14, 78, 14, 48, 50, 8, 0, 0, 0, 0, 0, 35, 20, 58, 53, 189, 359],
  ),
  (
    "narrow bend",
    [
      40, 55, 40, -245, 50, -45, 50, 55, 4, 4, 0, 0, 0, 0, 37, 0, 52, 55, 294, 546,
    ],
  ),
  (
    "flat line",
    [
      20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 0, 18, 23, 72, 46,
      494, 723,
    ],
  ),
  (
    "round line",
    [
      20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 0, 0, 0, 1, 13, 23, 77, 46,
      589, 852,
    ],
  ),
  (
    "one long dash",
    [
      20.5, 30.5, 37, 33.5, 54, 37, 70.5, 40, 12, 12, 1000, 1, 0, 0, 18, 23, 72,
      46, 494, 721,
    ],
  ),
  (
    "flat point",
    [
      40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 0, 0, 0, 0,
      0, 0, 0,
    ],
  ),
  (
    "round point",
    [
      40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 40.5, 30.5, 12, 12, 0, 0, 0, 1, 33, 23,
      47, 37, 87, 147,
    ],
  ),
  (
    "short head",
    [
      30, 30, 31, 30.5, 32, 31.5, 33, 32, 30, 0, 0, 0, 0, 0, 22, 15, 38, 44, 30,
      100,
    ],
  ),
  // stroke shapes end
]

///|
test "Metal colours what the engine says a stroke covers, and nothing else" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  for item in stroke_shapes {
    let (name, v) = item
    let line = @engine.Stroke::curve(
      v[0],
      v[1],
      v[2],
      v[3],
      v[4],
      v[5],
      v[6],
      v[7],
      width=v[8],
      color=@nb.Color::rgb(0, 0, 0),
    )
    let line = if v[8] == v[9] { line } else { line.tapered(v[9]) }
    let line = if v[10] > 0 {
      line.dashed(v[10], v[11], phase=v[12])
    } else {
      line
    }
    let s = if v[13] == 1 { line.round_ends() } else { line }
    let (base, side) = metal_stroke_frame([s], 1, 0, 0)
    assert_eq(target.submit_packet_ext(base, side), Accepted)
    let mut black = 0
    let mut ink = 0
    let mut left = 96
    let mut top = 72
    let mut right = -1
    let mut bottom = -1
    for y in 0..<72 {
      for x in 0..<96 {
        let got = target.read_pixel(x, y).r()
        let away = s.distance(x.to_double() + 0.5, y.to_double() + 0.5)
        if got < 250 {
          ink += 1
          left = left.min(x)
          top = top.min(y)
          right = right.max(x)
          bottom = bottom.max(y)
          if away > 1.0 {
            fail("\{name}: (\{x}, \{y}) is \{got}, \{away} px from the stroke")
          }
          assert_eq(
            @engine.hit_strokes(
              [s],
              x.to_double() + 0.5,
              y.to_double() + 0.5,
              reach=1,
            ),
            Some(0),
          )
        }
        if got == 0 {
          black += 1
          assert_true(away == 0)
        }
      }
    }
    assert_true(
      black.to_double() >= v[18] && ink.to_double() <= v[19],
      msg=name,
    )
    if ink > 0 {
      assert_true(
        left.to_double() >= v[14] &&
        top.to_double() >= v[15] &&
        right.to_double() <= v[16] &&
        bottom.to_double() <= v[17],
        msg=name,
      )
    }
  }
  target.destroy()
  app.destroy()
}

///|
test "Metal draws the same dashes for a line in one piece and in two, stretched too" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  let black = @nb.Color::rgb(0, 0, 0)
  for scale in [((2 : Float), (1 : Float)), (2, 2), (1, 3), (0.5, 1)] {
    let scene = @engine.Scene::new()
    let root = scene.create_box(
      1UL,
      @engine.LayoutStyle::default().with_w(Pt(96)).with_h(Pt(72)),
    )
    scene.set_root_node(root) |> ignore
    scene.layout(96, 72, @engine.DeterministicMetricsShaper::new())
    scene.set_node_transform(
      root,
      {
        ..@engine.TransformStyle::default(),
        scale_x: scale.0,
        scale_y: scale.1,
        pivot_x: 0,
        pivot_y: 0,
      },
      [],
    )
    |> ignore
    scene.evaluate_springs_and_xforms(0UL) |> ignore
    let line = (a : Double, b : Double) => {
      @engine.Stroke::line(a, 20, b, 20, width=4, color=black)
    }
    let row = (pieces : Array[@engine.Stroke]) => {
      scene.set_strokes(root, @engine.dash_route(pieces, 6, 4)) |> ignore
      let (base, side, _) = scene.encode_ext(
        96,
        72,
        1,
        @nb.Color::rgb(255, 255, 255),
        @engine.host_cap_all,
      )
      assert_eq(target.submit_packet_ext(base, side), Accepted)
      let y = ((20.0 : Float) * scale.1).to_int()
      Array::makei(96, x => target.read_pixel(x, y).r())
    }
    let whole = row([line(0, 40)])
    let parts = row([line(0, 15), line(15, 32), line(32, 40)])
    let sx = scale.0.to_double()
    for x in 0..<96 {
      assert_true((whole[x] - parts[x]).abs() <= 2)
      let u = (x.to_double() + 0.5) / sx
      let edge = (u % 10).min((u % 10 - 6).abs()).min(10 - u % 10) * sx
      if edge >= 0.5 {
        assert_eq(whole[x], if u < 40 && u % 10 < 6 { 0 } else { 255 })
      }
    }
  }
  target.destroy()
  app.destroy()
}

///|
test "Metal takes the largest frame of strokes, and refuses a larger one for good" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 96, 72)
  let black = @nb.Color::rgb(0, 0, 0)
  let n = @engine.max_frame_strokes
  let lines = Array::make(
    n + 1,
    @engine.Stroke::line(1, -50, 4, -50, width=1, color=black),
  )
  lines[n - 1] = @engine.Stroke::line(10, 30, 90, 30, width=4, color=black)
  lines[n] = @engine.Stroke::line(10, 50, 90, 50, width=4, color=black)
  let (base, side) = metal_stroke_frame(lines, 1, 0, 0)
  assert_eq(side.length(), 32 + 4 * 48 + n * 64)
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  assert_eq(target.read_pixel(40, 30), black)
  assert_eq(target.read_pixel(40, 50), @nb.Color::rgb(255, 255, 255))
  target.destroy()
  app.destroy()
}

///|
/// Strokes, a box with a filled border, strokes again and a filled text, one under the other. Only
/// the part `only` has any paint, or all of them.
fn mixed_table_frame(
  app : @macos_host.AppContext,
  only : Int32?,
) -> (FixedArray[Byte], FixedArray[Byte]) raise {
  let scene = @engine.Scene::new()
  let sized = @engine.LayoutStyle::default().with_w(Pt(96))
  let root = scene.create_box(1UL, {
    ..sized.with_h(Pt(120)),
    direction: Column,
  })
  scene.set_root_node(root) |> ignore
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let clear = @nb.Color::transparent()
  let shown = (i : Int32) => only.map_or(true, part => part == i)
  let ramp = @engine.BoxFill::gradient(
    Linear(90, [{ offset: 0, color: red, }, { offset: 1, color: blue, }]),
  )
  let fill = (i : Int32, fill : @engine.BoxFill) => {
    if shown(i) {
      fill
    } else {
      @engine.BoxFill::none()
    }
  }
  let above = scene.create_box(2UL, sized.with_h(Pt(20)))
  let framed = scene.create_box(
    3UL,
    { ..sized.with_h(Pt(30)), border_width: 4, },
    paint={
      ..@engine.PaintStyle::default(),
      border_color: clear,
      fill: fill(1, ramp.on_border()),
    },
  )
  let below = scene.create_box(4UL, sized.with_h(Pt(20)))
  let text = scene.create_text(
    5UL,
    sized,
    "ink",
    { ..@engine.TextStyle::default(), font_size_pt: 30, color: clear, }.with_format(
      weight=Bold,
    ),
    paint={ ..@engine.PaintStyle::default(), fill: fill(3, ramp.on_text()), },
  )
  for node in [above, framed, below, text] {
    scene.append_child(root, node) |> ignore
  }
  let line = (color : @nb.Color, up : Double) => {
    @engine.Stroke::curve(
      8,
      10,
      30,
      10 - up,
      60,
      10 + up,
      88,
      10,
      width=3,
      color~,
    )
  }
  if shown(0) {
    scene.set_strokes(above, [line(red, 6), line(blue, 2)]) |> ignore
  }
  if shown(2) {
    scene.set_strokes(below, [line(blue, -6)]) |> ignore
  }
  scene.layout(96, 120, @macos_host.MacosTextShaper::new(app))
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let white = @nb.Color::rgb(255, 255, 255)
  let (base, side, _) = scene.encode_ext(
    96, 120, 1, white, @engine.host_cap_all,
  )
  (base, side)
}

///|
test "Metal draws strokes, a filled border and a filled text from one table" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let target = @macos_host.OffscreenTarget::new(app, 96, 120)
  defer target.destroy()
  let draw = (only : Int32?) => {
    let (base, side) = mixed_table_frame(app, only)
    assert_eq(target.submit_packet_ext(base, side), Accepted)
    target.read_all_rgba()
  }
  // The parts do not touch, so together they are what each is alone.
  let want = FixedArray::make(96 * 120 * 4, b'\xff')
  for part in 0..<4 {
    let mut ink = 0
    for i, value in draw(Some(part)) {
      if value != b'\xff' {
        want[i] = value
        ink += 1
      }
    }
    assert_true(ink > 200, msg="part \{part} has \{ink}")
  }
  assert_eq(draw(None), want)
}
