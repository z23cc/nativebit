///|
pub suberror TextError {
  NoOutlines
  ColorGlyph
  InvalidText
}

///|
pub(all) enum TextAnchor {
  Start
  Middle
  End
}

///|
pub struct TextLabel {
  width : Double
  ascent : Double
  descent : Double
  priv rtl : Bool
  priv path : Path
}

///|
#derive(Eq, Hash)
priv struct LabelKey {
  text : String
  size : Double
  family : String
  weight : Int32
  italic : Bool
  rtl : Bool
}

///|
struct TextCache {
  glyphs : ((FontQuery) -> FixedArray[Double])?
  epoch : () -> UInt32
  labels : Map[LabelKey, TextLabel]
  mut current : UInt32
  mut cost : Int32
}

///|
/// Keep one per font provider, outside the draw callback.
pub fn TextCache::new(
  glyphs? : (FontQuery) -> FixedArray[Double],
  epoch~ : () -> UInt32 = () => 0U,
) -> TextCache {
  { glyphs, epoch, labels: Map([]), current: 0U, cost: 0, }
}

///|
/// Shape one line in logical units. No pixels are touched.
pub fn TextCache::measure(
  self : TextCache,
  text : String,
  size~ : Double,
  family~ : String = "system-ui",
  weight~ : Int32 = 400,
  italic~ : Bool = false,
  rtl~ : Bool = false,
) -> TextLabel raise TextError {
  guard size > 0 &&
    size < 1.0e6 &&
    weight >= 1 &&
    weight <= 1000 &&
    !text.contains("\n") &&
    !text.contains("\r") else {
    raise InvalidText
  }
  let key : LabelKey = { text, size, family, weight, italic, rtl, }
  let epoch = (self.epoch)()
  if epoch == self.current {
    if self.labels.get(key) is Some(l) {
      return l
    }
  } else {
    self.labels.clear()
    self.cost = 0
    self.current = epoch
  }
  let path = Path::new()
  if text.is_empty() {
    return { width: 0, ascent: 0, descent: 0, rtl, path, }
  }
  guard self.glyphs is Some(get) else { raise NoOutlines }
  let span : FontSpan = {
    length: text.length(),
    family,
    size,
    weight,
    italic,
    ligatures: true,
  }
  let data = get({ text, spans: [span], rtl, })
  guard data.length() >= 10 else { raise NoOutlines }
  let run : GlyphRun = { data, i: 0, }
  let width = run.next()
  let metrics = run.metrics()
  if run.paths((_, x, y) => Some((path, Affine::translate(x, y)))) {
    raise ColorGlyph
  }
  // Native hosts can leave spare capacity after the last command.
  guard run.i <= data.length() else { raise NoOutlines }
  let label : TextLabel = {
    width,
    ascent: metrics.ascent,
    descent: metrics.descent,
    rtl,
    path,
  }
  // Bound retained work both for many short labels and for long, complex outlines.
  let cost = run.i + text.length() + family.length()
  if self.labels.length() >= 512 || self.cost + cost > 1000000 {
    self.labels.clear()
    self.cost = 0
  }
  if cost <= 1000000 {
    self.labels[key] = label
    self.cost += cost
  }
  label
}

///|
/// The baseline is at y. Start and End follow the direction of the line.
pub fn Canvas::text(
  self : Canvas,
  label : TextLabel,
  x : Double,
  y : Double,
  paint : Paint,
  anchor~ : TextAnchor = Start,
  stroke? : StrokeStyle,
) -> Unit {
  guard x.is_finite() && y.is_finite() else { return }
  let offset = match anchor {
    Middle => label.width / 2
    Start => if label.rtl { label.width } else { 0 }
    End => if label.rtl { 0 } else { label.width }
  }
  let path = label.path.transform(Affine::translate(x - offset, y))
  match stroke {
    None => self.fill(path, paint)
    Some(style) => self.stroke(path, paint, style)
  }
}
