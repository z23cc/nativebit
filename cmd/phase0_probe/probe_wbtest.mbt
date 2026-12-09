///|
let test_cb_hits : Ref[Int32] = Ref(0)

///|
fn test_cb(kind : Int32, a : Double, b : Double) -> Int32 {
  test_cb_hits.val = test_cb_hits.val + 1
  kind * 100 + a.to_int() + b.to_int()
}

///|
fn read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
test "encode_quads writes exact 64-byte little-endian NbUberQuad layout" {
  let quad : @macos.UberQuad = {
    rect: @nb.Rect::new(10.0, 20.0, 300.0, 150.0),
    corners: { tl: 4.0, tr: 6.0, br: 8.0, bl: 10.0, },
    fill: @nb.Color::rgba(1, 2, 3, 4),
    border: @nb.Color::rgba(5, 6, 7, 8),
    border_width: 2.5,
    shadow_blur: 16.0,
    shadow: @nb.Color::rgba(9, 10, 11, 12),
    shadow_offset_y: 5.0,
  }
  let bytes = @macos.encode_quads([quad])
  assert_eq(bytes.length(), 64)
  assert_eq(read_u32_le(bytes, 0), (10.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 4), (20.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 8), (300.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 12), (150.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 16), (4.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 20), (6.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 24), (8.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 28), (10.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 32), 0x04030201U)
  assert_eq(read_u32_le(bytes, 36), 0x08070605U)
  assert_eq(read_u32_le(bytes, 40), (2.5 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 44), (16.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 48), 0x0C0B0A09U)
  assert_eq(read_u32_le(bytes, 52), (5.0 : Float).reinterpret_as_uint())
  assert_eq(read_u32_le(bytes, 56), 0U)
  assert_eq(read_u32_le(bytes, 60), 0U)
}

///|
test "ProbeEvent::from_raw decodes host event tags exhaustively" {
  assert_eq(@macos.ProbeEvent::from_raw(1, 12.5, 34.0), MouseDown(12.5, 34.0))
  assert_eq(@macos.ProbeEvent::from_raw(2, 48.0, 256.0), KeyDown(48.0, 256.0))
  assert_eq(@macos.ProbeEvent::from_raw(3, 5.0, 0.0), InsertText(5))
  assert_eq(@macos.ProbeEvent::from_raw(4, 3.0, 1.0), SetMarkedText(3, 1))
  assert_eq(@macos.ProbeEvent::from_raw(10, 2.0, 0.0), RunLoopTick(2))
  assert_eq(@macos.ProbeEvent::from_raw(99, 1.0, 2.0), Unknown(99, 1.0, 2.0))
}

///|
test "probe validation raises typed ProbeError on invalid bounds" {
  let empty = @macos.encode_quads([])
  let bad_dim = Ok(
    @macos.render_offscreen_full(
      0,
      500,
      empty,
      "hi",
      0.0,
      0.0,
      16.0,
      @nb.Color::rgb(255, 255, 255),
    ),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_dim is Err(InvalidDimensions(0, 500)))

  let bad_scissor = Ok(
    @macos.render_offscreen_dirty_quads(empty, 0, 0, -1, 100),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_scissor is Err(InvalidScissor(0, 0, -1, 100)))

  let bad_png = Ok(@macos.save_offscreen_png(b"")) catch { e => Err(e) }
  assert_true(bad_png is Err(SavePngFailed))
}

///|
test "borrowed bytes FFI, CoreText UTF-16 metrics, and Metal device" {
  let buf : FixedArray[Byte] = FixedArray::make(4, b'\x00')
  buf[0] = b'\x01'
  buf[1] = b'\x02'
  buf[2] = b'\x03'
  buf[3] = b'\x04'
  assert_eq(@macos.sum_borrowed_bytes(buf), 10)

  let metrics = @macos.measure_utf16_text("NativeBit 你好 🚀", 16.0)
  assert_true(metrics.glyph_count > 0)
  assert_true(metrics.width_pt > 50.0)
  assert_true(@macos.metal_device_available())
}

///|
test "phase0 whitebox FuncRef callback and offscreen full + dirty scissor render" {
  @macos.register_probe_cb((kind, a, b) => test_cb(kind, a, b))
  assert_eq(@macos.fire_probe_cb(3, 12.0, 34.0), 346)
  assert_eq(test_cb_hits.val, 1)

  let s : ProbeState = { active: false, ticks: 0, }
  let quads0 = @macos.encode_quads(view_quads(s))
  let rendered_glyphs = @macos.render_offscreen_full(
    800,
    500,
    quads0,
    "Hello 世界 🚀",
    100.0,
    200.0,
    28.0,
    @nb.Color::rgb(255, 255, 255),
  )
  assert_true(rendered_glyphs > 0)

  let card_before = @macos.read_offscreen_pixel(200, 180)
  let outside = @macos.read_offscreen_pixel(300, 550)
  assert_eq(outside, @nb.Color::transparent())

  let s2 : ProbeState = { active: true, ticks: 1, }
  let quads1 = @macos.encode_quads(view_quads(s2))
  @macos.render_offscreen_dirty_quads(quads1, 0, 0, 100, 100)
  let card_after = @macos.read_offscreen_pixel(200, 180)
  assert_eq(card_before, card_after)
}
