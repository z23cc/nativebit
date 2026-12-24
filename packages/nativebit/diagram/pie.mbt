///|
priv struct Slice {
  label : String
  value : Double
}

///|
priv struct Pie {
  mut title : String
  show_data : Bool
  slices : Array[Slice]
}

///|
fn show_number(v : Double) -> String {
  let whole = v.round()
  if (v - whole).abs() < 0.000000001 && whole.abs() < 9.0e18 {
    return whole.to_int64().to_string()
  }
  let scaled = (v * 100).round().to_int64()
  let sign = if scaled < 0L { "-" } else { "" }
  let a = if scaled < 0L { -scaled } else { scaled }
  let frac = (a % 100L).to_int()
  let tail = if frac == 0 {
    ""
  } else if frac % 10 == 0 {
    ".\{frac / 10}"
  } else if frac < 10 {
    ".0\{frac}"
  } else {
    ".\{frac}"
  }
  "\{sign}\{a / 100L}\{tail}"
}

///|
fn series_color(p : @widgets.Palette, i : Int32) -> @nb.Color {
  let base = [
    p.accent,
    p.success,
    p.info,
    p.warning,
    p.border_error,
    p.text_muted,
  ]
  let c = base[i % base.length()]
  let cycle = i / base.length()
  if cycle == 0 {
    c
  } else {
    let t = (0.3 * cycle.to_double()).min(0.75)
    let mix = (a : Int32, b : Int32) => {
      (a.to_double() * (1 - t) + b.to_double() * t).round().to_int()
    }
    @nb.Color::rgba(
      mix(c.r(), p.bg_surface.r()),
      mix(c.g(), p.bg_surface.g()),
      mix(c.b(), p.bg_surface.b()),
      c.a(),
    )
  }
}

///|
fn chart_label(
  text : String,
  size~ : Float,
  muted~ : Bool = false,
  width~ : Double,
  said~ : String = "",
) -> Label {
  { text, size, muted, width, said, within: -1, }
}

///|
fn chart_title(text : String) -> Label {
  chart_label(text, size=14.0, width=420)
}

///|
fn Reader::number(self : Reader) -> Double raise Refused {
  let mut value = 0.0
  let mut digits = 0
  while self.peek().is_ascii_digit() {
    value = value * 10 + (self.peek().to_int() - 48).to_double()
    self.at += 1
    digits += 1
  }
  guard digits > 0 && digits <= 15 else { raise Refused }
  if self.take(".") {
    let mut place = 0.1
    let mut frac = 0
    while self.peek().is_ascii_digit() {
      value += (self.peek().to_int() - 48).to_double() * place
      place /= 10
      self.at += 1
      frac += 1
    }
    guard frac > 0 else { raise Refused }
  }
  value
}

///|
fn read_pie(r : Reader) -> Pie raise Refused {
  guard r.take("pie") else { raise Refused }
  let mut title = ""
  let mut show_data = false
  // What stands after `pie` on its line.
  for ;; {
    r.blanks()
    if r.is_done() {
      break
    }
    let word = r.word()
    if word == "showdata" && !show_data {
      show_data = true
    } else if word == "title" {
      r.blanks()
      title = bare(r.statement())
      guard title.length() <= max_label else { raise Refused }
      break
    } else {
      raise Refused
    }
  }
  let pie : Pie = { title, show_data, slices: [], }
  for ;; {
    r.run(c => is_blank(c) || c == '\n') |> ignore
    guard r.at < r.text.length() else { break }
    let word = r.word()
    if word is ("acctitle" | "accdescr") {
      guard r.skip_told(brace=word == "accdescr") else { raise Refused }
      continue
    }
    if word == "title" {
      r.blanks()
      pie.title = bare(r.statement())
      guard pie.title.length() <= max_label else { raise Refused }
      continue
    }
    guard word == "" else { raise Refused }
    guard pie.slices.length() < max_nodes else { raise Refused }
    guard r.take("\"") else { raise Refused }
    let label = r.run(c => c != '"' && c != '\n')
    guard r.take("\"") else { raise Refused }
    let label = clean(label)
    guard !label.is_empty() && label.length() <= max_label else {
      raise Refused
    }
    r.blanks()
    guard r.take(":") else { raise Refused }
    r.blanks()
    let value = r.number()
    guard r.is_done() else { raise Refused }
    // A repeated label keeps its first slice, as in Mermaid.
    if !pie.slices.any(s => s.label == label) {
      pie.slices.push({ label, value, })
    }
  }
  guard !pie.slices.is_empty() else { raise Refused }
  let total = pie.slices.fold(init=0.0, (sum, s) => sum + s.value)
  guard total > 0 else { raise Refused }
  pie
}

///|
fn box(x : Double, y : Double, w : Double, h : Double) -> Box {
  { x, y, w, h, }
}

///|
fn seg(
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
  width : Double,
  color : @nb.Color,
) -> @engine.Stroke {
  @engine.Stroke::line(x0, y0, x1, y1, width~, color~)
}

///|
fn curve(
  a : (Double, Double),
  b : (Double, Double),
  c : (Double, Double),
  d : (Double, Double),
  width : Double,
  color : @nb.Color,
) -> @engine.Stroke {
  @engine.Stroke::curve(a.0, a.1, b.0, b.1, c.0, c.1, d.0, d.1, width~, color~)
}

///|
fn bg_paints(
  count : Int32,
  radius : Float,
  color : (Int32, @widgets.Palette) -> @nb.Color,
) -> Array[(@widgets.Palette, Box) -> @engine.PaintStyle] {
  let paints = []
  for i in 0..<count {
    paints.push((p, _) => {
      let corners = @nb.Corners::all(radius)
      { ..@engine.PaintStyle::default(), bg: color(i, p), radius: corners, }
    })
  }
  paints
}

///|
fn Pie::diagram(self : Pie, say : (Said) -> String) -> Diagram {
  let total = self.slices.fold(init=0.0, (sum, s) => sum + s.value)
  let texts : Array[Label] = []
  if self.title != "" {
    texts.push(chart_title(self.title))
  }
  let title_at = texts.length()
  self.slices.each(slice => {
    let pct = slice.value / total * 100
    let said = say(Slice(slice.label, slice.value, pct))
    let text = if self.show_data {
      "\{slice.label} : \{show_number(slice.value)} (\{show_number(pct)}%)"
    } else {
      "\{slice.label} (\{show_number(pct)}%)"
    }
    texts.push(chart_label(text, size=12.0, width=260, said~))
  })
  let paints = bg_paints(self.slices.length(), 2, (i, p) => series_color(p, i))
  let slices = self.slices.copy()
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let radius = 104.0
    let title_h = if title_at > 0 { sizes[0].1 + 10 } else { 0.0 }
    let cy = title_h + radius + 6
    let cx = radius + 6
    let first = title_at
    let legend_w = sizes[first:].fold(init=0.0, (a, s) => a.max(s.0))
    let legend_h = sizes[first:].fold(init=0.0, (a, s) => a + s.1.max(14) + 9)
    let legend_x = cx + radius + 26
    let width = legend_x + 16 + legend_w + 6
    let height = (cy + radius).max(title_h + legend_h) + 6
    let boxes = []
    let middles = []
    if title_at > 0 {
      middles.push((width / 2, sizes[0].1 / 2 + 2))
    }
    let mut y = title_h + 4
    for i in first..<sizes.length() {
      let (w, h) = sizes[i]
      let row = h.max(14)
      boxes.push(box(legend_x, y + (row - 12) / 2, 12, 12))
      middles.push((legend_x + 16 + w / 2, y + row / 2))
      y += row + 9
    }
    let strokes = (p : @widgets.Palette) => {
      // One arc per part, half as far out as the rim and as wide as the radius: its flat
      // ends are the edges of the part.
      let out = []
      let r = radius / 2
      let mut angle = -@math.PI / 2
      for i, slice in slices {
        let turn = slice.value / total * 2 * @math.PI
        let color = series_color(p, i)
        let steps = (turn / 0.45).ceil().max(1).to_int()
        for k in 0..<steps {
          let a = angle + turn * k.to_double() / steps.to_double()
          let b = angle + turn * (k + 1).to_double() / steps.to_double()
          let pull = 4.0 / 3 * @math.tan((b - a) / 4) * r
          let p1 = (cx + r * @math.cos(a), cy + r * @math.sin(a))
          let p2 = (p1.0 - pull * @math.sin(a), p1.1 + pull * @math.cos(a))
          let p4 = (cx + r * @math.cos(b), cy + r * @math.sin(b))
          let p3 = (p4.0 + pull * @math.sin(b), p4.1 - pull * @math.cos(b))
          out.push(curve(p1, p2, p3, p4, radius, color))
        }
        angle += turn
      }
      out
    }
    Placed::{ width, height, boxes, middles, strokes, behind: _ => [], }
  }
  let said = say(Pie(slices=self.slices.length()))
  { said, texts, groups: [], paints, place, }
}
