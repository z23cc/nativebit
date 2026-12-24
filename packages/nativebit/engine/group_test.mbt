///|
test "group fades in snapped pixels clamp to half each side; nested groups flatten" {
  let (s, root, child) = direct_ext_scene()
  let inf : Float = 1.0 / 0.0
  let g = @engine.Group::new(
    opacity=0.5,
    left_pt=5,
    top_pt=inf,
    right_pt=500,
    bottom_pt=-6,
  )
  assert_true(s.set_group(child, g))
  let (base, side, caps) = fill_frame(s, scale=2)
  assert_eq(caps, @engine.host_cap_group)
  let (packet, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  guard decoded.unwrap().entries is [Group(ord, p)] else {
    fail("missing group")
  }
  assert_true(
    packet.cmds[ord.reinterpret_as_int()] is PushClip(0, 0, 160, 80, _),
  )
  assert_eq(p, [0, 0, 160, 80, 10, 0, 80, 0, 0.5, 0])
  assert_eq(packet.quads.length(), 1)
  for
    (i, bits) in [
      (0, 0x7FC00000U),
      (2, 0U),
      (5, 0x7F800000U),
      (6, 0x43000000U),
      (8, 0x40000000U),
      (9, 1U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(40 + i * 4, bits)
    let mut refused = false
    ignore(@engine.decode_sidecar_ext(base, bad, caps)) catch {
      InvalidEntryPayload(_) => refused = true
      _ => fail("wrong error")
    }
    assert_true(refused)
  }
  s.set_group(root, @engine.Group::new(top_pt=10)) |> ignore
  let (b, e, c) = fill_frame(s)
  let (_, d) = @engine.decode_sidecar_ext(b, e, c)
  guard d.unwrap().entries is [Group(_, fields)] else { fail("nested layer") }
  assert_eq(fields[5], 10)
}

///|
test "neutral group and missing capability add no packet bytes" {
  let (s, _, child) = direct_ext_scene()
  let (b, _, _) = fill_frame(s)
  for
    (g, c) in [
      (@engine.Group::new(left_pt=8), 0U),
      (@engine.Group::new(opacity=2), @engine.host_cap_all),
    ] {
    s.set_group(child, g) |> ignore
    let (base, side, caps) = fill_frame(s, caps=c)
    assert_eq((base.length(), side.length(), caps), (b.length(), 0, 0U))
  }
  assert_false(s.needs_ext_encode())
}

///|
test "the fifth visible group falls back to normal painting" {
  let (s, root, _) = direct_ext_scene()
  let cards = Array::makei(5, i => {
    let card = s.create_box(
      (30 + i).to_uint64(),
      @engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(20)),
      paint={ ..@engine.PaintStyle::default(), bg: fill_red, },
    )
    s.set_group(card, @engine.Group::new(bottom_pt=4)) |> ignore
    card
  })
  s.replace_children(root, cards) |> ignore
  let (base, side, caps) = fill_frame(s)
  let (packet, decoded) = @engine.decode_sidecar_ext(base, side, caps)
  assert_eq(decoded.unwrap().entries.length(), 4)
  assert_eq(packet.quads.length(), 5)
}
