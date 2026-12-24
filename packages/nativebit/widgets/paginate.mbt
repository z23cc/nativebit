///|
pub type PageBand = (@pdf.Page, Int32, Int32) -> Unit raise @pdf.PdfError

///|
priv struct PrintLine {
  source : PrintText
  line : @engine.ShapedLine
  x : Float
  y : Float
}

///|
fn[T : @engine.TextLayoutPort] print_cell(
  shaper : T,
  body : TextBody,
  item : Int32,
  x : Float,
  width : Float,
  prefix : String,
) -> (Float, Array[PrintLine]) {
  let heading = match body {
    Words(_, level~, ..) if level > 0 => Some(heading_metrics(level).0)
    _ => None
  }
  let bold = heading is Some(_) || (body is Grid(_) && item < body.columns())
  let base = @engine.TextStyle::default().with_format(
    weight=if bold { Bold } else { Regular },
    family=if body is Code(_) { Mono } else { Ui },
  )
  let style = { ..base, font_size_pt: heading.unwrap_or(12), wrap: true, }
  let buf = StringBuilder()
  buf.write_string(prefix)
  let runs = []
  let links = []
  if body.item_inlines(item) is Some(items) {
    let mut end = prefix.length()
    for inline in items {
      let at = end
      let part = @markdown.plain_text([inline])
      buf.write_string(part)
      end += part.length()
      if inline is Text(s) && at < end {
        let color = if s.link is Some(link) {
          links.push((at, end, link.url))
          Some(@nb.Color::rgb(0, 90, 180))
        } else {
          None
        }
        runs.push(
          @engine.TextRun::new(
            at,
            end,
            color?,
            weight=if bold || s.strong { Bold } else { Regular },
            italic=s.emphasis,
            family=if s.code { Mono } else { Ui },
          ),
        )
      }
    }
  } else {
    buf.write_string(body.written(item))
  }
  let t : PrintText = { text: buf.to_string(), style, runs, links, }
  let par = shaper.shape_styled(
    @engine.StyledText::new(t.text, style, width, runs~),
  )
  shaper.release_shape(par.shape_id)
  (
    par.height_pt,
    par.lines.map(line => { source: t, line, x, y: line.baseline_y_pt, }),
  )
}

///|
/// Lay out the entire text source before painting any band. Page numbers start at 1.
pub fn[T : @engine.TextLayoutPort] paginate(
  doc : @pdf.PdfDocument,
  source : TextSource,
  shaper : T,
  width~ : Float = 612,
  height~ : Float = 792,
  margin~ : Float = 36,
  header? : PageBand,
  footer? : PageBand,
) -> Unit raise @pdf.PdfError {
  let room = width - 2 * margin
  let bottom = height - margin
  guard margin >= 0 &&
    room > 0 &&
    bottom > margin &&
    width <= 14400 &&
    height <= 14400 else {
    raise InvalidPage
  }
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let rows = TextRows::new(sc, _ => None)
  rows.update(source)
  let pages : Array[Array[PrintLine]] = [[]]
  let mut y = margin
  fn reserve(h : Float) -> Unit raise @pdf.PdfError {
    guard h >= 0 && h <= bottom - margin else { raise Limit }
    if y + h <= bottom {
      return
    }
    guard pages.length() < 256 else { raise Limit }
    pages.push([])
    y = margin
  }
  fn place(lines : Array[PrintLine], h : Float) {
    for l in lines {
      pages[pages.length() - 1].push({ ..l, y: l.y + y, })
    }
    y += h
  }
  for row in rows.rows {
    let body = row.body
    if body is End {
      break
    }
    if y > margin {
      y += row.top
    }
    if body is Grid(table) {
      let cols = table.align.length()
      guard cols > 0 && room > Float::from_int(cols) * 6 else {
        raise InvalidPage
      }
      let cw = room / Float::from_int(cols)
      let mut head = []
      let mut hh = 0.0F
      for r in 0..<=table.rows.length() {
        let lines = []
        let cells = []
        let mut rh = 0.0F
        for c in 0..<cols {
          let (h, cell) = print_cell(
            shaper,
            body,
            r * cols + c,
            margin + Float::from_int(c) * cw,
            cw - 6,
            "",
          )
          rh = rh.max(h + 5)
          lines.append(cell)
          cells.push(cell)
        }
        if r == 0 {
          hh = rh
          head = lines
          if table.rows.is_empty() {
            reserve(hh)
            place(head, hh)
          }
        } else if hh + rh > bottom - margin {
          if !pages[pages.length() - 1].is_empty() {
            y = bottom
          }
          for n = 0; ; n = n + 1 {
            let band = cells.iter().filter_map(cell => cell.get(n)).collect()
            if band.is_empty() {
              break
            }
            let h = band.fold(init=0.0F, (h, l) => {
              h.max(l.line.ascent_pt + l.line.descent_pt + l.line.leading_pt)
            })
            if n == 0 || y + h > bottom {
              reserve(hh + h)
              place(head, hh)
            }
            place(band.map(l => { ..l, y: l.line.ascent_pt, }), h)
          }
        } else {
          if r == 1 || y + rh > bottom {
            reserve(hh + rh)
            place(head, hh)
          }
          place(lines, rh)
        }
      }
    } else if !(body is Rule) {
      let mut prefix = ""
      let mut indent = 0.0F
      for level in row.levels {
        match level.marker {
          Some(Sign(s)) => prefix += s + " "
          Some(Task(done)) => prefix += if done { "[x] " } else { "[ ] " }
          None | Some(Turn(_)) => indent += level.width
        }
      }
      guard room > indent else { raise Limit }
      let (_, lines) = print_cell(
        shaper,
        body,
        0,
        margin + indent,
        room - indent,
        prefix,
      )
      for l in lines {
        let line = l.line
        let h = line.ascent_pt + line.descent_pt + line.leading_pt
        reserve(h)
        place([{ ..l, y: line.ascent_pt, }], h)
      }
    }
  }
  for i, lines in pages {
    let page = doc.page(width, height)
    if header is Some(draw) {
      draw(page, i + 1, pages.length())
    }
    for l in lines {
      l.source.line(page, l.line, l.x, l.y, @nb.Color::rgb(24, 24, 24))
    }
    if footer is Some(draw) {
      draw(page, i + 1, pages.length())
    }
  }
}
