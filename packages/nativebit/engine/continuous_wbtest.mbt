///|
test "smoothing follows the box, its shadow and its rounded child clip" {
  let s = Scene::new()
  let id = s.create_box(1UL, { ..cull_fixed(80, 80), overflow: Clip, }, paint={
    ..cull_fill(),
    radius: @nb.Corners::all(40),
    shadows: [Shadow::new(@nb.Color::rgb(1, 2, 3), spread_pt=3)],
  })
  assert_true(s.set_root_node(id))
  assert_true(
    s.append_child(id, s.create_box(2UL, cull_fixed(80, 80), paint=cull_fill())),
  )
  assert_true(s.set_control_flags(id, ctrl_clip_rounded))
  assert_true(s.set_corner_smoothing(id, 2))
  s.layout(80, 80, DeterministicMetricsShaper::new())
  let frame = caps => s.encode_ext(80, 80, 1, @nb.Color::transparent(), caps)
  let (base, side, caps) = frame(host_cap_all)
  let header = decode_sidecar_ext(base, side, caps).1.unwrap().header
  assert_eq(header.flags, 3U)
  let start = side.length() - 96
  for i in 0..<3 {
    assert_eq(pkt_read_u32_le(side, start + i * 32 + 4), 2U)
    assert_eq(
      pkt_read_u32_le(side, start + i * 32 + 20),
      1.0F.reinterpret_as_uint(),
    )
  }
  side.unsafe_write_uint32_le(start + 20, 0x7fc00000U)
  try ignore(decode_sidecar_ext(base, side, caps)) catch {
    InvalidEntryPayload(_) => ()
    _ => fail("wrong classification")
  } noraise {
    _ => fail("accepted NaN smoothing")
  }
  let before = frame(host_cap_all ^ host_cap_visual)
  assert_true(s.set_corner_smoothing(id, 0))
  assert_eq(frame(host_cap_all).2, before.2)
}

///|
test "continuous clip keeps the diagonal until the corner reaches the midpoint" {
  for v in [0.0F, 0.6F, 1.0F] {
    let inside = x => {
      point_in_rounded_rect(x, x, 0, 0, 80, 80, 20, 20, 20, 20, smoothing=v)
    }
    assert_false(inside(5.85))
    assert_true(inside(5.86))
  }
  assert_false(point_in_rounded_rect(9, 9, 0, 0, 80, 80, 40, 40, 40, 40))
  assert_true(
    point_in_rounded_rect(9, 9, 0, 0, 80, 80, 40, 40, 40, 40, smoothing=1),
  )
}

///|
test "a rounded crossfade clips a turned picture in it" {
  let s = Scene::new()
  let root = s.create_box(1UL, cull_fixed(80, 80))
  let face = s.create_box(2UL, cull_fixed(80, 80), paint=cull_fill())
  let picture = s.create_box(3UL, cull_fixed(40, 40))
  assert_true(s.set_root_node(root))
  assert_true(s.append_child(root, face))
  assert_true(s.append_child(face, picture))
  assert_true(
    s.set_node_surface(
      picture,
      Some({
        surface: { id: 3U, gen: 1U, },
        fit: Stretch,
        straight_alpha: false,
      }),
    ),
  )
  assert_true(
    s.set_node_transform(
      picture,
      { ..TransformStyle::default(), rotate: 30, },
      [],
    ),
  )
  s.layout(80, 80, DeterministicMetricsShaper::new())
  s.sync_spring_targets(0UL)
  s.evaluate_springs_and_xforms(0UL) |> ignore
  let rect = s.rects[face.idx]
  let draw : Map[Int32, Projection] = Map([])
  draw[face.idx] = {
    rect,
    alpha: 1,
    clip: false,
    stack: Some({
      faces: [{ id: face, rect, alpha: 1, }],
      radius: @nb.Corners::all(20),
      mode: Fit,
      clip: true,
    }),
    corners: None,
  }
  let (base, side, _) = s.encode_pass(
    80,
    80,
    1,
    @nb.Color::transparent(),
    host_cap_all,
    Map([]),
    sidecar => GlidePass::{ sidecar, draw, trailing: Map([]), },
  )
  let entries = decode_sidecar_ext(base, side, host_cap_all).1.unwrap().entries
  assert_true(
    entries
    is [
      RoundedClip(0U, _, _, _, _, 20, 20, 20, 20),
      Turn(_, _),
      SurfaceQuad(_, 3U, 1U, _, _),
    ],
  )
}
