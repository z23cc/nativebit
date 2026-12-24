///|
test "ImageIO decodes exported PNG across a stored block split inside a pixel" {
  let b = @vector.Bitmap::new(257, 67)
  for i in 0..<(257 * 67) {
    let a = [0, 128, 255][i % 3]
    b.bytes[4 * i] = (a / 4).to_byte()
    b.bytes[4 * i + 1] = (i % (a + 1)).to_byte()
    b.bytes[4 * i + 2] = a.to_byte()
    b.bytes[4 * i + 3] = a.to_byte()
  }
  let app = @macos_host.AppContext::new()
  let port = @macos_host.MacosImagePort::new(app)
  let id = @engine.ImagePort::open(port, b.png(), Png)
  @engine.ImagePort::decode(port, id, frame=0, max_side=2048)
  assert_eq(p34_wait(port, id), Ready(257, 67, full=(257, 67)))
  let pixels = @engine.ImagePort::pixels(port, id).unwrap()
  for y in 0..<67 {
    for x in 0..<b.stride {
      let diff = pixels.pixels[y * pixels.stride + x].to_int() -
        b.bytes[y * b.stride + x].to_int()
      assert_true(diff.abs() <= 1)
    }
  }
  @engine.ImagePort::close(port, id)
  app.destroy()
}

///|
test "CoreText provides mixed script right-to-left labels to a standalone canvas" {
  let cache = @vector.TextCache::new(glyphs=q => {
    let (families, spans) = q.packed()
    @outline.system_outlines(q.text, families, spans, q.rtl)
  })
  let label = cache.measure("שלום 123 中文", size=16, rtl=true)
  assert_true(label.width > 40 && label.ascent > 0 && label.descent > 0)
  let c = @vector.Canvas::new(@vector.Bitmap::new(200, 32))
  c.text(label, 190, 22, Solid(@nb.Color::rgb(20, 50, 100)))
  assert_true(c.dirty_rect() is Some(rect) && rect.x > 0 && rect.w > 40)
}
