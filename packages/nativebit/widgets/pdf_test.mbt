///|
test "PDF page mounts a fresh widget tree and replays shaped text" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => {
    [10, 8, 2, 4, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0]
  })
  @widgets.pdf_page(doc, 200, 80, @engine.DeterministicMetricsShaper::new(), (
    ui,
    s,
    p,
  ) => {
    ui.text(s, p, () => "Invoice", size=14, color=_ => @nb.Color::rgb(0, 0, 0))
    |> ignore
  })
  let pdf = doc.finish()
  assert_eq(pdf.count(), 1)
  assert_true(pdf.bytes.find(b"/ToUnicode") is Some(_))
}

///|
test "PDF wraps a long paragraph and uses absolute page numbers in each band" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => {
    [10, 8, 2, 4, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0]
  })
  let bands = []
  @widgets.paginate(
    doc,
    Markdown("word ".repeat(100) + " [link](https://example.org/)"),
    @engine.DeterministicMetricsShaper::new(),
    width=200,
    height=100,
    margin=10,
    header=(_, n, m) => bands.push((n, m)),
    footer=(_, n, m) => bands.push((n, m)),
  )
  let pdf = doc.finish()
  assert_true(pdf.count() > 1)
  assert_eq(bands.length(), pdf.count() * 2)
  for i, band in bands {
    assert_eq(band, (i / 2 + 1, pdf.count()))
  }
  assert_true(pdf.bytes.find(b"/URI") is Some(_))
}

///|
test "PDF oversized table rows fail before painting" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
  try {
    @widgets.paginate(
      doc,
      Markdown("|a|b|\n|---|---|\n|x|y|"),
      @engine.DeterministicMetricsShaper::new(),
      width=100,
      height=36,
      margin=10,
    )
    fail("table")
  } catch {
    @pdf.Limit => ()
    e => raise e
  }
}
