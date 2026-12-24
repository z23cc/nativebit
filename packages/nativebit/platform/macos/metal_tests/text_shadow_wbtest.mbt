///|
test "Metal composes two shadow colors behind one glyph pass and clips the result" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let target = @macos_host.OffscreenTarget::new(app, 200, 160)
  defer target.destroy()
  let scene = @engine.Scene::new()
  let layout = @engine.LayoutStyle::default().with_w(Pt(200)).with_h(Pt(160))
  let text = scene.create_text(
    1UL,
    layout,
    "MM",
    ink_style(@nb.Color::rgb(0, 0, 0)),
  )
  assert_true(scene.set_root_node(text))
  scene.layout(200, 160, @macos_host.MacosTextShaper::new(app))
  let red_shadow = @engine.Shadow::new(
    @nb.Color::rgb(255, 0, 0),
    offset_y_pt=50,
  )
  let blue_shadow = @engine.Shadow::new(
    @nb.Color::rgb(0, 0, 255),
    offset_y_pt=50,
    blur_pt=2,
  )
  assert_true(
    scene.set_text_shadows(text, [red_shadow], runs=[
      (@engine.TextRun::new(1, 2), [blue_shadow]),
    ]),
  )
  let (base, side, caps) = scene.encode_ext(200, 160, 1, ink_white, app.caps())
  assert_eq(caps, @engine.host_cap_visual)
  assert_eq(target.submit_packet_ext(base, side), Accepted)
  let p = target.read_all_rgba()
  let mut red = 0
  let mut blue = 0
  for i in 10000..<20000 {
    if p[i * 4].to_int() > p[i * 4 + 2].to_int() + 20 {
      red += 1
    }
    if p[i * 4 + 2].to_int() > p[i * 4].to_int() + 20 {
      blue += 1
    }
  }
  assert_true(red > 30 && blue > 30)
}
