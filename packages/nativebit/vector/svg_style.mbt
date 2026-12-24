///|
priv enum Ink {
  NoInk
  Color(@nb.Color)
  Current
  /// A paint server and what to use when it cannot paint.
  Server(String, Ink)
  ContextFill
  ContextStroke
}

///|
/// The inherited properties, with every length in user units.
priv struct Style {
  mut color : @nb.Color
  mut fill : Ink
  mut stroke : Ink
  mut fill_opacity : Double
  mut stroke_opacity : Double
  mut fill_rule : FillRule
  mut clip_rule : FillRule
  mut line : StrokeStyle
  mut visible : Bool
  mut marker_start : String
  mut marker_mid : String
  mut marker_end : String
  /// Fill 0, stroke 1 and markers 2, from the bottom to the top.
  mut order : (Int32, Int32, Int32)
  mut linear_filters : Bool
  mut smooth : Bool
}

///|
/// One property that an element sets.
priv enum Prop {
  Color(@nb.Color)
  Fill(Ink)
  Stroke(Ink)
  FillOpacity(Double)
  StrokeOpacity(Double)
  FillRule(FillRule)
  ClipRule(FillRule)
  Width(Double)
  Cap(Cap)
  Join(Join)
  Miter(Double)
  Dash(Array[Double])
  DashOffset(Double)
  Visible(Bool)
  MarkerStart(String)
  MarkerMid(String)
  MarkerEnd(String)
  Order(Int32, Int32, Int32)
  LinearFilters(Bool)
  Smooth(Bool)
}

///|
fn Style::new(color : @nb.Color) -> Style {
  {
    color,
    fill: Color(@nb.Color::rgb(0, 0, 0)),
    stroke: NoInk,
    fill_opacity: 1,
    stroke_opacity: 1,
    fill_rule: NonZero,
    clip_rule: NonZero,
    line: StrokeStyle::new(1),
    visible: true,
    marker_start: "",
    marker_mid: "",
    marker_end: "",
    order: (0, 1, 2),
    linear_filters: true,
    smooth: true,
  }
}

///|
/// What the elements around one set, the innermost first. Siblings share it.
priv enum Outer {
  Root
  Within(Array[Prop], Outer)
}

///|
fn Outer::style(o : Outer, color : @nb.Color) -> Style {
  let sets = []
  for rest = o {
    match rest {
      Root => break
      Within(props, next) => {
        sets.push(props)
        continue next
      }
    }
  }
  sets.rev_fold(init=Style::new(color), (s, props) => s.with_props(props))
}

///|
fn Style::with_props(s : Style, props : Array[Prop]) -> Style {
  if props.is_empty() {
    return s
  }
  let t = { ..s, }
  for prop in props {
    match prop {
      Color(v) => t.color = v
      Fill(v) => t.fill = v
      Stroke(v) => t.stroke = v
      FillOpacity(v) => t.fill_opacity = v
      StrokeOpacity(v) => t.stroke_opacity = v
      FillRule(v) => t.fill_rule = v
      ClipRule(v) => t.clip_rule = v
      Width(width) => t.line = { ..t.line, width, }
      Cap(cap) => t.line = { ..t.line, cap, }
      Join(join) => t.line = { ..t.line, join, }
      Miter(miter_limit) => t.line = { ..t.line, miter_limit, }
      Dash(dash) => t.line = { ..t.line, dash, }
      DashOffset(dash_offset) => t.line = { ..t.line, dash_offset, }
      Visible(v) => t.visible = v
      MarkerStart(v) => t.marker_start = v
      MarkerMid(v) => t.marker_mid = v
      MarkerEnd(v) => t.marker_end = v
      Order(a, b, c) => t.order = (a, b, c)
      LinearFilters(v) => t.linear_filters = v
      Smooth(v) => t.smooth = v
    }
  }
  t
}

///|
/// The target of `url(#id)` and what follows it.
fn url(s : String) -> (String, String)? {
  guard s.trim_start().strip_prefix("url(") is Some(rest) &&
    rest.find(")") is Some(end) &&
    rest[:end].trim(chars=" \"'").strip_prefix("#") is Some(id) else {
    return None
  }
  Some((id.to_owned(), rest[end + 1:].trim().to_owned()))
}

///|
fn ink(s : String) -> Ink? {
  if url(s) is Some((id, rest)) {
    // What follows a paint server is a color, never another one.
    let other = if url(rest) is None { ink(rest) } else { None }
    return Some(Server(id, other.unwrap_or(NoInk)))
  }
  if s.trim_start().has_prefix("url(") {
    // Outside of the file, where nothing is read.
    guard s.find(")") is Some(i) else { return None }
    let rest = s[i + 1:].to_owned()
    let other = if rest.contains("url(") { None } else { ink(rest) }
    return Some(Server("", other.unwrap_or(NoInk)))
  }
  match s.trim().to_owned() {
    "none" => Some(NoInk)
    "context-fill" => Some(ContextFill)
    "context-stroke" => Some(ContextStroke)
    v =>
      if v.to_lower() == "currentcolor" {
        Some(Current)
      } else {
        @nb.parse_color(v).map(c => Color(c))
      }
  }
}

///|
fn opacity(s : String) -> Double? {
  ratio(s).map(unit)
}

///|
/// A number or a percentage, without any other unit.
fn ratio(s : String) -> Double? {
  let t = scan(s)
  let v = t.num() catch { _ => return None }
  match t.s[t.i:].trim() {
    "" => Some(v)
    "%" => Some(v / 100)
    _ => None
  }
}

///|
/// A length in user units: percentages of `extent`, `em` of the font size.
fn measure(s : String, extent : Double, font : Double) -> Double? {
  let t = scan(s)
  let v = t.num() catch { _ => return None }
  let k = match t.s[t.i:].trim().to_lower().to_owned() {
    "" | "px" => 1.0
    "%" => extent / 100
    "em" => font
    "ex" => font / 2
    "pt" => 96.0 / 72
    "pc" => 16.0
    "in" => 96.0
    "cm" => 96 / 2.54
    "mm" => 96 / 25.4
    _ => return None
  }
  Some(safe(v * k))
}

///|
fn font_size(s : String, parent : Double) -> Double {
  match font_size_word(s) {
    Some(power) => parent * @math.pow(1.2, power.to_double())
    None => measure(s, parent, parent).unwrap_or(parent).max(0)
  }
}

///|
fn font_size_word(s : String) -> Int32? {
  match s {
    "xx-small" => Some(-3)
    "x-small" => Some(-2)
    "small" | "smaller" => Some(-1)
    "medium" => Some(0)
    "large" | "larger" => Some(1)
    "x-large" => Some(2)
    "xx-large" => Some(3)
    _ => None
  }
}

///|
fn diagonal(v : VectorRect) -> Double {
  ((v.w * v.w + v.h * v.h) / 2).sqrt()
}

///|
fn Node::props_of(n : Node) -> Array[Prop] {
  let props : Array[Prop] = []
  let push = fn(v : Prop?) { if v is Some(p) { props.push(p) } }
  for key, v in n.attrs {
    if v == "inherit" {
      continue
    }
    let length = () => measure(v, diagonal(n.given.view), n.font)
    match key {
      "color" => push(@nb.parse_color(v).map(c => Color(c)))
      "fill" =>
        props.push(Fill(ink(v).unwrap_or(Color(@nb.Color::rgb(0, 0, 0)))))
      "stroke" => props.push(Stroke(ink(v).unwrap_or(NoInk)))
      "fill-opacity" => push(opacity(v).map(k => FillOpacity(k)))
      "stroke-opacity" => push(opacity(v).map(k => StrokeOpacity(k)))
      "fill-rule" => props.push(FillRule(rule_of(v)))
      "clip-rule" => props.push(ClipRule(rule_of(v)))
      "stroke-width" => push(length().map(k => Width(k)))
      "stroke-linecap" =>
        props.push(
          Cap(
            match v {
              "round" => Round
              "square" => Square
              _ => Butt
            },
          ),
        )
      "stroke-linejoin" =>
        props.push(
          Join(
            match v {
              "round" => Round
              "bevel" => Bevel
              _ => Miter
            },
          ),
        )
      "stroke-miterlimit" => push(ratio(v).map(k => Miter(k.max(1))))
      "stroke-dasharray" => props.push(Dash(n.dashes(v)))
      "stroke-dashoffset" => push(length().map(k => DashOffset(k)))
      "visibility" => props.push(Visible(!(v is ("hidden" | "collapse"))))
      "marker-start" => props.push(MarkerStart(marker(v)))
      "marker-mid" => props.push(MarkerMid(marker(v)))
      "marker-end" => props.push(MarkerEnd(marker(v)))
      "paint-order" => props.push(paint_order(v))
      "color-interpolation-filters" => props.push(LinearFilters(v != "sRGB"))
      "image-rendering" =>
        props.push(
          Smooth(!(v is ("optimizeSpeed" | "pixelated" | "crisp-edges"))),
        )
      _ => ()
    }
  }
  props
}

///|
fn marker(s : String) -> String {
  match url(s) {
    Some((id, _)) => id
    None => ""
  }
}

///|
/// Dash lengths, or none at all when one of them is wrong or they add up to nothing.
fn Node::dashes(n : Node, s : String) -> Array[Double] {
  let dash : Array[Double] = []
  let mut sum = 0.0
  for part in s.replace_all(old=",", new=" ").split(" ") {
    let part = part.trim().to_owned()
    if part == "" {
      continue
    }
    guard measure(part, diagonal(n.given.view), n.font) is Some(v) && v >= 0 else {
      return []
    }
    sum += v
    dash.push(v)
  }
  if sum > 0 {
    dash
  } else {
    []
  }
}

///|
/// Parts left out follow in the usual order. A list with a mistake counts as `normal`.
fn paint_order(s : String) -> Prop {
  let order : Array[Int32] = []
  for word in s.split(" ") {
    let part = match word {
      "" => continue
      "fill" => 0
      "stroke" => 1
      "markers" => 2
      _ => return Order(0, 1, 2)
    }
    if order.contains(part) {
      return Order(0, 1, 2)
    }
    order.push(part)
  }
  for part in 0..<3 {
    if !order.contains(part) {
      order.push(part)
    }
  }
  Order(order[0], order[1], order[2])
}

///|
fn rule_of(v : String) -> FillRule {
  if v == "evenodd" {
    EvenOdd
  } else {
    NonZero
  }
}

///|
/// Add `name` to what this file needs and does not get. A file cannot make the list long.
fn report(unsupported : Array[String], name : String) -> Unit {
  let name = if name.length() > 80 {
    name.iter().take(80).fold(init="", (s, c) => s + c.to_string()) + "…"
  } else {
    name
  }
  if unsupported.length() < 64 && !unsupported.contains(name) {
    unsupported.push(name)
  }
}
