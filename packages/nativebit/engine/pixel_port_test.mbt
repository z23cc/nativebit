///|
test "upload bounds include the final byte and reject integer wraparound" {
  let r : @engine.PixelRect = { x: 1, y: 1, w: 2, h: 2, }
  let fits = fn(rect, len, offset, stride) {
    @engine.pixel_upload_fits(rect, 3, 3, len, offset~, stride~)
  }
  assert_true(fits(r, 24, 4, 12))
  assert_false(fits(r, 23, 4, 12))
  assert_false(fits(r, 24, -1, 12))
  assert_false(fits(r, 24, 0, 7))
  assert_false(fits(r, 24, 4, 0x7fffffff))
  assert_false(fits(r, 24, 0x7fffffff, 8))
  for
    bad in [
      { ..r, x: -1, },
      { ..r, y: 2, },
      { ..r, w: 0, },
      { ..r, h: 0, },
      { ..r, x: 0x7fffffff, },
      { ..r, y: 0x7fffffff, },
    ] {
    assert_false(fits(bad, 24, 0, 12))
  }
  assert_false(
    @engine.pixel_upload_fits(
      { ..r, w: 0x40000001, },
      0x7fffffff,
      3,
      24,
      offset=0,
      stride=8,
    ),
  )
}

///|
test "PixelBuffer stores premultiplied BGRA and validates the last padded row" {
  let buf : @engine.PixelBuffer = {
    width_px: 1,
    height_px: 2,
    stride: 8,
    pixels: FixedArray::make(12, b'\x00'),
  }
  assert_true(buf.is_valid())
  assert_false({ ..buf, stride: 9, }.is_valid())
  assert_false({ ..buf, stride: 3, }.is_valid())
  assert_false({ ..buf, width_px: 0x40000001, }.is_valid())
  buf.set(0, 1, @nb.Color::rgba(255, 127, 32, 128))
  assert_eq(
    buf.pixels,
    b"\x00\x00\x00\x00\x00\x00\x00\x00\x10\x40\x80\x80".to_fixedarray(),
  )
}

///|
test "partial uploads preserve neighbours, resizing clears and device loss invalidates" {
  let mock = @engine.MockPixelPort::new()
  let port : &@engine.PixelPort = mock
  let s = port.create(2, 2).unwrap()
  let data = b"\x01\x02\x03\xff\x04\x05\x06\xff\x07\x08\x09\xff\x0a\x0b\x0c\xff".to_fixedarray()
  assert_true(
    port.upload(s, { x: 0, y: 0, w: 2, h: 2, }, data, offset=0, stride=8),
  )
  let rev = @engine.SurfacePort::revision(port, s)
  assert_true(
    port.upload(s, { x: 0, y: 0, w: 1, h: 2, }, data, offset=4, stride=8),
  )
  assert_true(@engine.SurfacePort::revision(port, s) > rev)
  for x in 0..<2 {
    assert_eq(mock.pixel(s, x, 0), Some((b'\x04', b'\x05', b'\x06', b'\xff')))
    assert_eq(mock.pixel(s, x, 1), Some((b'\x0a', b'\x0b', b'\x0c', b'\xff')))
  }
  assert_true(port.resize(s, 3, 1))
  assert_eq(mock.pixel(s, 0, 0), Some((b'\x00', b'\x00', b'\x00', b'\x00')))
  assert_true(mock.pixel(s, 0, 1) is None)
  let gen = port.device_gen()
  mock.lose_device()
  assert_true(port.device_gen() != gen)
  assert_false(@engine.SurfacePort::is_alive(port, s))
  assert_eq(mock.live_count(), 0)
}
