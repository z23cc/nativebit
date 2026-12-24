///|
test "page, clipping, URL and missing font errors" {
  let doc = @pdf.PdfDocument::new(
    (_, _, _, _) => [],
    title=") /OpenAction (",
    lang="zh",
  )
  try {
    ignore(doc.finish())
    fail("empty")
  } catch {
    @pdf.InvalidPage => ()
    e => raise e
  }
  for w in [0.0F, -1.0F, 14401.0F, 0.0F / 0.0F] {
    try {
      ignore(doc.page(w, 1))
      fail("size")
    } catch {
      @pdf.InvalidPage => ()
      e => raise e
    }
  }
  let p = doc.page(200, 200)
  let rect : @nb.Rect = { x: 10, y: 10, w: 100, h: 100, }
  for uri in ["javascript:foo", "file:///tmp/a", "https://a\n", "https://a\\b"] {
    try {
      p.link(rect, uri)
      fail("URI")
    } catch {
      @pdf.InvalidLink => ()
      e => raise e
    }
  }
  try {
    p.text("A", 0, 20, 12, @nb.Color::rgb(0, 0, 0)) |> ignore
    fail("missing")
  } catch {
    @pdf.MissingResource => ()
    e => raise e
  }
  p.clip(rect)
  try {
    ignore(doc.finish())
    fail("unbalanced")
  } catch {
    @pdf.InvalidPage => ()
    e => raise e
  }
  p.restore()
  for _ in 1..<256 {
    ignore(doc.page(72, 72))
  }
  try {
    ignore(doc.page(72, 72))
    fail("limit")
  } catch {
    @pdf.Limit => ()
    e => raise e
  }
  let a = doc.finish()
  assert_eq(a.count(), 256)
  assert_eq(a.bytes, doc.finish().bytes)
  assert_false(@utf8.decode(a.bytes[:]).contains("OpenAction"))
}

///|
test "images use a separate alpha mask and freeze their source" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
  let p = doc.page(100, 100)
  let pixels = @engine.PixelBuffer::new(1, 1).unwrap()
  pixels.set(0, 0, @nb.Color::rgba(20, 40, 60, 80))
  p.image({ x: 0, y: 0, w: 40, h: 40, }, pixels)
  let before = doc.finish().bytes
  pixels.clear()
  assert_eq(before, doc.finish().bytes)
  assert_true(before.find(b"/SMask") is Some(_))
}

///|
test "repetitive image and alpha streams compress into a small PDF" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
  let page = doc.page(100, 100)
  let pixels = @engine.PixelBuffer::new(128, 128).unwrap()
  page.image({ x: 0, y: 0, w: 100, h: 100, }, pixels)
  let data = doc.finish().bytes
  assert_true(data.length() < 4096)
}
