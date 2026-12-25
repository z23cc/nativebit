///|
priv struct Ink {
  fill : @nb.Color?
  stroke : @nb.Color?
  color : @nb.Color?
  dash : (Double, Double)?
}

///|
let theme : Ink = { fill: None, stroke: None, color: None, dash: None, }

///|
fn[T] prefer(preferred : T?, base : T?) -> T? {
  if preferred is Some(_) {
    preferred
  } else {
    base
  }
}

///|
fn Ink::over(self : Ink, base : Ink) -> Ink {
  {
    fill: prefer(self.fill, base.fill),
    stroke: prefer(self.stroke, base.stroke),
    color: prefer(self.color, base.color),
    dash: prefer(self.dash, base.dash),
  }
}

///|
fn Ink::text(self : Ink, normal : @nb.Color) -> @nb.Color {
  let color = self.color.unwrap_or(normal)
  guard self.fill is Some(bg) && @nb.contrast_ratio(bg, color) < 4.5 else {
    return color
  }
  let black = @nb.Color::rgb(0, 0, 0)
  if @nb.contrast_ratio(bg, black) >= 4.5 {
    black
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
}

///|
fn Ink::palette(self : Ink, p : @widgets.Palette) -> @widgets.Palette {
  if self.fill is None && self.stroke is None {
    return p
  }
  {
    ..p,
    bg_input: self.fill.unwrap_or(p.bg_input),
    text_muted: self.stroke.unwrap_or(p.text_muted),
  }
}

///|
fn read_dash(s : String) -> (Double, Double)? {
  let parts = s.split(" ").filter(x => !x.is_empty()).to_array()
  guard parts.length() is (1 | 2) else { return None }
  let values = []
  for word in parts {
    let mut n = 0
    for c in word {
      guard c.is_ascii_digit() else { return None }
      n = n * 10 + c.to_int() - 48
      guard n <= 1000 else { return None }
    }
    guard n > 0 else { return None }
    values.push(n.to_double())
  }
  Some((values[0], values.last().unwrap()))
}

///|
fn declarations(r : Reader) -> Ink {
  let mut ink = theme
  while !r.is_done() {
    let prop = r.run(c => !(c is (':' | ','))).trim().to_owned().to_lower()
    if r.take(",") {
      continue
    }
    guard r.take(":") else { break }
    let mut depth = 0
    let raw = r.run(c => {
      if c == '(' {
        depth += 1
      }
      if c == ')' {
        depth -= 1
      }
      c != ',' || depth > 0 || r.text[r.at - 1] == '\\'
    })
    ignore(r.take(","))
    let value = raw.trim().to_owned().replace_all(old="\\,", new=" ")
    if prop == "stroke-dasharray" {
      if read_dash(value) is Some(pair) {
        ink = { ..ink, dash: Some(pair), }
      }
      continue
    }
    guard @nb.parse_color(value) is Some(c) && c.a() == 255 else { continue }
    ink = match prop {
      "color" => { ..ink, color: Some(c), }
      "stroke" => { ..ink, stroke: Some(c), }
      "fill" => { ..ink, fill: Some(c), }
      _ => ink
    }
  }
  ink
}

///|
/// Class references are resolved once, after the last definition. Direct style wins.
priv struct Styles {
  defs : Map[String, Ink]
  classes : Map[String, Array[String]]
  direct : Map[String, Ink]
  links : Map[String, Ink]
  labels : Map[Int32, Ink]
  urls : Map[String, @markdown.Link]
  hits : Map[Int32, (Int32, @markdown.Link)]
}

///|
fn Styles::new() -> Styles {
  {
    defs: Map([]),
    classes: Map([]),
    direct: Map([]),
    links: Map([]),
    labels: Map([]),
    urls: Map([]),
    hits: Map([]),
  }
}

///|
fn Styles::assign(self : Styles, name : String, cls : String) -> Unit {
  self.classes.get_or_init(name, () => []).push(cls)
}

///|
fn Styles::read(self : Styles, word : String, line : String) -> Unit {
  let r : Reader = { text: line.to_array(), at: 0, }
  let ids = []
  for ;; {
    r.blanks()
    let id = r.id()
    guard id != "" else { return }
    ids.push(id)
    r.blanks()
    if !r.take(",") {
      break
    }
  }
  if word == "click" {
    if ids.length() == 1 && href(r) is Some(link) {
      self.urls[ids[0]] = link
    }
    return
  }
  if word == "class" {
    let cls = r.id()
    if cls != "" {
      for id in ids {
        self.assign(id, cls)
      }
    }
    return
  }
  let table = match word {
    "classdef" => self.defs
    "linkstyle" => self.links
    _ => self.direct
  }
  let ink = declarations(r)
  for id in ids {
    table[id] = ink.over(table.get(id).unwrap_or(theme))
  }
}

///|
fn Styles::resolve(
  self : Styles,
  index : Map[String, Int32],
  layers : Array[(Int32, Int32)],
  named : Array[Int32],
) -> Array[Ink] {
  if self.defs.is_empty() &&
    self.links.is_empty() &&
    self.direct.is_empty() &&
    self.urls.is_empty() {
    return Array::make(named.length(), theme)
  }
  let boxes = Map([])
  for i, layer in layers {
    boxes[layer.1] = i
  }
  for name, i in index {
    let mut ink = self.defs.get("default").unwrap_or(theme)
    if self.classes.get(name) is Some(names) {
      for cls in names {
        if self.defs.get(cls) is Some(def) {
          ink = def.over(ink)
        }
      }
    }
    self.labels[i] = self.direct.get(name).unwrap_or(theme).over(ink)
    if self.urls.get(name) is Some(link) {
      self.hits[i] = (boxes[i], link)
    }
  }
  let base = self.links.get("default").unwrap_or(theme)
  named.mapi((i, label) => {
    let ink = self.links.get(i.to_string()).unwrap_or(theme).over(base)
    if label >= 0 {
      self.labels[label] = ink
    }
    ink
  })
}

///|
fn href(r : Reader) -> @markdown.Link? {
  if !r.has("\"") && r.id() != "href" {
    return None
  }
  r.blanks()
  guard r.take("\"") else { return None }
  let url = r.run(c => c != '"')
  guard r.take("\"") &&
    url.length() <= max_label &&
    !url.iter().any(c => c.to_int() <= 32 || c == '\\' || is_blank(c)) else {
    return None
  }
  let lower = url.to_lower()
  guard ["https://", "http://", "mailto:"].any(s => {
    lower.has_prefix(s) && lower.length() > s.length()
  }) else {
    return None
  }
  r.blanks()
  let title = if r.take("\"") {
    let t = r.run(c => c != '"')
    guard r.take("\"") && t.length() <= max_label else { return None }
    r.blanks()
    t
  } else {
    ""
  }
  guard r.id() is ("" | "_blank" | "_self" | "_top" | "_parent") else {
    return None
  }
  r.blanks()
  if r.is_done() {
    Some(@markdown.Link::new(url, title~))
  } else {
    None
  }
}

///|
fn Styles::suffix(self : Styles, id : String, r : Reader) -> Unit {
  r.blanks()
  while r.take(":::") {
    r.blanks()
    self.assign(id, r.id())
    r.blanks()
  }
}

///|
fn Ink::draw(
  self : Ink,
  node : Node,
  b : Box,
  p : @widgets.Palette,
  out : Array[@engine.Stroke],
) -> Unit {
  let shape = node.shape
  let colors = self.palette(p)
  let filled = !node.group &&
    !shape.open_label() &&
    shape is (Slanted(_) | Flag | Outline(_)) &&
    shape.paint(colors, b).bg.a() == 0
  let start = out.length()
  let rim = if filled { [] } else { out }
  if !node.group {
    shape.draw(b, colors, rim)
  }
  if filled {
    fill_sides(
      rim,
      shape
      is Outline(
        "disk"
        | "docs"
        | "doc"
        | "lin-doc"
        | "tag-doc"
        | "tape"
        | "stack"
        | "slope",
      ),
      colors.bg_input,
      out,
    )
  }
  let first_stroke = if filled { out.length() } else { start }
  if filled {
    out.append(rim)
  }
  guard self.dash is Some((dash, gap)) else { return }
  if !node.group &&
    shape is (Outline(_) | Symbol(_)) &&
    !(shape is Outline("double" | "lined" | "pane" | "div" | "tag")) {
    for i, s in @engine.dash_route(out[first_stroke:], dash, gap) {
      out[first_stroke + i] = s
    }
    return
  }
  let n = if node.group { 0 } else { shape.corners(b).length() }
  if n > 0 {
    let first = out.length() - n
    let rim = @engine.dash_route(out[first:], dash, gap)
    for i, s in rim {
      out[first + i] = s
    }
    return
  }
  let color = self.stroke.unwrap_or(
    if node.group {
      p.border
    } else {
      p.text_muted
    },
  )
  let radius = if node.group {
    6.0
  } else {
    match shape {
      Round | Cylinder => 10.0
      Stadium | Circle | Outline("double") | Mark("start" | "end") => b.h / 2
      Mark(_) => 2.0
      _ => 4.0
    }
  }
  out.append(@engine.dash_route(rounded(b, radius, color), dash, gap))
}

///|
fn rounded(b : Box, r : Double, color : @nb.Color) -> Array[@engine.Stroke] {
  let { x, y, w, h, } = b
  let (u, v) = (x + w, y + h)
  let k = r * 0.447715
  let line = fn(a, b, c, d) {
    @engine.Stroke::line(a, b, c, d, width=1, color~)
  }
  let arc = fn(a, b, c, d, e, f, g, h) {
    @engine.Stroke::curve(a, b, c, d, e, f, g, h, width=1, color~)
  }
  [
    line(x + r, y, u - r, y),
    arc(u - r, y, u - k, y, u, y + k, u, y + r),
    line(u, y + r, u, v - r),
    arc(u, v - r, u, v - k, u - k, v, u - r, v),
    line(u - r, v, x + r, v),
    arc(x + r, v, x + k, v, x, v - k, x, v - r),
    line(x, v - r, x, y + r),
    arc(x, y + r, x, y + k, x + k, y, x + r, y),
  ]
}

///|
fn Shape::open_label(self : Shape) -> Bool {
  self
  is (Symbol(_) | Outline("brace" | "brace-r" | "braces" | "store" | "text"))
}

///|
/// Sweep across the outside edges. Documents and disks are single intervals
/// down a column, the other outlines along a row.
fn fill_sides(
  rim : Array[@engine.Stroke],
  columns : Bool,
  color : @nb.Color,
  out : Array[@engine.Stroke],
) -> Unit {
  let axes = (x, y) => if columns { (x, y) } else { (y, x) }
  let edges = []
  let cuts = []
  for s in rim {
    let mut last = axes(s.x0, s.y0)
    let dx = (s.x3 - s.x0) / 3
    let dy = (s.y3 - s.y0) / 3
    let line = s.x1 == s.x0 + dx &&
      s.y1 == s.y0 + dy &&
      s.x2 == s.x3 - dx &&
      s.y2 == s.y3 - dy
    let n = if line { 1 } else { 12 }
    for i in 1..<=n {
      let (x, y) = s.point_at(i.to_double() / n.to_double())
      let (a, b) = last
      let (c, d) = axes(x, y)
      if (c - a).abs() > 0.001 {
        edges.push((a, b, c, d))
        cuts.push(a)
        cuts.push(c)
      }
      last = (c, d)
    }
  }
  cuts.sort()
  let spans = Array::makei((cuts.length() - 1).max(0), i => {
    (cuts[i], cuts[i + 1])
  })
  while spans.pop() is Some((x, u)) {
    guard u - x > 0.001 else { continue }
    let mut lo = 1.0e9
    let mut hi = -1.0e9
    let mut left = 1.0e9
    let mut right = -1.0e9
    for (a, b, c, d) in edges {
      guard a.min(c) <= x && a.max(c) >= u else { continue }
      let slope = (d - b) / (c - a)
      let (y, v) = (b + (x - a) * slope, b + (u - a) * slope)
      lo = lo.min(y)
      hi = hi.max(y)
      left = left.min(v)
      right = right.max(v)
    }
    // A tapered stroke is symmetric. When the middle shifts, overlap
    // two, one following each edge. Bleed half a pixel at shared seams.
    let (m, n) = ((lo + hi) / 2, (left + right) / 2)
    // The two part, or leave the outline, where the middle shifts by more
    // than half of the thin end: take such a span in halves.
    if u - x > 1 && (m - n).abs() * 2 > (hi - lo).min(right - left) {
      let c = (x + u) / 2
      spans.push((x, c))
      spans.push((c, u))
      continue
    }
    let band = (k : Double, w : Double, h : Double) => {
      let (a, b) = axes(x - 0.4, k)
      let (c, d) = axes(u + 0.4, k)
      out.push(
        @engine.Stroke::line(a, b, c, d, width=w.max(0), color~).tapered(
          h.max(0),
        ),
      )
    }
    let k = m.min(n)
    band(k, 2 * (k - lo), 2 * (k - left))
    if (m - n).abs() > 0.001 {
      let q = m.max(n)
      band(q, 2 * (hi - q), 2 * (right - q))
    }
  }
}
