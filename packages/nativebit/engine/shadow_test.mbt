///|
fn shadow_scene(layers : ReadOnlyArray[@engine.Shadow]) -> @engine.Scene {
  let (scene, root, _) = direct_ext_scene()
  let box = scene.create_box(
    32UL,
    @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(80)),
    paint={ ..@engine.PaintStyle::default(), bg: fill_blue, shadows: layers, },
  )
  scene.replace_children(root, [box]) |> ignore
  scene
}

///|
test "no shadow and a single ordinary shadow use exactly the base packet" {
  let scene = shadow_scene([])
  let one = shadow_scene([@engine.Shadow::new(fill_red, blur_pt=4)])
  let (empty, side, needs) = fill_frame(scene)
  let (single, extra, caps) = fill_frame(one)
  assert_eq((side.length(), needs), (0, 0U))
  assert_eq((extra.length(), caps), (0, 0U))
  assert_eq(empty.length(), single.length())
  assert_eq(@engine.decode_packet(single).quads[0].shadow, fill_red)
}

///|
test "four shadows in front-to-back order per group and per scale" {
  let scene = shadow_scene([
    @engine.Shadow::new(fill_blue, inset=true, spread_pt=2),
    @engine.Shadow::new(fill_red, blur_pt=1, spread_pt=-2),
    @engine.Shadow::new(fill_blue, spread_pt=8),
    @engine.Shadow::new(fill_red, inset=true, offset_x_pt=3),
    @engine.Shadow::new(fill_blue, spread_pt=900),
  ])
  let (base, side, need) = fill_frame(scene, scale=2)
  assert_eq(need, @engine.host_cap_shadow)
  let (packet, ext) = @engine.decode_sidecar_ext(base, side, need)
  assert_eq(ext.unwrap().entries, [
    ShadowLayer(1U, 16, false),
    ShadowLayer(2U, -4, false),
    ShadowLayer(4U, 0, true),
    ShadowLayer(5U, 4, true),
  ])
  assert_eq(packet.quads.length(), 5)
  assert_eq(packet.quads[1].shadow_blur, 2)
  assert_eq(packet.quads[2].fill, fill_blue)
  assert_eq(packet.quads[3].shadow_offset_x, 6)
  let (_, fallback, none) = fill_frame(scene, caps=0U)
  assert_eq((fallback.length(), none), (0, 0U))
  for off in [40, 44, 48] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(off, 0x7FC00000U)
    let mut refused = false
    try {
      let _ = @engine.decode_sidecar_ext(base, bad, need)
    } catch {
      InvalidEntryPayload(_) => refused = true
      _ => fail("wrong error")
    }
    assert_true(refused)
  }
}

///|
test "nonfinite shadow properties are sanitized before style comparison" {
  let nan = (0.0 : Float) / 0.0
  let inf = (1.0 : Float) / 0.0
  let sh = @engine.Shadow::new(
    fill_red,
    blur_pt=-4,
    offset_y_pt=nan,
    spread_pt=inf,
  )
  assert_eq(sh, @engine.Shadow::new(fill_red))
  let p = @engine.resolve_paint_props(
    None,
    [
      {
        mask: @engine.StateMask::hover(),
        patch: @engine.patch().shadows([sh]),
      },
    ],
    @engine.state_hover,
  )
  assert_eq(p.shadows, [sh])
}

///|
test "a lone shadow list selects extended encoding without any other effects" {
  let scene = shadow_scene([@engine.Shadow::new(fill_red, inset=true)])
  scene.prune_direct_ext()
  assert_true(scene.needs_ext_encode())
}
