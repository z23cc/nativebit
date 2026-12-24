///|
test "matrix edits repaint a cached picture without decoding it again or relayout" {
  let (f, _) = picture_fx()
  let amount = f.scope.signal((1.0 : Float))
  let node = f.ui.image(
    f.scope,
    f.root,
    () => Data("photo", widget_png),
    alt="Portrait",
    matrix=() => {
      @engine.PictureMatrix::new(
        brightness=0.75,
        contrast=0.5,
        grayscale=amount.get(),
      )
    },
  )
  f.picture_frames()
  let scene = f.scene()
  let child = scene.children_ids(node.id())[0]
  let original = scene.node_surface(child).unwrap()
  let layouts = f.driver.layout_runs()
  for v in [(0.5 : Float), 2.0, 0.0 / 0.0] {
    amount.set(v)
    f.picture_frames()
    assert_eq(scene.node_surface(child).unwrap(), original)
    assert_eq(f.driver.layout_runs(), layouts)
    let (base, side, caps) = scene.encode_ext(
      480,
      640,
      1,
      @nb.Color::rgb(0, 0, 0),
      @engine.host_cap_all,
    )
    let (_, ext) = @engine.decode_sidecar_ext(base, side, caps)
    guard ext.unwrap().entries is [PictureQuad(_, _, _, _, _, m)] else {
      fail("missing matrix")
    }
    assert_eq(m.grayscale, if v == 2 { 1 } else if v == 0.5 { 0.5 } else { 0 })
    let (_, _, need) = scene.encode_ext(
      480,
      640,
      1,
      @nb.Color::rgb(0, 0, 0),
      @engine.host_cap_offscreen_surface,
    )
    assert_eq(need, @engine.host_cap_offscreen_surface)
  }
}
