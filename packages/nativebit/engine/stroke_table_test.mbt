///|
/// Lines, a box with a filled border, lines again and a filled text, in that order.
fn mixed_table_scene() -> @engine.Scene {
  let (scene, root, _) = direct_ext_scene()
  let sized = @engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(40))
  let fill = @engine.BoxFill::gradient(Linear(90, fill_pair()))
  let above = scene.create_box(5UL, sized)
  let framed = scene.create_box(6UL, { ..sized, border_width: 4, }, paint={
    ..@engine.PaintStyle::default(),
    border_color: fill_blue,
    fill: fill.on_border(),
  })
  let below = scene.create_box(7UL, sized)
  let text = scene.create_text(
    8UL,
    sized,
    "ink",
    @engine.TextStyle::default(),
    paint={ ..@engine.PaintStyle::default(), fill: fill.on_text(), },
  )
  scene.replace_children(root, [above, framed, below, text]) |> ignore
  scene.set_strokes(above, stroke_edge()) |> ignore
  scene.set_strokes(below, stroke_edge()) |> ignore
  scene
}

///|
test "strokes and fills of borders and text share one table in the order of the frame" {
  let kinds = (caps : UInt32) => {
    let (base, side, _) = fill_frame(mixed_table_scene(), caps~)
    let (_, ext) = @engine.decode_sidecar_ext(base, side, caps)
    ext.unwrap().entries.map(entry => {
      match entry {
        Strokes(_, _, run) => {
          assert_eq(run.strokes().length(), 2)
          "strokes"
        }
        FillBorder(_, _, stops) => {
          assert_eq(stops.length(), 2)
          "border"
        }
        FillText(_, _, stops) => {
          assert_eq(stops.length(), 2)
          "text"
        }
        _ => fail("another entry")
      }
    })
  }
  let ink = @engine.host_cap_box_fill | @engine.host_cap_ink_fill
  assert_eq(kinds(@engine.host_cap_all), [
    "strokes", "border", "strokes", "text",
  ])
  assert_eq(kinds(ink), ["border", "text"])
  assert_eq(kinds(@engine.host_cap_strokes), ["strokes", "strokes"])
  let (base, side, _) = fill_frame(mixed_table_scene())
  // Two records, two stops, two records, two stops, and where each entry finds its own.
  assert_eq(read_u32_le(side, 28), 36U)
  assert_eq([0, 1, 2, 3].map(i => read_u32_le(side, 32 + 48 * i + 12)), [
    0U, 16U, 18U, 34U,
  ])
  for old in [ink, @engine.host_cap_strokes] {
    let refused = try
      @engine.decode_sidecar_ext(base, side, old) |> ignore
    catch {
      UnsupportedCaps(_, _) => true
      _ => false
    } noraise {
      _ => false
    }
    assert_true(refused)
  }
}
