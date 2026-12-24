///|
#derive(Debug)
pub(all) suberror PdfError {
  InvalidPage
  Limit
  MissingResource
  InvalidLink
}

///|
pub type Outlines = (String, String, FixedArray[Double], Bool) -> FixedArray[
  Double,
]

///|
priv struct Fonts {
  ids : Map[(String, String, Double, Double), Int32]
  runs : Map[String, (Double, Array[Int32])]
}

///|
pub struct PdfDocument {
  priv fonts : Fonts
  priv pages : Array[Page]
  outlines : Outlines
  title : String
  lang : String
}

///|
pub fn PdfDocument::new(
  outlines : Outlines,
  title~ : String = "",
  lang~ : String = "und",
) -> PdfDocument {
  { pages: [], fonts: { ids: Map([]), runs: Map([]), }, outlines, title, lang, }
}

///|
priv enum Mark {
  Shape(String, @nb.Color, Bool)
  Line(Array[Int32], Double, Double, Double, @nb.Color)
  Image(@nb.Rect, @engine.PixelBuffer)
  Clip(String)
  Pop
  Link(@nb.Rect, String)
}

///|
struct Page {
  w : Float
  h : Float
  fonts : Fonts
  marks : Array[Mark]
  outlines : Outlines
}

///|
pub fn PdfDocument::page(
  doc : PdfDocument,
  w : Float,
  h : Float,
) -> Page raise PdfError {
  guard w >= 0.001 && h >= 0.001 && w <= 14400 && h <= 14400 else {
    raise InvalidPage
  }
  guard doc.pages.length() < 256 else { raise Limit }
  let p = { w, h, fonts: doc.fonts, marks: [], outlines: doc.outlines, }
  doc.pages.push(p)
  p
}

///|
fn num(x : Double) -> String {
  guard x.is_finite() else { return "!" }
  let n = (x.clamp(min=-2000000, max=2000000) * 1000).round().to_int()
  if n % 1000 == 0 {
    return (n / 1000).to_string()
  }
  let a = n.abs()
  let sign = if n < 0 { "-" } else { "" }
  "\{sign}\{a/1000}.\{(1000+a%1000).to_string()[1:]}"
}

///|
fn path_data(p : @vector.Path) -> String {
  let s = StringBuilder()
  let pt = (v : @vector.Point) => num(v.x) + " " + num(v.y) + " "
  p.visit(
    a => s.write_string(pt(a) + "m "),
    a => s.write_string(pt(a) + "l "),
    (a, b, c) => s.write_string(pt(a) + pt(b) + pt(c) + "c "),
    () => s.write_string("h "),
  )
  s.to_string()
}

///|
pub fn Page::path(p : Page, shape : @vector.Path, color : @nb.Color) -> Unit {
  let data = path_data(shape)
  if color.a() > 0 && !data.contains("!") {
    p.marks.push(Shape(data, color, false))
  }
}

///|
pub fn Page::image(
  p : Page,
  rect : @nb.Rect,
  pixels : @engine.PixelBuffer,
) -> Unit {
  guard (rect.x + rect.y + rect.w + rect.h).is_finite() else { return }
  let b = @engine.PixelBuffer::from_pixels(
    pixels.width_px,
    pixels.height_px,
    pixels.stride,
    pixels.pixels.copy(),
  ).unwrap()
  p.marks.push(Image(rect, b))
}

///|
pub fn Page::link(
  p : Page,
  rect : @nb.Rect,
  url : String,
) -> Unit raise PdfError {
  guard (url.has_prefix("https://") || url.has_prefix("http://")) &&
    url.length() <= 8192 &&
    !url.iter().any(c => c.to_int() <= 32 || c == '\\') else {
    raise InvalidLink
  }
  guard (rect.x + rect.y + rect.w + rect.h).is_finite() else { return }
  p.marks.push(Link(rect, url))
}

///|
pub fn Page::clip(p : Page, r : @nb.Rect) -> Unit {
  let re = [r.x, r.y, r.w, r.h].map(n => num(n.to_double())).join(" ")
  p.marks.push(Clip(re + " re "))
}

///|
pub fn Page::restore(p : Page) -> Unit {
  p.marks.push(Pop)
}

///|
pub fn Page::text(
  p : Page,
  text : String,
  x : Double,
  baseline : Double,
  size : Double,
  color : @nb.Color,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
  rtl~ : Bool = false,
) -> Double raise PdfError {
  if text.is_empty() || !(x + baseline + size).is_finite() {
    return 0
  }
  let weight = match format.weight() {
    Regular => 400
    Medium => 500
    Semibold => 600
    Bold => 700
  }
  let flags = if format.italic() { 5.0 } else { 4.0 }
  let name = format.family().outline_name()
  guard size > 0 && size <= 14400 && text.length() <= 65536 else { raise Limit }
  let key = "\{name}/\{weight}/\{flags}/\{size}/\{rtl}/\{text}"
  if p.fonts.runs.get(key) is Some((width, line)) {
    p.marks.push(Line(line, x, baseline, size, color))
    return width
  }
  let line = []
  let data = (p.outlines)(
    text,
    name,
    [
      text.length().to_double(),
      name.length().to_double(),
      size,
      weight.to_double(),
      flags,
    ],
    rtl,
  )
  let glyphs = @vector.outline_paths(data) catch { _ => raise MissingResource }
  guard !glyphs.is_empty() && glyphs.all(g => g.0 >= 0 && g.0 < text.length()) else {
    raise MissingResource
  }
  let ends = glyphs.map(g => g.0)
  ends.sort()
  let next : Map[Int32, Int32] = Map([])
  ends.push(text.length())
  for i in 0..<glyphs.length() {
    next[ends[i]] = ends[i + 1]
  }
  for i, g in glyphs {
    let (at, dx, path) = g
    let adv = (if i + 1 < glyphs.length() { glyphs[i + 1].1 } else { data[0] }) -
      dx
    let chars = text[at:next[at]].to_owned()
    let glyph = (chars, path_data(path), size, adv)
    guard !glyph.1.contains("!") && adv.is_finite() else {
      raise MissingResource
    }
    let ids = p.fonts.ids
    if !ids.contains(glyph) {
      guard ids.length() < 8160 else { raise Limit }
      ids[glyph] = ids.length()
    }
    line.push(ids[glyph])
  }
  if p.fonts.runs.length() < 1024 {
    p.fonts.runs[key] = (data[0], line)
  }
  p.marks.push(Line(line, x, baseline, size, color))
  data[0]
}

///|
pub fn Page::box(
  p : Page,
  r : @nb.Rect,
  color : @nb.Color,
  radii~ : (Float, Float, Float, Float) = (0, 0, 0, 0),
  clip~ : Bool = false,
  border? : (Float, @nb.Color),
) -> Unit {
  fn rounded(inset : Double) -> String {
    let path = @vector.Path::new()
    let (a, b, c, d) = radii
    let radius = (n : Float) => (n.to_double() - inset).max(0)
    path.round_rect(
      {
        x: r.x.to_double() + inset,
        y: r.y.to_double() + inset,
        w: r.w.to_double() - 2 * inset,
        h: r.h.to_double() - 2 * inset,
      },
      radius(a),
      radius(b),
      radius(c),
      radius(d),
    )
    path_data(path)
  }
  let outer = rounded(0)
  if clip {
    p.marks.push(Clip(outer))
    return
  }
  if outer.contains("!") {
    return
  }
  let mut fill = outer
  if border is Some((width, ink)) && width > 0 {
    fill = if width * 2 >= r.w.min(r.h) {
      ""
    } else {
      rounded(width.to_double())
    }
    p.marks.push(Shape(outer + fill, ink, true))
  }
  if color.a() > 0 && fill != "" {
    p.marks.push(Shape(fill, color, false))
  }
}
