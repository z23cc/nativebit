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
