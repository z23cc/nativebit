///|
test "WARP fixture encodes ordered, clipped NBFP v1 quads" {
  let bytes = fixture_packet()
  let packet = @engine.decode_packet(bytes)
  assert_eq(packet.header.version, 1U)
  assert_eq(
    (packet.header.viewport_w_px, packet.header.viewport_h_px),
    (Width, Height),
  )
  assert_eq(packet.header.clear_color, @nb.Color::rgb(34, 54, 78))
  assert_eq(packet.cmds, [
    DrawQuadRange(0U, 2U),
    PushClip(16, 80, 36, 20, 0U),
    DrawQuadRange(2U, 1U),
    PopClip,
    DrawQuadRange(3U, 1U),
  ])
  assert_eq(packet.quads.map(q => (q.x, q.y, q.w, q.h)), [
    (16.0, 16.0, 64.0, 40.0),
    (48.0, 36.0, 48.0, 32.0),
    (16.0, 80.0, 60.0, 20.0),
    (16.0, 104.0, 16.0, 12.0),
  ])
  assert_eq(packet.quads[0].r_tl, 12.0)
  assert_eq(packet.quads[0].shadow_blur, 4.0)
  assert_eq(packet.quads[0].shadow_offset_x, 6.0)
  assert_eq(packet.quads[1].fill.a(), 128)
  assert_eq(packet.quads[1].shadow_blur, 0.0)
  assert_eq(packet.quads[1].shadow_offset_y, 4.5)
}

///|
test "WARP readback helpers preserve row order, channels and bytes" {
  let bytes : FixedArray[Byte] = [
    b'\x00', b'\x01', b'\x02', b'\x03', b'\x04', b'\x05', b'\x06', b'\xFF',
  ]
  assert_eq(pixel(bytes, 1, 0, 1), (4, 5, 6, 255))
  assert_eq(hex_bytes(bytes), "00010203040506ff")
  assert_eq(fnv1a([b'h', b'e', b'l', b'l', b'o']), 0xa430d84680aabd0bUL)
}
