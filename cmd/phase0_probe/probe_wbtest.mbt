///|
let test_cb_hits : Ref[Int32] = Ref(0)

///|
fn test_cb(kind : Int32, a : Double, b : Double) -> Int32 {
  test_cb_hits.val = test_cb_hits.val + 1
  kind * 100 + a.to_int() + b.to_int()
}

///|
test "phase0 ffi, coretext utf16, metal offscreen full + dirty scissor" {
  let buf : FixedArray[Byte] = FixedArray::make(4, b'\x00')
  buf[0] = b'\x01'
  buf[1] = b'\x02'
  buf[2] = b'\x03'
  buf[3] = b'\x04'
  assert_eq(@macos.sum_borrowed_bytes(buf), 10)

  let (glyphs, width) = @macos.measure_utf16_text("NativeBit 你好 🚀", 16.0)
  assert_true(glyphs > 0)
  assert_true(width > 50.0)

  assert_true(@macos.metal_device_available())
  assert_eq(@macos.register_probe_cb((kind, a, b) => test_cb(kind, a, b)), 1)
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
    @macos.pack_rgba(255, 255, 255, 255),
  )
  assert_true(rendered_glyphs > 0)

  let card_before = @macos.read_offscreen_pixel_rgba(200, 180)
  let btn_before = @macos.read_offscreen_pixel_rgba(300, 550)
  assert_eq(btn_before, 0U) // outside 800x500

  let s2 : ProbeState = { active: true, ticks: 1, }
  let quads1 = @macos.encode_quads(view_quads(s2))
  assert_true(@macos.render_offscreen_dirty_quads(quads1, 0, 0, 100, 100))
  let card_after = @macos.read_offscreen_pixel_rgba(200, 180)
  assert_eq(card_before, card_after)
}
