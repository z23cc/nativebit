///|
let ink_white : @nb.Color = @nb.Color::rgb(255, 255, 255)

///|
/// A paragraph of 160 pt in the top left of 200 x 160 pt, drawn by Metal at two pixels for a
/// point, and the box of its node in pixels.
fn ink_paragraph(
  app : @macos_host.AppContext,
  text : String,
  style : @engine.TextStyle,
  fill : @engine.BoxFill,
  zoom~ : Float = 1,
) -> (FixedArray[Byte], (Double, Double)) raise {
  let scene = @engine.Scene::new()
  let sized = @engine.LayoutStyle::default()
  let root = scene.create_box(1UL, sized.with_w(Pt(200)).with_h(Pt(160)))
  let id = scene.create_text(2UL, sized.with_w(Pt(160)), text, style, paint={
    ..@engine.PaintStyle::default(),
    fill,
  })
  scene.set_root_node(root) |> ignore
  scene.append_child(root, id) |> ignore
  scene.set_node_transform(
    id,
    {
      ..@engine.TransformStyle::default(),
      scale_x: zoom,
      scale_y: zoom,
      pivot_x: 0,
      pivot_y: 0,
      zooms_text: true,
    },
    [],
  )
  |> ignore
  scene.layout(200, 160, @macos_host.MacosTextShaper::new(app))
  scene.evaluate_springs_and_xforms(0UL) |> ignore
  let (base, side, _) = scene.encode_ext(200, 160, 2, ink_white, 31U)
  assert_eq(side.length() > 0, !fill.is_none())
  let target = @macos_host.OffscreenTarget::new(app, 400, 320)
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let pixels = target.read_all_rgba()
  target.destroy()
  let r = scene.layout_rect(id).unwrap()
  (
    pixels,
    ((r.w * zoom * 2).round().to_double(), (r.h * zoom * 2).round().to_double()),
  )
}

///|
fn ink_style(color : @nb.Color) -> @engine.TextStyle {
  @engine.TextStyle::{
    ..@engine.TextStyle::default(),
    font_size_pt: 30,
    wrap: true,
    color,
  }.with_format(weight=Bold)
}

///|
test "Metal draws text under a fill of one colour as flat text in that colour" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let black = @nb.Color::rgb(0, 0, 0)
  // A dark, a middle and a light colour have three different text gammas.
  for
    color in [
      @nb.Color::rgb(20, 40, 120),
      @nb.Color::rgb(40, 200, 90),
      @nb.Color::rgba(250, 230, 120, 140),
    ] {
    let one = @engine.BoxFill::gradient(
      Linear(90, [{ offset: 0, color, }, { offset: 1, color, }]),
    )
    let runs = [@engine.TextRun::colored(3, 8, @nb.Color::rgb(220, 30, 60))]
    let format = (style : @engine.TextStyle) => {
      style.with_format(max_lines=3, ellipsis=true).with_runs(runs)
    }
    // Two lines, an emoji, a range with its own colour, and an ellipsis on the third.
    let text = "ink 😀 own colour, and more of it than fits"
    let (flat, _) = ink_paragraph(
      app,
      text,
      format(ink_style(color)),
      @engine.BoxFill::none(),
    )
    let clear = @nb.Color::rgba(0, 0, 0, 0)
    for base in [clear, if color.a() == 255 { black } else { clear }] {
      let (filled, _) = ink_paragraph(
        app,
        text,
        format(ink_style(base)),
        one.on_text(),
      )
      let mut most = 0
      for i, b in filled {
        most = most.max((b.to_int() - flat[i].to_int()).abs())
      }
      assert_true(most <= 1, msg="off by \{most}")
    }
    assert_true(flat.iter().any(b => b.to_int() < 200))
  }
}

///|
test "Metal places a text gradient over the box of the node, on every line and zoomed" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let black = @nb.Color::rgb(0, 0, 0)
  let red = @nb.Color::rgb(255, 0, 0)
  let blue = @nb.Color::rgb(0, 0, 255)
  let ramp : Array[@nb.Stop] = [
    { offset: 0, color: red, },
    { offset: 1, color: blue, },
  ]
  let text = "HEHE HEHE HE"
  for zoom in [(1.0 : Float), 1.25] {
    let (flat, (w, h)) = ink_paragraph(
      app,
      text,
      ink_style(black),
      @engine.BoxFill::none(),
      zoom~,
    )
    for angle in [90.0, 180.0] {
      let (pixels, _) = ink_paragraph(
        app,
        text,
        ink_style(black),
        @engine.BoxFill::gradient(Linear(angle, ramp)).on_text(),
        zoom~,
      )
      let rows : Map[Int32, Int32] = Map([])
      for y in 0..<320 {
        for x in 0..<400 {
          let at = 4 * (400 * y + x)
          // Where flat black text covers all of a pixel, the fill is all there is.
          guard flat[at].to_int() == 0 else { continue }
          let t = if angle == 90 {
            (x.to_double() + 0.5) / w
          } else {
            (y.to_double() + 0.5) / h
          }
          let want = (255.0 * t).round().to_int()
          assert_true(
            (pixels[at + 2].to_int() - want).abs() <= 2 &&
            (pixels[at].to_int() - (255 - want)).abs() <= 2 &&
            pixels[at + 1].to_int() == 0,
            msg="\{angle} at \{x}, \{y}: \{pixels[at + 2]} is not \{want}",
          )
          rows[y / 60] = rows.get_or_default(y / 60, 0) + 1
        }
      }
      assert_true(rows.length() >= 2 && rows.values().all(n => n > 100))
    }
  }
}

///|
test "Metal lays a fill over the border alone and refuses one it was not told of" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let target = @macos_host.OffscreenTarget::new(app, 336, 48)
  defer target.destroy()
  let (base, side) = metal_fill_packet()
  side.unsafe_write_uint32_le(12, 24U)
  for i in 0..<5 {
    side.unsafe_write_uint32_le(32 + 48 * i + 36, 1U)
  }
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let pixels = target.read_all_rgba()
  for i in 0..<4 {
    let left = 56 + 48 * i
    // Outside the corner, the body between the two sides, and the flat border of the plain box.
    p34_near(target.read_pixel(left, 8), (255, 255, 255))
    p34_near(target.read_pixel(left + 16, 24), (51, 102, 153))
    p34_near(target.read_pixel(9, 24), (0, 255, 0))
  }
  // A left to right gradient of 32 px, in the middle of the left, top and right side.
  for (x, y) in [(1, 16), (16, 1), (30, 16)] {
    let t = (x.to_double() + 0.5) / 32
    p34_near(
      target.read_pixel(56 + x, 8 + y),
      ((255.0 * (1 - t)).round().to_int(), 0, (255.0 * t).round().to_int()),
    )
  }
  // Half red over white in linear light: the border replaces the body, it does not cover it.
  p34_near(target.read_pixel(56 + 4 * 48 + 1, 24), (255, 187, 187), within=2)
  for (at, word) in [(12, 8U), (32 + 36, 2U), (32 + 40, 1U)] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(at, word)
    assert_eq(target.submit_packet_ext(base, bad), UnsupportedFeature)
  }
  // The bit on its own, with every fill back on a body.
  for i in 0..<5 {
    side.unsafe_write_uint32_le(32 + 48 * i + 36, 0U)
  }
  assert_true(target.submit_packet_ext(base, side) != Accepted)
  assert_eq(target.read_all_rgba(), pixels)
}
