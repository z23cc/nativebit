///|
test "app family survives paragraph and run packing, and max lines saturates independently" {
  let family : FontFamily = App({ slot: 255U, })
  for f in [Ui, Mono, family] {
    let style = ten_pt().with_format(family=f, max_lines=16777215)
    assert_eq(style.format.family(), f)
    assert_eq(style.format.max_lines(), 65535)
    assert_eq(style.with_family(family).with_family(f), style)
    assert_eq(style.with_format(max_lines=-1).format.max_lines(), 0)
  }
  let runs = [
    TextRun::new(0, 1, weight=Bold),
    TextRun::new(1, 2, family=Ui),
    TextRun::new(2, 3, family=App({ slot: 2U, })),
    TextRun::new(3, 4, family=Mono),
  ]
  let style = ten_pt().with_format(family~, max_lines=13)
  let w = StyledText::new("abcd", style, 100, runs~).packed()
  assert_eq([w[0], w[1], w[4], w[9], w[14], w[19]], [
    0xFF0000U, 13U, 0xFF0003U, 0U, 0x20000U, 8U,
  ])
}

///|
test "changing only an app family reshapes while replay retains Ui metrics" {
  let port = StylePort::new()
  let a : FontFamily = App({ slot: 1U, })
  let b : FontFamily = App({ slot: 2U, })
  let (scene, id) = style_scene("ab", ten_pt().with_family(a))
  style_frame(scene, port)
  let width = scene.shaped_of(id).unwrap().width_pt
  assert_eq(width, styled_shape("ab", ten_pt(), 100).width_pt)
  scene.set_text_style(id, ten_pt().with_family(b)) |> ignore
  style_frame(scene, port)
  for f in [a, b] {
    scene.set_text_runs(id, Some([TextRun::new(0, 2, family=f)])) |> ignore
    style_frame(scene, port)
  }
  assert_eq(port.reuse, [Some(0U), Some(0U), Some(0U), Some(0U)])
}
