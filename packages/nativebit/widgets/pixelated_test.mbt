///|
test "device scale and turns choose one filter for plain and adjusted quads" {
  for
    (width, angle, nearest) in [
      (20, 0, false),
      (40, 0, false),
      (60, 0, true),
      (120, 0, true),
      (40, 45, false),
      (60, 90, true),
    ] {
    let (f, _) = picture_fx()
    let node = f.ui.image(
      f.scope,
      f.root,
      () => Data("photo", widget_png),
      alt="",
      pixelated=true,
      layout=@engine.LayoutStyle::default()
        .with_w(Pt(Float::from_int(width)))
        .with_h(Pt(Float::from_int(width))),
    )
    let scene = f.scene()
    if angle != 0 {
      ignore(
        scene.set_node_transform(
          node.id(),
          {
            ..@engine.TransformStyle::default(),
            rotate: Float::from_int(angle),
          },
          [],
        ),
      )
    }
    f.picture_frames()
    let id = scene.children_ids(node.id())[0]
    for i in 0..<3 {
      if i == 1 {
        ignore(
          scene.set_picture_matrix(id, @engine.PictureMatrix::new(contrast=2)),
        )
      }
      if i == 2 {
        scene.pixelated(id, None)
      }
      let (base, side, caps) = scene.encode_ext(
        480,
        640,
        1,
        @nb.Color::rgb(0, 0, 0),
        @engine.host_cap_all,
      )
      let (_, ext) = @engine.decode_sidecar_ext(base, side, caps)
      let bits = ext.unwrap().entries.filter_map(e => {
        match e {
          SurfaceQuad(_, _, _, _, flags) | PictureQuad(_, _, _, _, flags, _) =>
            Some(flags)
          _ => None
        }
      })
      assert_eq(bits, [if nearest && i != 2 { 0x300U } else { 0x100U }])
    }
  }
}
