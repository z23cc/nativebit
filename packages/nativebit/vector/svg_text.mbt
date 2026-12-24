///|
/// A piece of text in one font, for the function that `parse_svg` takes.
pub(all) struct FontQuery {
  text : String
  /// Wanted font families, the first choice first. They may be generic ones like `sans-serif`.
  families : Array[String]
  size : Double
  /// 1 to 1000. 400 is regular and 700 bold.
  weight : Int32
  italic : Bool
  /// False for spaced text, where joined letters would stay together.
  ligatures : Bool
  rtl : Bool
}

///|
/// What the host answered: its numbers in the order of `platform/common/nb_outline.h`.
priv struct GlyphRun {
  data : FixedArray[Double]
  mut i : Int32
}

///|
fn GlyphRun::next(g : GlyphRun) -> Double {
  let v = if g.i < g.data.length() { g.data[g.i] } else { 0.0 }
  g.i += 1
  if v.abs() < 1.0e9 {
    v
  } else {
    0
  }
}

///|
priv struct Metrics {
  width : Double
  ascent : Double
  descent : Double
  x_height : Double
  underline : Double
  strike : Double
  thickness : Double
  sub : Double
  super_ : Double
  glyphs : Int32
}

///|
fn GlyphRun::metrics(g : GlyphRun) -> Metrics {
  {
    width: g.next(),
    ascent: g.next(),
    descent: g.next(),
    x_height: g.next(),
    underline: g.next(),
    strike: g.next(),
    thickness: g.next(),
    sub: g.next(),
    super_: g.next(),
    glyphs: g.next().to_int(),
  }
}

///|
/// Read one outline, moved by `m`, to the end of `p`.
fn GlyphRun::outline(g : GlyphRun, p : Path, m : Affine) -> Unit {
  let point = () => {
    let x = g.next()
    m.apply(x, g.next())
  }
  for _ in 0..<g.next().to_int() {
    if g.i >= g.data.length() {
      break
    }
    match g.next().to_int() {
      0 => {
        let a = point()
        p.move_to(a.x, a.y)
      }
      1 => {
        let a = point()
        p.line_to(a.x, a.y)
      }
      2 => {
        let a = point()
        let b = point()
        p.quad_to(a.x, a.y, b.x, b.y)
      }
      3 => {
        let a = point()
        let b = point()
        let c = point()
        p.cubic_to(a.x, a.y, b.x, b.y, c.x, c.y)
      }
      _ => p.close()
    }
  }
}

///|
/// The properties of an element that only text uses.
priv struct TextStyle {
  families : Array[String]
  weight : Int32
  italic : Bool
  size : Double
  letter : Double
  word : Double
  /// The part of the width that is before the given position.
  anchor : Double
  rtl : Bool
  /// Shifts of the baseline from the outside to the inside, with the font each refers to.
  shifts : Array[(String, Double)]
  baseline : String
  keep_space : Bool
  /// The lines through or along the text and what they are painted with.
  lines : Array[(String, Array[Prop])]
  /// What the elements inside of `text` set.
  props : Array[Prop]
}

///|
fn TextStyle::new() -> TextStyle {
  {
    families: [],
    weight: 400,
    italic: false,
    size: 16,
    letter: 0,
    word: 0,
    anchor: 0,
    rtl: false,
    shifts: [],
    baseline: "",
    keep_space: false,
    lines: [],
    props: [],
  }
}

///|
/// The style in `n`. `inside` is false for the elements around the `text`. Every text reads
/// all of them again, so a long value counts as none.
fn TextStyle::enter(s : TextStyle, n : Node, inside : Bool) -> TextStyle {
  let get = (key : String) => {
    match n.attrs.get(key) {
      Some(v) if v.length() < 1000 && v != "inherit" =>
        Some(v.trim().to_owned())
      _ => None
    }
  }
  let space = (key : String, old : Double) => {
    match get(key) {
      Some("normal") => 0.0
      Some(v) => measure(v, diagonal(n.given.view), n.font).unwrap_or(old)
      None => old
    }
  }
  let props = if inside { s.props + n.props } else { s.props }
  {
    families: match get("font-family") {
      Some(v) => families(v)
      None => s.families
    },
    weight: match get("font-weight") {
      Some("normal") => 400
      Some("bold") => 700
      Some("bolder") =>
        if s.weight < 350 {
          400
        } else if s.weight < 550 {
          700
        } else {
          900
        }
      Some("lighter") =>
        if s.weight < 550 {
          100
        } else if s.weight < 750 {
          400
        } else {
          700
        }
      Some(v) =>
        match ratio(v) {
          Some(k) if k >= 1 && k <= 1000 => k.to_int()
          _ => s.weight
        }
      None => s.weight
    },
    italic: match get("font-style") {
      Some(v) => v == "italic" || v.has_prefix("oblique")
      None => s.italic
    },
    size: n.font,
    letter: space("letter-spacing", s.letter),
    word: space("word-spacing", s.word),
    anchor: match get("text-anchor") {
      Some("start") => 0
      Some("middle") => 0.5
      Some("end") => 1
      _ => s.anchor
    },
    rtl: match get("direction") {
      Some(v) => v == "rtl"
      None => s.rtl
    },
    shifts: match get("baseline-shift") {
      Some(v) if inside && n.tag != "text" && v != "baseline" =>
        s.shifts + [(v, s.size)]
      _ => s.shifts
    },
    baseline: match get("alignment-baseline") {
      Some(v) if inside && n.tag != "text" && v != "auto" && v != "baseline" =>
        v
      _ =>
        match get("dominant-baseline") {
          None | Some("no-change") => s.baseline
          Some(v) => v
        }
    },
    keep_space: match n.attrs.get("xml:space") {
      Some(v) => v == "preserve"
      None => s.keep_space
    },
    lines: match get("text-decoration") {
      Some("none") | None => s.lines
      Some(v) => s.lines + [(v, props)]
    },
    props,
  }
}

///|
fn families(s : String) -> Array[String] {
  s
  .split(",")
  .map(f => f.trim(chars=" \"'").to_owned())
  .filter(f => f != "")
  .to_array()
}

///|
/// Whether letters of both styles can be joined and moved together.
fn TextStyle::same_font(s : TextStyle, t : TextStyle) -> Bool {
  s.size == t.size &&
  s.weight == t.weight &&
  s.italic == t.italic &&
  s.rtl == t.rtl &&
  (s.letter == 0) == (t.letter == 0) &&
  s.families == t.families
}

///|
/// How far down the baseline of the text goes.
fn TextStyle::drop(s : TextStyle, m : Metrics) -> Double {
  let mut y = match s.baseline {
    "middle" => m.x_height / 2
    "central" => (m.ascent - m.descent) / 2
    "hanging" => m.ascent * 0.8
    "mathematical" => m.ascent / 2
    "text-before-edge" | "before-edge" | "text-top" | "top" => m.ascent
    "text-after-edge"
    | "after-edge"
    | "text-bottom"
    | "bottom"
    | "ideographic" => -m.descent
    _ => 0.0
  }
  for shift in s.shifts {
    let (v, size) = shift
    let k = size / s.size
    y -= match v {
      "sub" => -m.sub * k
      "super" => m.super_ * k
      _ => measure(v, size, size).unwrap_or(0)
    }
  }
  y
}

///|
priv struct Letter {
  code : Char
  style : TextStyle
  mut x : Double?
  mut y : Double?
  mut dx : Double?
  mut dy : Double?
  mut turn : Double?
}

///|
/// Pieces of text with one font and without a jump in between.
priv struct TextRun {
  from : Int32
  end : Int32
  data : GlyphRun
  metrics : Metrics
}

///|
let text_missing : Array[String] = [
  "writing-mode", "font-variant", "font-stretch", "font-feature-settings", "font-variation-settings",
  "font-kerning", "unicode-bidi", "glyph-orientation-vertical", "font-size-adjust",
  "textLength",
]

///|
/// Report what `n` asks for that the text is drawn without.
fn Builder::check_text(b : Builder, n : Node) -> Unit {
  for key in text_missing {
    if n.attrs.get(key) is Some(v) &&
      !(v
      is ("normal"
      | "auto"
      | "none"
      | "inherit"
      | "lr"
      | "lr-tb"
      | "rl-tb"
      | "horizontal-tb"
      | "embed")) &&
      !(key == "textLength" && n.tag == "text") {
      report(b.unsupported, key)
    }
  }
}

///|
/// Put the shapes of its letters in the place of what is in `n`, a `text`. They are ordinary
/// paths from here on.
fn Builder::text(b : Builder, n : Node) -> Unit raise SvgError {
  let parts = n.children.copy()
  n.children.clear()
  guard b.glyphs is Some(glyphs) else {
    report(b.unsupported, "text")
    return
  }
  if !b.work.spend(b.path.length() * 64) {
    raise Limit(n.pos, WorkLimit)
  }
  let mut style = TextStyle::new()
  for k in b.path {
    style = style.enter(k, physical_equal(k, n))
    b.check_text(k)
  }
  // The `text` hands on its own paint by itself.
  let style = {
    ..style,
    props: [],
    lines: style.lines.map(line => (line.0, [])),
  }
  let letters : Array[Letter] = []
  b.letters(n, parts, style, letters)
  if letters.last() is Some({ code: ' ', style: { keep_space: false, .. }, .. }) {
    ignore(letters.pop())
  }
  let frame = Extent::new()
  let out = n.children
  let mut from = 0
  let mut x = 0.0
  let mut y = 0.0
  while from < letters.length() {
    let mut end = from + 1
    while end < letters.length() &&
          letters[end].x is None &&
          letters[end].y is None {
      end += 1
    }
    x = letters[from].x.unwrap_or(x)
    y = letters[from].y.unwrap_or(y)
    let runs = b.runs(glyphs, letters, from, end, n.pos)
    let mut width = 0.0
    for run in runs {
      width += run.metrics.width
    }
    for i in from..<end {
      width += letters[i].dx.unwrap_or(0) + letters[i].spacing()
    }
    // Spacing goes between letters only.
    width -= letters[end - 1].spacing()
    let mut stretch = 1.0
    let mut gap = 0.0
    if n.length("textLength") is Some(want) && want >= 0 && width > 0 {
      if from > 0 || end < letters.length() {
        report(b.unsupported, "textLength")
      } else if attr(n.attrs, "lengthAdjust") == "spacingAndGlyphs" {
        stretch = want / width
      } else if end - from > 1 {
        gap = (want - width) / (end - from - 1).to_double()
      }
    }
    let style = letters[from].style
    let anchor = if style.rtl { 1.0 - style.anchor } else { style.anchor }
    let place : Placer = {
      out: [],
      frame: Extent::new(),
      letters,
      gap,
      stretch,
      lo: 1.0e10,
      hi: -1.0e10,
      x,
      y,
    }
    for run in runs {
      if !b.work.spend(run.data.data.length() * 4) {
        raise Limit(n.pos, WorkLimit)
      }
      if place.run(run) {
        report(b.unsupported, "text: color glyphs")
      }
    }
    // The letters may go back over each other, so where they start is not always the lowest place.
    let shift = x +
      letters[from].dx.unwrap_or(0) * stretch -
      place.lo -
      anchor * (place.hi - place.lo)
    if place.frame.rect() is Some(r) {
      frame.add(Affine::translate(shift, 0), r)
    }
    for k in place.out {
      if k.path is Some(p) && shift.abs() > 1.0e-9 {
        k.path = Some(p.transform(Affine::translate(shift, 0)))
      }
      out.push(k)
    }
    x = place.x + (if place.out.is_empty() { 0 } else { shift })
    y = place.y
    from = end
  }
  n.box = frame.rect()
  for k in out {
    k.box = n.box
  }
}

///|
/// The letters in `parts`, which are in `n`, with the places that `n` gives them.
fn Builder::letters(
  b : Builder,
  n : Node,
  parts : Array[Node],
  style : TextStyle,
  letters : Array[Letter],
) -> Unit raise SvgError {
  let start = letters.length()
  for k in parts {
    match k.tag {
      "#text" => {
        let text = attr(k.attrs, "")
        if !b.work.spend(text.length() * 256) {
          raise Limit(k.pos, WorkLimit)
        }
        for code in text {
          let code = if code is ('\n' | '\t' | '\r') { ' ' } else { code }
          if code == ' ' && !style.keep_space {
            match letters.last() {
              None => continue
              Some(last) => if last.code == ' ' { continue }
            }
          }
          letters.push({
            code,
            style,
            x: None,
            y: None,
            dx: None,
            dy: None,
            turn: None,
          })
        }
      }
      "tspan" | "a" =>
        if k.shown {
          b.check_text(k)
          b.letters(k, k.children, style.enter(k, true), letters)
        }
      _ => ()
    }
  }
  let each = (key : String, extent : Double, set : (Letter, Double) -> Unit) => {
    let mut i = start
    let mut last = 0.0
    for word in attr(n.attrs, key).replace_all(old=",", new=" ").split(" ") {
      if i >= letters.length() {
        break
      }
      if word.trim().is_empty() {
        continue
      }
      let v = if key == "rotate" {
        ratio(word.to_owned())
      } else {
        measure(word.to_owned(), extent, n.font)
      }
      guard v is Some(v) else { break }
      set(letters[i], v)
      last = v
      i += 1
    }
    // The last angle goes for the rest.
    if key == "rotate" && i > start {
      while i < letters.length() {
        set(letters[i], last)
        i += 1
      }
    }
  }
  // The innermost element that has a value for a letter wins. It came first.
  each("x", n.given.view.w, (l, v) => if l.x is None { l.x = Some(v) })
  each("y", n.given.view.h, (l, v) => if l.y is None { l.y = Some(v) })
  each("dx", n.given.view.w, (l, v) => if l.dx is None { l.dx = Some(v) })
  each("dy", n.given.view.h, (l, v) => if l.dy is None { l.dy = Some(v) })
  each("rotate", 0, (l, v) => if l.turn is None { l.turn = Some(v) })
}

///|
fn Letter::spacing(l : Letter) -> Double {
  l.style.letter + (if l.code == ' ' { l.style.word } else { 0 })
}

///|
/// Ask for the outlines of the letters from `from` to `end`, which are in one line.
fn Builder::runs(
  b : Builder,
  glyphs : (FontQuery) -> FixedArray[Double],
  letters : Array[Letter],
  from : Int32,
  end : Int32,
  pos : Int32,
) -> Array[TextRun] raise SvgError {
  let runs : Array[TextRun] = []
  let mut start = from
  while start < end {
    let style = letters[start].style
    let text = StringBuilder()
    let mut i = start
    while i < end && letters[i].style.same_font(style) {
      text.write_char(letters[i].code)
      i += 1
    }
    // A new run costs the host a lookup of its font.
    if !b.work.spend(20000) {
      raise Limit(pos, WorkLimit)
    }
    if style.size > 0 {
      let data : GlyphRun = {
        data: glyphs({
          text: text.to_string(),
          families: style.families,
          size: style.size,
          weight: style.weight,
          italic: style.italic,
          ligatures: style.letter == 0,
          rtl: style.rtl,
        }),
        i: 0,
      }
      if data.data.is_empty() {
        report(b.unsupported, "text")
      } else {
        runs.push({ from: start, end: i, metrics: data.metrics(), data, })
      }
    }
    start = i
  }
  runs
}

///|
/// Where the next letter of a line goes.
priv struct Placer {
  out : Array[Node]
  frame : Extent
  letters : Array[Letter]
  gap : Double
  stretch : Double
  /// The lowest and the highest place that a letter starts or ends at.
  mut lo : Double
  mut hi : Double
  mut x : Double
  mut y : Double
}

///|
fn Placer::reach(p : Placer, x : Double) -> Unit {
  p.lo = p.lo.min(x)
  p.hi = p.hi.max(x)
}

///|
/// Add the shapes of a run. True when a glyph has colors in the place of an outline.
fn Placer::run(p : Placer, run : TextRun) -> Bool {
  let { from, end, data, metrics: m, } = run
  // The letter that each code unit belongs to.
  let owner : Array[Int32] = []
  for i in from..<end {
    for _ in 0..<p.letters[i].code.utf16_len() {
      owner.push(i)
    }
  }
  let mut colored = false
  let mut cluster = -1
  // The letters before this one had their move.
  let mut seen = from
  // Where the letters of the run would start without the space added so far.
  let mut left = p.x
  let mut origin = 0.0
  let part : TextPart = {
    metrics: m,
    style: p.letters[from].style,
    shape: Path::new(),
    bars: [],
    x: p.x,
  }
  let here = () => left + origin * p.stretch
  let step = (i : Int32) => {
    let l = p.letters[i]
    if !physical_equal(l.style, part.style) {
      part.bar(here(), p.y)
      p.finish(part)
      part.style = l.style
    }
    left += l.dx.unwrap_or(0) * p.stretch
    if l.dy is Some(dy) && dy != 0 {
      part.bar(here(), p.y)
      p.y += dy
    }
  }
  for _ in 0..<m.glyphs {
    let at = data.next().to_int()
    let x = data.next()
    let y = data.next()
    colored = data.next() != 0 || colored
    if at != cluster {
      if cluster >= 0 {
        let last = p.letters[owner.get(cluster).unwrap_or(from)]
        p.reach(left + x * p.stretch)
        left += (last.spacing() + p.gap) * p.stretch
      }
      cluster = at
      origin = x
      let i = owner.get(at).unwrap_or(from)
      if i < seen {
        step(i)
      }
      while seen <= i {
        step(seen)
        seen += 1
      }
      p.reach(here())
    }
    let l = p.letters[owner.get(cluster).unwrap_or(from)]
    let place = Affine::translate(here(), p.y + part.style.drop(m))
      .multiply(Affine::scale(p.stretch, 1))
      .multiply(Affine::rotate(l.turn.unwrap_or(0) * @math.PI / 180))
      .multiply(Affine::translate(x - origin, y))
    data.outline(part.shape, place)
  }
  while seen < end {
    step(seen)
    seen += 1
  }
  origin = m.width
  let last = p.letters[end - 1]
  part.bar(here(), p.y)
  p.finish(part)
  p.x = here()
  p.reach(p.x)
  if end < p.letters.length() {
    p.x += (last.spacing() + p.gap) * p.stretch
  }
  colored
}

///|
/// Letters of a run that are painted alike.
priv struct TextPart {
  metrics : Metrics
  mut style : TextStyle
  mut shape : Path
  /// The left, the right and the baseline of each stretch at one height.
  bars : Array[(Double, Double, Double)]
  mut x : Double
}

///|
/// A stretch from the end of the last one to `x`.
fn TextPart::bar(t : TextPart, x : Double, y : Double) -> Unit {
  if x > t.x {
    t.bars.push((t.x, x, y))
  }
  t.x = x
}

///|
fn Placer::finish(p : Placer, t : TextPart) -> Unit {
  let m = t.metrics
  let drop = t.style.drop(m)
  for bar in t.bars {
    let (x, r, y) = bar
    p.frame.add(Affine::identity(), {
      x,
      y: y + drop - m.ascent,
      w: r - x,
      h: m.ascent + m.descent,
    })
  }
  let line = (word : String, y : Double) => {
    for item in t.style.lines {
      if item.0.split(" ").any(w => w == word) {
        let path = Path::new()
        for bar in t.bars {
          let (x, r, base) = bar
          let y = base + drop + y - m.thickness / 2
          path.rect({ x, y, w: r - x, h: m.thickness, })
        }
        p.add(path, item.1)
      }
    }
  }
  line("underline", m.underline)
  line("overline", -m.ascent)
  p.add(t.shape, t.style.props)
  line("line-through", -m.strike)
  t.shape = Path::new()
  t.bars.clear()
}

///|
fn Placer::add(p : Placer, path : Path, props : Array[Prop]) -> Unit {
  if path.commands.is_empty() {
    return
  }
  let n = Node::new("", "", Map([]), 0)
  n.path = Some(path)
  n.props = props +
    [
      FillRule(NonZero),
      ClipRule(NonZero),
      MarkerStart(""),
      MarkerMid(""),
      MarkerEnd(""),
    ]
  p.out.push(n)
}

///|
/// The parts of a `font` shorthand as properties of their own.
fn font_parts(s : String) -> Array[(String, String)] {
  let out : Array[(String, String)] = [
    ("font-style", "normal"),
    ("font-weight", "normal"),
  ]
  let words = s
    .split(" ")
    .map(w => w.to_owned())
    .filter(w => w != "")
    .to_array()
  for i, word in words {
    match word {
      "italic" | "oblique" => out.push(("font-style", word))
      "bold" | "bolder" | "lighter" => out.push(("font-weight", word))
      "normal" => ()
      _ =>
        if ratio(word) is Some(_) && !word.has_suffix("%") {
          out.push(("font-weight", word))
        } else {
          let size = word.split("/").head().unwrap_or("").to_owned()
          out.push(("font-size", size))
          let mut rest = words[i + 1:]
          if rest is [first, .. tail] && first.has_prefix("/") {
            rest = tail
          }
          let names = StringBuilder()
          for w in rest {
            names.write_string(w)
            names.write_char(' ')
          }
          out.push(("font-family", names.to_string()))
          break
        }
    }
  }
  out
}
