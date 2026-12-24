///|
pub struct PreparedPdf {
  bytes : Bytes
  priv pages : Array[Page]
  priv glyphs : Array[(String, String, Double, Double)]
}

///|
pub fn PreparedPdf::count(self : PreparedPdf) -> Int32 {
  self.pages.length()
}

///|
fn hex(n : Int32) -> String {
  (n + 256).to_string(radix=16)[1:].to_owned()
}

///|
fn utf(s : String) -> String {
  let out = StringBuilder()
  for i in 0..<s.length() {
    let n = s.code_unit_at(i).to_int()
    out.write_string(hex(n >> 8) + hex(n & 255))
  }
  out.to_string()
}

///|
priv struct Writer {
  buf : @buffer.Buffer
  offsets : Array[Int32]
}

///|
fn Writer::put(w : Writer, body : String, stream? : Bytes) -> String {
  let id = w.offsets.length()
  w.offsets.push(w.buf.length())
  w.buf.write_utf8("\{id} 0 obj\n")
  if stream is Some(raw) {
    // Small glyph programs rarely recover the framing and filter overhead.
    let compressed = if raw.length() >= 256 { @compress.zlib(raw) } else { raw }
    let (filter, b) = if compressed.length() + 20 < raw.length() {
      ("/Filter /FlateDecode", compressed)
    } else {
      ("", raw)
    }
    w.buf.write_utf8("<<\{body}\{filter}/Length \{b.length()}>>\nstream\n")
    w.buf.write_bytesview(b[:])
    w.buf.write_utf8("\nendstream")
  } else {
    w.buf.write_utf8(body)
  }
  w.buf.write_utf8("\nendobj\n")
  "\{id} 0 R"
}

///|
fn Writer::font(
  w : Writer,
  glyphs : ArrayView[(String, String, Double, Double)],
) -> String {
  let procs = StringBuilder()
  let cmap = StringBuilder()
  let widths = StringBuilder()
  let names = StringBuilder()
  for j, g in glyphs {
    let (letters, path, size, advance) = g
    let code = j + 1
    let scale = num(1000 / size)
    let width = num(advance * 1000 / size)
    let program = "\{width} 0 -2000 -2000 4000 4000 d1 \{scale} 0 0 -\{scale} 0 0 cm \{path}f"
    procs.write_string("/g\{code} " + w.put("", stream=@utf8.encode(program)))
    widths.write_string(width + " ")
    names.write_string("/g\{code}")
    cmap.write_string("<\{hex(code)}> <\{utf(letters)}>\n")
  }
  let n = glyphs.length()
  let mapping =
    $|/CIDInit /ProcSet findresource begin 12 dict begin begincmap
    $|/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def
    $|/CMapName /NB def /CMapType 2 def 1 begincodespacerange <00> <FF> endcodespacerange
    $|\{n} beginbfchar
    $|\{cmap.to_string()}endbfchar endcmap CMapName currentdict /CMap defineresource pop end end
  let cmap_id = w.put("", stream=@utf8.encode(mapping))
  w.put(
    "<< /Type /Font /Subtype /Type3 /FontBBox [-2000 -2000 4000 4000] /FontMatrix [.001 0 0 .001 0 0] /FirstChar 1 /LastChar \{n} /Widths [\{widths.to_string()}] /CharProcs <<\{procs.to_string()}>> /Encoding <</Type /Encoding /Differences [1 \{names.to_string()}]>> /Resources <<>> /ToUnicode \{cmap_id} >>",
  )
}

///|
fn Writer::image(w : Writer, b : @engine.PixelBuffer) -> String raise PdfError {
  guard b.pixels.length() + w.buf.length() <= 67108864 else { raise Limit }
  let alpha = @buffer.Buffer()
  let rgb = @buffer.Buffer()
  for y in 0..<b.height_px {
    for x in 0..<b.width_px {
      let i = y * b.stride + x * 4
      let a = b.pixels[i + 3]
      alpha.write_byte(a)
      for j in 0..<3 {
        rgb.write_byte(
          (b.pixels[i + 2 - j].to_int() * 255 / a.to_int().max(1))
          .min(255)
          .to_byte(),
        )
      }
    }
  }
  let spec = "/Type /XObject /Subtype /Image /Width \{b.width_px} /Height \{b.height_px} /BitsPerComponent 8 /ColorSpace "
  let mask = w.put(spec + "/DeviceGray", stream=alpha.to_bytes())
  w.put(spec + "/DeviceRGB /SMask " + mask, stream=rgb.to_bytes())
}

///|
pub fn PdfDocument::finish(doc : PdfDocument) -> PreparedPdf raise PdfError {
  guard !doc.pages.is_empty() &&
    doc.title.length() <= 8192 &&
    doc.lang.length() <= 128 else {
    raise InvalidPage
  }
  let w : Writer = { buf: @buffer.Buffer(), offsets: [0], }
  w.buf.write_utf8("%PDF-1.7\n")
  let info = w.put("<</Title <FEFF\{utf(doc.title)}>>>")
  let kids = StringBuilder()
  let resources = StringBuilder()
  let glyphs = doc.fonts.ids.keys().collect()
  let alphas = Map([])
  let images = StringBuilder()
  let paint = (c : @nb.Color) => {
    let v = (n : Int32) => num(n.to_double() / 255)
    alphas[c.a()] = v(c.a())
    "/A\{c.a()} gs \{v(c.r())} \{v(c.g())} \{v(c.b())} rg "
  }
  // Object 2 owns all leaves. Inherit resources so each subset is written once.
  let pages = w.put(
    "<< /Type /Pages /Kids 3 0 R /Resources 4 0 R /Count \{doc.pages.length()} >>",
  )
  w.offsets.push(0)
  w.offsets.push(0)
  for page in doc.pages {
    let content = @buffer.Buffer()
    let links = StringBuilder()
    let mut depth = 0
    content.write_utf8("1 0 0 -1 0 \{num((page.h).to_double())} cm\n")
    for m in page.marks {
      match m {
        Shape(path, c, even) =>
          content.write_utf8(
            paint(c) + path + (if even { "f*\n" } else { "f\n" }),
          )
        Pen(path, c, s, k) => {
          let cap = if s.round { 1 } else { 0 }
          let dash = if s.dash > 0 {
            "[\{num(s.dash*k)} \{num(s.gap*k)}] \{num(s.phase*k)} d "
          } else {
            ""
          }
          let ink = paint(c).replace(old=" rg ", new=" RG ")
          content.write_utf8(
            "q \{ink}\{num(s.width*k)} w \{cap} J \{dash}\{path}S Q\n",
          )
        }
        Clip(path) => {
          depth += 1
          content.write_utf8("q\n")
          if !path.contains("!") {
            content.write_utf8(path + "W n\n")
          }
        }
        Pop => {
          depth -= 1
          content.write_utf8("Q\n")
        }
        Line(line, x, y, size, c) => {
          content.write_utf8("\{paint(c)}BT 1 0 0 -1 \{num(x)} \{num(y)} Tm ")
          let mut face = -1
          for id in line {
            if id / 100 != face {
              if face >= 0 {
                content.write_utf8("> Tj ")
              }
              face = id / 100
              content.write_utf8("/F\{face} \{num(size)} Tf <")
            }
            content.write_utf8(hex(id % 100 + 1))
          }
          if face >= 0 {
            content.write_utf8("> Tj ")
          }
          content.write_utf8("ET\n")
        }
        Image(r, b) => {
          let name = "/I\{w.offsets.length()}"
          images.write_string(name + " " + w.image(b))
          content.write_utf8(
            "q \{paint(@nb.Color::rgb(0,0,0))}\{num((r.w).to_double())} 0 0 \{num((-r.h).to_double())} \{num((r.x).to_double())} \{num((r.y+r.h).to_double())} cm \{name} Do Q\n",
          )
        }
        Link(r, url) => {
          let top = page.h - r.y
          let uri = @utf8.encode(url)
            .iter()
            .map(b => hex(b.to_int()))
            .collect()
            .join("")
          links.write_string(
            w.put(
              "<</Type /Annot /Subtype /Link /Rect [\{num((r.x).to_double())} \{num((top-r.h).to_double())} \{num((r.x+r.w).to_double())} \{num((top).to_double())}] /Border [0 0 0] /A <</S /URI /URI <\{uri}>>>>>",
            ) +
            " ",
          )
        }
      }
      guard depth >= 0 &&
        depth <= 64 &&
        w.buf.length() + content.length() < 67108864 else {
        raise Limit
      }
    }
    guard depth == 0 else { raise InvalidPage }
    let stream = w.put("", stream=content.to_bytes())
    kids.write_string(
      w.put(
        "<</Type /Page /Parent \{pages} /MediaBox [0 0 \{num((page.w).to_double())} \{num((page.h).to_double())}] /Contents \{stream} /Annots [\{links.to_string()}]>>",
      ) +
      " ",
    )
  }
  for i = 0; i < glyphs.length(); i = i + 100 {
    guard w.buf.length() < 67108864 else { raise Limit }
    resources.write_string(
      "/F\{i/100} " + w.font(glyphs[i:(i + 100).min(glyphs.length())]),
    )
  }
  let states = StringBuilder()
  for a, v in alphas {
    states.write_string("/A\{a} <</ca \{v} /CA \{v}>>")
  }
  w.offsets[3] = w.buf.length()
  w.buf.write_utf8("3 0 obj\n[\{kids.to_string()}]\nendobj\n")
  w.offsets[4] = w.buf.length()
  w.buf.write_utf8(
    "4 0 obj\n<</Font <<\{resources.to_string()}>> /XObject <<\{images.to_string()}>> /ExtGState <<\{states.to_string()}>>>>\nendobj\n",
  )
  let root = w.put(
    "<</Type /Catalog /Pages \{pages} /Lang <FEFF\{utf(doc.lang)}> /ViewerPreferences <</DisplayDocTitle true>>>>",
  )
  let start = w.buf.length()
  let n = w.offsets.length()
  w.buf.write_utf8("xref\n0 \{n}\n0000000000 65535 f \n")
  for i in 1..<n {
    let offset = w.offsets[i].to_string()
    w.buf.write_utf8("0".repeat(10 - offset.length()) + offset + " 00000 n \n")
  }
  w.buf.write_utf8(
    "trailer\n<</Size \{n} /Root \{root} /Info \{info}>>\nstartxref\n\{start}\n%%EOF\n",
  )
  guard w.buf.length() <= 67108864 else { raise Limit }
  {
    bytes: w.buf.to_bytes(),
    glyphs,
    pages: doc.pages.map(p => { ..p, marks: p.marks.copy(), }),
  }
}
