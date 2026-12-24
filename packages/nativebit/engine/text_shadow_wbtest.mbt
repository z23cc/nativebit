///|
test "one draw per line with a default shadow and a four-layer UTF-16 override" {
  let s = Scene::new()
  let id = s.create_text(
    1UL,
    cull_fixed(190, 80),
    "A😀B",
    TextStyle::default(),
  )
  assert_true(s.set_root_node(id))
  let shade = Shadow::new(@nb.Color::rgb(200, 0, 0), offset_y_pt=3, blur_pt=70)
  let run = TextRun::new(1, 3)
  assert_true(
    s.set_text_shadows(id, [shade], runs=[(run, Array::make(6, shade))]),
  )
  assert_false(s.set_text_shadows(id, [], runs=[(run, []), (run, [])]))
  s.layout(190, 80, DeterministicMetricsShaper::new())
  let frame = caps => s.encode_ext(190, 80, 2, @nb.Color::transparent(), caps)
  let (base, side, caps) = frame(host_cap_all)
  assert_eq(caps, host_cap_visual)
  let (packet, sc) = decode_sidecar_ext(base, side, caps)
  assert_eq(packet.cmds.length(), 1)
  assert_eq(sc.unwrap().header.flags, 6U)
  assert_eq(pkt_read_u32_le(side, 32 + 8), 0U)
  assert_eq(pkt_read_u32_le(side, 32 + 12), 1U)
  assert_eq(pkt_read_u32_le(side, 64 + 8), 1U)
  assert_eq(pkt_read_u32_le(side, 64 + 12), 3U)
  assert_eq(pkt_read_u32_le(side, 192 + 8), 3U)
  assert_eq(pkt_read_u32_le(side, 64 + 20), 100.0F.reinterpret_as_uint())
  assert_eq(pkt_read_u32_le(side, 64 + 28), 6.0F.reinterpret_as_uint())
  for
    (offset, value) in [
      (40, 2U),
      (72, 0U),
      (84, 0x7fc00000U),
      (92, 0x7f800000U),
      (192, 1U),
    ] {
    let bad = side.copy()
    bad.unsafe_write_uint32_le(offset, value)
    let mut refused = false
    ignore(decode_sidecar_ext(base, bad, caps)) catch {
      InvalidEntryPayload(_) => refused = true
      _ => fail("wrong classification")
    }
    assert_true(refused)
  }
  assert_eq(frame(0U).1.length(), 0)
  assert_true(s.set_text_shadows(id, []))
  assert_eq(frame(host_cap_all).1.length(), 0)
  assert_false(s.needs_ext_encode())
}
