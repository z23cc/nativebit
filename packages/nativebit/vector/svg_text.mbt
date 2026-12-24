///|
/// One line of text, for the function that `parse_svg` takes. The spans cover all of it.
///
/// One without text asks whether the family of its only span is installed. Any numbers mean yes, and
/// the first is the work that a new letter costs the host, in the unit of `Work`.
pub(all) struct FontQuery {
  text : String
  spans : Array[FontSpan]
  /// Whether the line reads from the right.
  rtl : Bool
}

///|
/// A stretch of a line in one font.
pub(all) struct FontSpan {
  /// In UTF-16 code units.
  length : Int32
  /// The first wanted family that is installed. It may be a generic one like `sans-serif`.
  family : String
  size : Double
  /// 1 to 1000. 400 is regular and 700 bold.
  weight : Int32
  italic : Bool
  /// False for spaced text, where joined letters would stay together.
  ligatures : Bool
}

///|
/// The families and `spans` as `platform/common/nb_outline.h` describes them.
pub fn FontQuery::packed(q : FontQuery) -> (String, FixedArray[Double]) {
  let families = StringBuilder()
  let spans : Array[Double] = []
  let mut end = 0
  let mut names = 0
  for s in q.spans {
    families.write_string(s.family)
    end += s.length
    names += s.family.length()
    let flags = (if s.italic { 1 } else { 0 }) |
      (if s.ligatures { 0 } else { 2 })
    spans.append([
      end.to_double(),
      names.to_double(),
      s.size,
      s.weight.to_double(),
      flags.to_double(),
    ])
  }
  (families.to_string(), FixedArray::from_array(spans))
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
  ascent : Double
  descent : Double
  x_height : Double
  underline : Double
  strike : Double
  thickness : Double
  sub : Double
  super_ : Double
}

///|
fn GlyphRun::metrics(g : GlyphRun) -> Metrics {
  {
    ascent: g.next(),
    descent: g.next(),
    x_height: g.next(),
    underline: g.next(),
    strike: g.next(),
    thickness: g.next(),
    sub: g.next(),
    super_: g.next(),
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
      g.i += 1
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
  /// Those of them that are clipped, masked, filtered or blended as one, from the outside.
  groups : Array[Node]
}

///|
let plain_text : TextStyle = TextStyle::new()

///|
/// The properties that change `TextStyle` for the text inside of an element.
let text_keys : Array[String] = [
  "font-family", "font-weight", "font-style", "letter-spacing", "word-spacing", "text-anchor",
  "direction", "dominant-baseline", "text-decoration", "xml:space",
]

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
    // Letters have holes and no markers, whatever is set around them.
    props: [
      FillRule(NonZero),
      ClipRule(NonZero),
      MarkerStart(""),
      MarkerMid(""),
      MarkerEnd(""),
    ],
    groups: [],
  }
}

///|
/// The style in `n`. `inside` is false for a `text`, which hands on its own paint by itself, and
/// for the elements around it. It is read wherever `n` is shown, so a long value counts as none.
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
  let props = if inside && !n.props.is_empty() {
    s.props +
    n.props.filter(p => {
      !(p
      is (FillRule(_)
      | ClipRule(_)
      | MarkerStart(_)
      | MarkerMid(_)
      | MarkerEnd(_)))
    })
  } else {
    s.props
  }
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
      Some(v) if inside && v != "baseline" => s.shifts + [(v, s.size)]
      _ => s.shifts
    },
    baseline: match get("alignment-baseline") {
      Some(v) if inside && v != "auto" && v != "baseline" => v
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
    groups: if inside && n.effects {
      let group = Node::new("", "tspan", n.attrs, n.pos)
      group.effects = true
      group.props = n.props
      group.cost = n.cost
      // It joins the shapes with the first of its own.
      group.shown = false
      s.groups + [group]
    } else {
      s.groups
    },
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
  (s.letter == 0) == (t.letter == 0) &&
  (physical_equal(s.families, t.families) || s.families == t.families)
}

///|
/// Whether a `text` looks the same inside of both.
fn TextStyle::same(s : TextStyle, t : TextStyle) -> Bool {
  physical_equal(s, t) ||
  (
    s.same_font(t) &&
    s.letter == t.letter &&
    s.word == t.word &&
    s.anchor == t.anchor &&
    s.rtl == t.rtl &&
    s.baseline == t.baseline &&
    s.keep_space == t.keep_space &&
    s.lines.map(line => line.0) == t.lines.map(line => line.0)
  )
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
  /// The metrics of its font, once the line is laid out.
  mut metrics : Metrics?
}

///|
/// Letters between two jumps, laid out by the host.
priv struct TextLine {
  data : GlyphRun
  width : Double
  /// The letter that each code unit belongs to.
  owners : Array[Int32]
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
/// The fonts of the host, for one file and the files in it.
priv struct Fonts {
  glyphs : (FontQuery) -> FixedArray[Double]
  /// The first number of the answer for each family that was asked for, or -1 when it is missing.
  prices : Map[String, Int32]
  /// The fonts and the letters in them that the host was asked for.
  known : Map[String, Int32]
}

///|
fn Fonts::new(glyphs : (FontQuery) -> FixedArray[Double]) -> Fonts {
  { glyphs, prices: Map([]), known: Map([]), }
}

///|
/// The first of `names` that is installed, or `serif`, and what a new letter costs the host. A file
/// asks the host only once for each name.
fn Fonts::first(
  f : Fonts,
  names : Array[String],
  work : Work,
) -> (String, Int32) {
  for name in names + ["serif"] {
    if !work.spend(8) {
      break
    }
    let price = f.prices.get_or_init(name, () => {
      // CoreText takes most of a millisecond to find that there is none.
      ignore(work.spend(80000))
      let span : FontSpan = {
        length: 0,
        family: name,
        size: 16,
        weight: 400,
        italic: false,
        ligatures: true,
      }
      let answer = (f.glyphs)({ text: "", spans: [span], rtl: false, })
      if answer.is_empty() {
        -1
      } else {
        answer[0].to_int()
      }
    })
    if price >= 0 {
      return (name, price)
    }
  }
  ("serif", 0)
}

///|
/// Charge what the host does for `letters` in the font of `span`. Those that it knows cost it little,
/// but those outside of the ranges here may join others to something new.
fn Fonts::charge(
  f : Fonts,
  span : FontSpan,
  letters : ArrayView[Letter],
  price : Int32,
  work : Work,
  pos : Int32,
) -> Unit raise SvgError {
  let { family, size, weight, italic, .. } = span
  // Its bits, as the code that writes a Double takes 5 KB in a page.
  let size = size.reinterpret_as_uint64()
  let font = "\{family}/\{size}/\{weight}/\{italic}/"
  // To make a font ready is as much as a letter.
  if !f.known.contains(font) {
    f.known[font] = 0
    work.charge(pos, price)
  }
  for l in letters {
    let c = l.code
    let name = "\{font}\{c}"
    let cost = if !f.known.contains(name) {
      f.known[name] = 0
      price
    } else if c
      is ('\u{0}'..<='\u{2ff}'
      | '\u{370}'..<='\u{52f}'
      | '\u{3041}'..<='\u{d7a3}') {
      price / 10
    } else {
      price / 3
    }
    work.charge(pos, cost)
  }
}

///|
/// What laying out a `text` takes.
priv struct Typesetter {
  fonts : Fonts
  work : Work
  unsupported : Array[String]
}

///|
/// Make the letters of `n`, a `text`, into ordinary paths for the place where it is shown, unless
/// that was done for the same surroundings.
fn Typesetter::place(
  t : Typesetter,
  n : Node,
  around : Space,
) -> Unit raise SvgError {
  if !n.given.same(around) {
    n.resolve(around)
  }
  let space = n.space(around)
  if n.placed is Some(old) && old.same(space) && old.text.same(space.text) {
    return
  }
  n.placed = Some(space)
  t.work.charge(n.pos, 64 + n.cost)
  let base = { ..space.text, size: space.font, }
  let letters : Array[Letter] = []
  t.letters(n, n.parts, space, base, letters)
  if letters.last() is Some({ code: ' ', style: { keep_space: false, .. }, .. }) {
    ignore(letters.pop())
  }
  let frame = Extent::new()
  let out : Array[Node] = []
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
    let start = from
    from = end
    guard t.line(letters, start, end, base.rtl, n.pos) is Some(line) else {
      continue
    }
    let mut width = line.width
    for i in start..<end {
      width += letters[i].dx.unwrap_or(0) + letters[i].spacing()
    }
    // Spacing goes between letters only.
    width -= letters[end - 1].spacing()
    let mut stretch = 1.0
    let mut gap = 0.0
    if n.length("textLength") is Some(want) && want >= 0 && width > 0 {
      if start > 0 || end < letters.length() {
        report(t.unsupported, "textLength")
      } else if attr(n.attrs, "lengthAdjust") == "spacingAndGlyphs" {
        stretch = want / width
      } else if end - start > 1 {
        gap = (want - width) / (end - start - 1).to_double()
      }
    }
    let style = letters[start].style
    let anchor = if style.rtl { 1.0 - style.anchor } else { style.anchor }
    let place : Placer = {
      work: t.work,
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
    if place.line(line, start, end) {
      report(t.unsupported, "text: color glyphs")
    }
    // The letters may go back over each other, so where they start is not always the lowest place.
    let shift = x +
      letters[start].dx.unwrap_or(0) * stretch -
      place.lo -
      anchor * (place.hi - place.lo)
    if place.frame.rect() is Some(r) {
      frame.add(Affine::translate(shift, 0), r)
    }
    for item in place.out {
      let (k, groups) = item
      if k.path is Some(p) && shift.abs() > 1.0e-9 {
        k.path = Some(p.transform(Affine::translate(shift, 0)))
      }
      let mut to = out
      for group in groups {
        if !group.shown {
          group.shown = true
          to.push(group)
        }
        to = group.children
      }
      to.push(k)
    }
    x = place.x + shift
    y = place.y
  }
  n.children = out
  n.box = frame.rect()
  // Paint and effects refer to the whole text.
  let rest = out.copy()
  while rest.pop() is Some(k) {
    k.box = n.box
    rest.append(k.children)
  }
}

///|
/// The letters in `parts`, which are in `n`, with the places that `n` gives them.
fn Typesetter::letters(
  t : Typesetter,
  n : Node,
  parts : Array[Node],
  space : Space,
  style : TextStyle,
  letters : Array[Letter],
) -> Unit raise SvgError {
  let start = letters.length()
  for k in parts {
    match k.tag {
      "#text" => {
        let text = attr(k.attrs, "")
        t.work.charge(k.pos, text.length() * 256)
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
            metrics: None,
          })
        }
      }
      "tspan" | "a" =>
        if k.shown {
          t.work.charge(k.pos, 64 + k.cost)
          if !k.given.same(space) {
            k.resolve(space)
          }
          let inner = { ..space, font: k.font, }
          t.letters(k, k.children, inner, style.enter(k, true), letters)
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
/// Ask for the outlines of the letters from `from` to `end` as one line, so that the host orders
/// and joins them across all their fonts.
fn Typesetter::line(
  t : Typesetter,
  letters : Array[Letter],
  from : Int32,
  end : Int32,
  rtl : Bool,
  pos : Int32,
) -> TextLine? raise SvgError {
  let text = StringBuilder()
  let owners : Array[Int32] = []
  let spans : Array[FontSpan] = []
  // The first letter of each span.
  let heads : Array[Int32] = []
  let mut start = from
  while start < end {
    let style = letters[start].style
    let before = owners.length()
    let mut i = start
    while i < end && letters[i].style.same_font(style) {
      if style.size > 0 {
        text.write_char(letters[i].code)
        for _ in 0..<letters[i].code.utf16_len() {
          owners.push(i)
        }
      }
      i += 1
    }
    if style.size > 0 {
      // Every span costs the host a lookup of its font.
      t.work.charge(pos, 5000)
      let (family, price) = t.fonts.first(style.families, t.work)
      let span : FontSpan = {
        length: owners.length() - before,
        family,
        size: style.size,
        weight: style.weight,
        italic: style.italic,
        ligatures: style.letter == 0,
      }
      if price > 0 {
        t.fonts.charge(span, letters[start:i], price, t.work, pos)
      }
      heads.push(start)
      spans.push(span)
    }
    start = i
  }
  if spans.is_empty() {
    return None
  }
  let data : GlyphRun = {
    data: (t.fonts.glyphs)({ text: text.to_string(), spans, rtl, }),
    i: 0,
  }
  if data.data.is_empty() {
    report(t.unsupported, "text")
    return None
  }
  t.work.charge(pos, data.data.length() * 4)
  let width = data.next()
  for k, head in heads {
    let metrics = data.metrics()
    for i in head..<(if k + 1 < heads.length() { heads[k + 1] } else { end }) {
      letters[i].metrics = Some(metrics)
    }
  }
  Some({ data, width, owners, })
}

///|
/// Where the next letter of a line goes.
priv struct Placer {
  work : Work
  /// The shapes, with the groups that each is in.
  out : Array[(Node, Array[Node])]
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
/// Add the shapes of a line. True when a glyph has colors in the place of an outline.
fn Placer::line(p : Placer, line : TextLine, from : Int32, end : Int32) -> Bool {
  let { data, width, owners, } = line
  // A letter moves with all that come before it in the text, on whichever side they stand.
  let moves : Array[(Double, Double)] = []
  let mut dx = 0.0
  let mut dy = 0.0
  for i in from..<end {
    dx += p.letters[i].dx.unwrap_or(0)
    dy += p.letters[i].dy.unwrap_or(0)
    moves.push((dx, dy))
  }
  // The space added between the letters so far, from left to right.
  let mut space = 0.0
  let place = (i : Int32, x : Double) => {
    p.x + (x + space + moves[i - from].0) * p.stretch
  }
  let mut part : TextPart? = None
  let mut cluster = -1
  // The letter of the cluster, and where the host put that.
  let mut now = from
  let mut origin = 0.0
  let close = (x : Double) => {
    if part is Some(t) {
      let (left, right) = (place(now, origin), place(now, x))
      t.bar(left, right, p.y + moves[now - from].1)
      p.lo = p.lo.min(left)
      p.hi = p.hi.max(right)
      space += p.letters[now].spacing() + p.gap
    }
  }
  let colored = data.paths((at, x, y) => {
    if at != cluster {
      close(x)
      cluster = at
      origin = x
      now = owners.get(at).unwrap_or(from)
      let l = p.letters[now]
      if !(part is Some(t) && physical_equal(l.style, t.style)) {
        if part is Some(t) {
          p.finish(t)
        }
        part = l.metrics.map(metrics => TextPart::{
          metrics,
          style: l.style,
          shape: Path::new(),
          bars: [],
        })
      }
    }
    guard part is Some(t) else { return None }
    let turn = p.letters[now].turn.unwrap_or(0) * @math.PI / 180
    let base = p.y + moves[now - from].1 + t.style.drop(t.metrics)
    let matrix = Affine::translate(place(now, origin), base)
      .multiply(Affine::scale(p.stretch, 1))
      .multiply(Affine::rotate(turn))
      .multiply(Affine::translate(x - origin, y))
    Some((t.shape, matrix))
  })
  close(width)
  if part is Some(t) {
    p.finish(t)
  }
  p.x += (width + space + dx) * p.stretch
  p.y += dy
  colored
}

///|
/// Letters side by side that are painted alike.
priv struct TextPart {
  metrics : Metrics
  style : TextStyle
  shape : Path
  /// The left, the right and the baseline of each stretch at one height.
  bars : Array[(Double, Double, Double)]
}

///|
/// A letter from `l` to `r`. It makes the last stretch longer, over a gap too.
fn TextPart::bar(t : TextPart, l : Double, r : Double, y : Double) -> Unit {
  match t.bars.last() {
    Some((from, to, base)) if base == y && l >= from =>
      t.bars[t.bars.length() - 1] = (from, to.max(r), y)
    _ => if r > l { t.bars.push((l, r, y)) }
  }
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
        p.add(path, item.1, t.style)
      }
    }
  }
  line("underline", m.underline)
  line("overline", -m.ascent)
  p.add(t.shape, t.style.props, t.style)
  line("line-through", -m.strike)
}

///|
fn Placer::add(
  p : Placer,
  path : Path,
  props : Array[Prop],
  style : TextStyle,
) -> Unit {
  p.work.keep(2000 + path.commands.length() * 80)
  if path.commands.is_empty() || !p.work.spend(64) {
    return
  }
  let n = Node::new("", "", Map([]), 0)
  n.path = Some(path)
  n.props = props
  n.cost = props.length() * 2
  p.out.push((n, style.groups))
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

///|
/// Decode host glyphs once in visual order. SVG can position each cluster separately.
fn GlyphRun::paths(
  data : GlyphRun,
  place : (Int32, Double, Double) -> (Path, Affine)?,
) -> Bool {
  let mut colored = false
  for _ in 0..<data.next().to_int() {
    if data.i >= data.data.length() {
      data.i += 1
      break
    }
    let at = data.next().to_int()
    let x = data.next()
    let y = data.next()
    colored = data.next() != 0 || colored
    if place(at, x, y) is Some((path, matrix)) {
      data.outline(path, matrix)
    } else {
      data.outline(Path::new(), Affine::identity())
    }
  }
  colored
}
