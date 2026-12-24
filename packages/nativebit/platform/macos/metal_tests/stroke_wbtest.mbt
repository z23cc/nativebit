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
