///|
async fn main {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => {
    [
      10, 8, 2, 4, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 4, 0, 0, 0, 1, 5, 0, 1, 5, -8, 4,
    ]
  })
  let ink = @nb.Color::rgb(14, 100, 220)
  let rect : @nb.Rect = { x: 8, y: 8, w: 100, h: 100, }
  let first = doc.page(612, 792)
  first.clip(rect)
  first.box(rect, ink, radii=(4, 4, 4, 4))
  first.restore()
  let second = doc.page(612, 792)
  second.text("B", 100, 100, 12, ink) |> ignore
  second.box(rect, ink, border=(1, @nb.Color::rgb(0, 0, 0)))
  let px = @engine.PixelBuffer::from_pixels(1, 1, 12, [0, 0, 255, 255]).unwrap()
  second.image({ ..rect, x: 200, }, px)
  let frozen = doc.finish()
  let b = frozen.vectors().unwrap()
  doc.page(24, 24).text("C", 0, 10, 10, ink) |> ignore
  assert_eq(frozen.vectors(), Some(b))
  @fs.write_binary("_build/pages.bin", b)
}
