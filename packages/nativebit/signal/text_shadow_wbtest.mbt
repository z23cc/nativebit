///|
test "binding text shadows installs the surface extension even without pictures" {
  let d = SceneDriver::new(Graph::new(), viewport_w=300, viewport_h=200)
  let root = d.mount_root(1UL).unwrap()
  d.set_surface_host(Some(SurfaceHost::new(@engine.MockPixelPort::new())))
  let title = NodeHandle::text(root.scope(), d.scene(), 2UL, "Light and shade")
  assert_true(root.append(title))
  assert_true(
    d.bind_text_shadows(title, () => {
      [@engine.Shadow::new(@nb.Color::rgb(20, 40, 200), offset_y_pt=2)]
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(
    d.frame_ext(
      shaper,
      viewport_w=300,
      viewport_h=200,
      clear_color=@nb.Color::transparent(),
    )
    is Staged(Accepted),
  )
  assert_eq(d.workbench.unwrap().accepted_caps, @engine.host_cap_visual)
}
