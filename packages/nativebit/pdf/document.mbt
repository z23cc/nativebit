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
  Pen(String, @nb.Color, @engine.Stroke, Double)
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
  runs~ : Array[@engine.TextRun] = [],
  links~ : Array[(Int32, Int32, String)] = [],
  start~ : Int32 = 0,
) -> Double raise PdfError {
  if text.is_empty() || !(x + baseline + size).is_finite() {
    return 0
  }
  guard size > 0 && size <= 14400 && text.length() <= 65536 else { raise Limit }
  let weight = (face : @engine.TextFormat) => {
    match face.weight() {
      Regular => 400
      Medium => 500
      Semibold => 600
      Bold => 700
    }
  }
  let key = "\{format.family().outline_name()}/\{weight(format)}/\{format.italic()}/\{size}/\{rtl}/\{text}"
  let plain = runs.is_empty() && links.is_empty()
  if plain && p.fonts.runs.get(key) is Some((width, line)) {
    p.marks.push(Line(line, x, baseline, size, color))
    return width
  }
  let line = []
  let spans = []
  let mut i = start
  let end = start + text.length()
  while i < end {
    let next = runs.iter().find_first(r => r.end > i && r.start < end)
    let (stop, face, scale) = match next {
      Some(r) if r.start <= i =>
        (end.min(r.end), r.face(format), r.scale.to_double())
      _ => (next.map_or(end, r => r.start), format, 1.0)
    }
    let weight = weight(face)
    spans.push(@vector.FontSpan::{
      length: stop - i,
      family: face.family().outline_name(),
      size: size * scale,
      weight,
      italic: face.italic(),
      ligatures: true,
    })
    i = stop
  }
  let (names, spec) = @vector.FontQuery::{ text, spans, rtl, }.packed()
  for i in 0..<spans.length() {
    spec[5 * i + 4] += 4
  }
  let data = (p.outlines)(text, names, spec, rtl)
  let glyphs = @vector.outline_paths(data, spans=spans.length()) catch {
    _ => raise MissingResource
  }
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
    if plain {
      line.push(ids[glyph])
      continue
    }
    let j = start + at
    let run = runs.iter().find_first(r => r.start <= j && j < r.end)
    let ink = run.bind(r => r.color()).unwrap_or(color)
    let rect : @nb.Rect = {
      x: Float::from_double(x + dx),
      y: Float::from_double(baseline - size),
      w: Float::from_double(adv),
      h: Float::from_double(size * 1.2),
    }
    let link = links.iter().find_first(l => l.0 <= j && j < l.1)
    if link is Some(l) {
      p.link(rect, l.2)
    }
    if link is Some(_) || (run is Some(r) && r.underline()) {
      p.box(
        { ..rect, y: Float::from_double(baseline + size / 9), h: rect.h / 20, },
        ink,
      )
    }
    p.marks.push(Line([ids[glyph]], x + dx, baseline, size, ink))
  }
  if plain {
    if p.fonts.runs.length() < 1024 {
      p.fonts.runs[key] = (data[0], line)
    }
    p.marks.push(Line(line, x, baseline, size, color))
  }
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

///|
pub fn Page::strokes(
  p : Page,
  place : @engine.StrokePlace,
  run : @engine.StrokeRun,
) -> Unit {
  let sx = place.sx.to_double()
  let sy = place.sy.to_double()
  let pt = (x : Double, y : Double) => {
    num(place.x.to_double() + x * sx) +
    " " +
    num(place.y.to_double() + y * sy) +
    " "
  }
  for s in run.strokes() {
    let c = s.color.with_opacity(
      Float::from_int(place.opacity_u16.reinterpret_as_int()) / 65535,
    )
    if s.width == s.end_width {
      let curve = pt(s.x0, s.y0) +
        "m " +
        pt(s.x1, s.y1) +
        pt(s.x2, s.y2) +
        pt(s.x3, s.y3) +
        "c "
      p.marks.push(Pen(curve, c, s, sx.abs().min(sy.abs())))
    } else {
      let path = StringBuilder()
      for i in 0..<=65 {
        let t = (if i <= 32 { i } else { 65 - i }).to_double() / 32
        let (x, y) = s.point_at(t)
        let (a, b) = s.point_at((t - 0.001).max(0))
        let (u, v) = s.point_at((t + 0.001).min(1))
        let half = (s.width + (s.end_width - s.width) * t) / 2
        let k = (if i <= 32 { half } else { -half }) /
          @math.hypot(u - a, v - b).max(0.000001)
        path.write_string(
          pt(x + (v - b) * k, y - (u - a) * k) +
          (if i == 0 { "m " } else { "l " }),
        )
      }
      p.marks.push(Shape(path.to_string() + "h ", c, false))
    }
  }
}
