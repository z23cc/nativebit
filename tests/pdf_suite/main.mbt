///|
async fn main {
  let doc = @pdf.PdfDocument::new(
    @outline.system_outlines,
    title="Report (1) 文",
    lang="zh-CN",
  )
  let page = doc.page(320, 160)
  let bg = @vector.Bitmap::new(320, 160)
  let canvas = @vector.Canvas::new(bg)
  let path = @vector.Path::new()
  let blue = @nb.Color::rgb(15, 97, 172)
  let black = @nb.Color::rgb(24, 24, 24)
  path.rect({ x: 0, y: 0, w: 320, h: 160, })
  canvas.fill(path, Solid(@nb.Color::rgb(255, 255, 255)))
  path.clear()
  path.round_rect({ x: 12, y: 12, w: 296, h: 42, }, 6, 6, 6, 6)
  page.path(path, blue)
  canvas.fill(path, Solid(blue))
  let text = "Office report 123 中文"
  page.text(text, 16, 100, 22, black) |> ignore
  let cache = @vector.TextCache::new(glyphs=q => {
    let (families, spans) = q.packed()
    @outline.system_outlines(q.text, families, spans, q.rtl)
  })
  canvas.text(cache.measure(text, size=22), 16, 100, Solid(black))
  page.link({ x: 16, y: 75, w: 180, h: 30, }, "https://example.org/a(b)?q=2")
  doc.page(96, 96).text("Next", 10, 40, 15, blue) |> ignore
  let result = doc.finish()
  assert_eq(result.bytes, doc.finish().bytes)
  @fs.write_binary("_build/sample.pdf", result.bytes)
  @fs.write_binary(
    "_build/sample.bgra",
    Bytes::from_array(bg.bytes.iter().collect()),
  )
  let bad = @pdf.PdfDocument::new(@outline.system_outlines)
  let sample = bad.page(100, 100)
  let px = @engine.PixelBuffer::new(1, 1).unwrap()
  for v in [0.0000001F, 0.0F / 0.0F, 1.0F / 0.0F] {
    let r : @nb.Rect = { x: v, y: v, w: 2, h: 2, }
    sample.clip(r)
    sample.image(r, px)
    sample.restore()
    sample.link(r, "https://example.org/")
    let vec = @vector.Path::new()
    vec.move_to(v.to_double(), 0)
    vec.line_to(0, v.to_double())
    sample.path(vec, black)
    sample.text("x", v.to_double(), v.to_double(), 12, black) |> ignore
  }
  sample.text("Alive", 10, 50, 12, black) |> ignore
  let bytes = bad.finish().bytes
  for token in [b"NaN", b"Infinity", b"e-7", b"e-07"] {
    assert_true(bytes.find(token) is None)
  }
  @fs.write_binary("_build/numbers.pdf", bytes)
  let pages = @pdf.PdfDocument::new(@outline.system_outlines)
  let shape = @engine.DeterministicMetricsShaper::new()
  @widgets.pdf_page(pages, 320, 160, shape, (ui, sc, parent) => {
    ui.text(sc, parent, () => "Invoice", size=20, color=_ => black) |> ignore
  })
  let rows = Array::makei(18, i => "| Item\{i} | Paid |").join("\n")
  @widgets.paginate(
    pages,
    Markdown("| Product | State |\n| --- | --- |\n" + rows),
    shape,
    width=320,
    height=160,
    margin=24,
    footer=(page, n, m) => page.text("\{n}/\{m}", 8, 152, 10, black) |> ignore,
  )
  let report = pages.finish()
  assert_true(report.count() > 3)
  @fs.write_binary("_build/report.pdf", report.bytes)
  let art = @pdf.PdfDocument::new(@outline.system_outlines)
  let svg =
    #|<svg viewBox="0 0 24 24"><path fill="none" stroke="#125699" stroke-width="1.1" d="M12 2 L22 8 V16 L12 22 L2 16 V8 Z M2 8 L12 14 L22 8 M12 14 V22"/></svg>
  let icon = @vector.parse_svg(svg)
  @widgets.pdf_page(art, 240, 188, shape, (ui, sc, root) => {
    let col = ui.column(sc, root, gap=4)
    let fixed = @engine.LayoutStyle::default().with_w(Pt(240))
    @charts.chart(
      ui,
      sc,
      col,
      () => @charts.line_chart(6, i => Some([1.0, 3, 2, 6, 4, 7][i])),
      height=112,
      alt="Trend",
      layout=fixed.with_h(Pt(112)),
    )
    |> ignore
    let row = ui.row(sc, col, gap=20)
    @graphics.svg(
      ui,
      sc,
      row,
      () => icon,
      alt="Cube",
      layout=fixed.with_w(Pt(48)).with_h(Pt(48)),
    )
    |> ignore
    @math.formula(ui, sc, row, "\\frac{1}{2}\\sqrt{x^2+y^2}", size=22) |> ignore
  })
  @fs.write_binary("_build/art.pdf", art.finish().bytes)
  let mixed = @pdf.PdfDocument::new(@outline.system_outlines)
  @widgets.paginate(
    mixed,
    Markdown("שלום **עולם** [קישור](https://example.org/) 123!"),
    shape,
    width=360,
    height=100,
    margin=20,
  )
  @fs.write_binary("_build/mixed.pdf", mixed.finish().bytes)
  let start = @env.now()
  let book = @pdf.PdfDocument::new(@outline.system_outlines)
  for _ in 0..<100 {
    let p = book.page(612, 792)
    for line in 0..<32 {
      p.text(
        "Monthly report, row \{line}: costs and payments.",
        30,
        50 + 20 * line.to_double(),
        14,
        black,
      )
      |> ignore
    }
  }
  let pdf = book.finish()
  println("100 pages: \{@env.now()-start} ms \{pdf.bytes.length()} bytes")
}
