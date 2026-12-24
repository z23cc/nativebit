///|
test "an inset ring stays over opaque rows and inside the rounded viewport" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let target = @macos_host.OffscreenTarget::new(app, 64, 64)
  defer target.destroy()
  let scene = @engine.Scene::new()
  let size = @engine.LayoutStyle::default().with_w(Pt(64)).with_h(Pt(64))
  let root = scene.create_box(1UL, { ..size, overflow: Clip, }, paint={
    ..@engine.PaintStyle::default(),
    radius: @nb.Corners::all(12),
  })
  let row = scene.create_box(2UL, { ..size.with_h(Pt(96)), flex_shrink: 0, }, paint={
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(0, 0, 255),
  })
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, row))
  assert_true(
    scene.set_control_flags(
      root,
      @engine.ctrl_clip_rounded | @engine.ctrl_focusable,
    ),
  )
  assert_true(
    scene.set_style_deltas(root, [
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          3,
          @nb.Color::rgb(255, 0, 0),
          offset_pt=-3,
        ),
      },
    ]),
  )
  scene.layout(64, 64, @engine.DeterministicMetricsShaper::new())
  assert_true(scene.focus_id(root, 64, 64))
  for offset in [0.0F, 12.0F] {
    scene.set_scroll_offset(root, 0, offset)
    let (base, side, _) = scene.encode_ext(
      64,
      64,
      1,
      @nb.Color::transparent(),
      @engine.host_cap_rounded_clip,
    )
    assert_eq(target.submit_packet_ext(base, side), Accepted)
    assert_eq(target.read_pixel(32, 1), @nb.Color::rgb(255, 0, 0))
    assert_eq(target.read_pixel(32, 32), @nb.Color::rgb(0, 0, 255))
    assert_eq(target.read_pixel(0, 0).a(), 0)
  }
}
