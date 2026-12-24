///|
test "group opacity repaints the viewport without layout and ends at disposal" {
  let (d, root, port) = canvas_window()
  d.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let node = moving_card(root)
  let opacity = root.scope().signal((0.6 : Float))
  let ext = d.surface_ext()
  assert_true(
    ext.bind_group(node, () => {
      @engine.Group::new(opacity=opacity.get(), bottom_pt=8)
    }),
  )
  let draw = () => {
    assert_true(canvas_frame(d) is Staged(_))
    let packet = d.staged_ext_packet().unwrap()
    let (_, e) = @engine.decode_sidecar_ext(
      packet.base,
      packet.sidecar.unwrap(),
      @engine.host_cap_all,
    )
    guard e.unwrap().entries is [Group(_, p), FillQuad(_, _, _)] else {
      fail("missing group")
    }
    assert_eq((p[8], p[7]), (opacity.get(), 8))
  }
  draw()
  let layouts = d.layout_runs()
  opacity.set(0.5)
  draw()
  assert_eq(d.layout_runs(), layouts)
  let (_, foreign, _) = canvas_window()
  node.scope().dispose()
  for dead in [node, foreign] {
    assert_false(ext.bind_group(dead, () => @engine.Group::new()))
  }
}
