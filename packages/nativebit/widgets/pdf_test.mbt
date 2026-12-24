///|
test "PDF page mounts a fresh widget tree and replays shaped text" {
  let doc = @pdf.PdfDocument::new((_, _, spans, _) => {
    let n = spans.length() / 5 * 8
    let data = FixedArray::make(n + 7, 0.0)
    data[0] = 10
    data[n + 1] = 1
    data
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
  let doc = @pdf.PdfDocument::new((_, _, spans, _) => {
    let n = spans.length() / 5 * 8
    let data = FixedArray::make(n + 7, 0.0)
    data[0] = 10
    data[n + 1] = 1
    data
  })
  let bands = []
  @widgets.paginate(
    doc,
    Markdown("[link](https://example.org/) " + "word ".repeat(100)),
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

///|
test "PDF asks for all visual spans of the Hebrew line together" {
  let seen = []
  let doc = @pdf.PdfDocument::new((s, _, spans, rtl) => {
    seen.push((s, rtl, spans.length()))
    let count = spans.length() / 5
    let data = FixedArray::make(7 + count * 8, 0.0)
    data[0] = 12
    data[1 + count * 8] = 1
    data
  })
  @widgets.paginate(
    doc,
    Markdown("שלום **עולם** [קישור](https://example.org/) 123!"),
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_eq(seen.length(), 1)
  assert_eq(seen[0].0, "שלום עולם קישור 123!")
  assert_true(seen[0].1 && seen[0].2 >= 15)
}

///|
test "PDF a table cell taller than the paper continues between lines" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => {
    [10, 8, 2, 4, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0]
  })
  @widgets.paginate(
    doc,
    Markdown("|a|b|\n|---|---|\n|x|" + "word ".repeat(120) + "|"),
    @engine.DeterministicMetricsShaper::new(),
    width=240,
    height=160,
    margin=20,
  )
  assert_true(doc.finish().count() > 2)
}

///|
test "PDF replays strokes as curves, with the app canvas at print resolution" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
  let widths = []
  @widgets.pdf_page(doc, 100, 100, @engine.DeterministicMetricsShaper::new(), (
    ui,
    sc,
    root,
  ) => {
    let node = ui.canvas(
      sc,
      root,
      s => {
        widths.push(s.width_px())
        @engine.PixelBuffer::new(s.width_px(), s.height_px()).unwrap()
      },
      layout=@engine.LayoutStyle::default().with_w(Pt(20)).with_h(Pt(20)),
    )
    ui.driver.bind_strokes(node, () => {
      [
        @engine.Stroke::line(
          1,
          1,
          18,
          17,
          width=1,
          color=@nb.Color::rgb(0, 0, 0),
        ),
      ]
    })
    |> ignore
  })
  assert_eq(widths, [80])
  assert_true(doc.finish().bytes.find(b" c S") is Some(_))
}

///|
test "PDF renders the truncation mark from Dotted" {
  let seen = []
  let doc = @pdf.PdfDocument::new((s, _, _, _) => {
    seen.push(s)
    [10, 8, 2, 4, 1, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0]
  })
  @widgets.pdf_page(doc, 120, 50, @engine.DeterministicMetricsShaper::new(), (
    ui,
    sc,
    node,
  ) => {
    ui.text(
      sc,
      node,
      () => "words ".repeat(40),
      wrap=true,
      size=12,
      color=_ => @nb.Color::rgb(0, 0, 0),
      format=@engine.TextFormat::new(max_lines=1, ellipsis=true),
      layout=@engine.LayoutStyle::default().with_w(Pt(100)),
    )
    |> ignore
  })
  assert_eq(seen.length(), 1)
  assert_true(seen[0].has_suffix("…"))
}
