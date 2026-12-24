///|
/// An element with everything that can be worked out before it is drawn.
///
/// There is no link to the parent: with counted references it would never be freed. A definition
/// is drawn far from its place in the tree, so it carries the properties it inherits (`outer`).
priv struct Node {
  name : String
  /// The local name in the SVG namespace, or "" for a foreign element.
  tag : String
  attrs : Map[String, String]
  children : Array[Node]
  pos : Int32
  /// What its percentages refer to.
  mut view : VectorRect
  mut font : Double
  mut props : Array[Prop]
  mut outer : Array[Prop]
  mut matrix : Affine
  mut shown : Bool
  mut effects : Bool
  mut path : Path?
  mut bounds : VectorRect?
  mut picture : Picture?
  /// A filter that is left out, because something in it is not supported.
  mut faulty : Bool
}

///|
fn Node::new(
  name : String,
  tag : String,
  attrs : Map[String, String],
  pos : Int32,
) -> Node {
  {
    name,
    tag,
    attrs,
    children: [],
    pos,
    view: { x: 0, y: 0, w: 0, h: 0, },
    font: 16,
    props: [],
    outer: [],
    matrix: Affine::identity(),
    shown: true,
    effects: false,
    path: None,
    bounds: None,
    picture: None,
    faulty: false,
  }
}

///|
pub struct Svg {
  width : Double
  height : Double
  view_box : VectorRect
  /// Elements and properties of the file that are left out or drawn without their effect.
  unsupported : Array[String]
  /// The pixel images in the file. They are left out until they are decoded.
  pictures : Array[SvgPicture]
  priv root : Node
  priv ids : Map[String, Node]
  /// Work that is left for drawing.
  priv work : Int64
}

///|
fn attr(
  a : Map[String, String],
  key : String,
  fallback~ : String = "",
) -> String {
  a.get_or_default(key, fallback)
}

///|
/// A length that is there and can be read.
fn Node::length(n : Node, key : String, view~ : VectorRect = n.view) -> Double? {
  guard n.attrs.get(key) is Some(s) else { return None }
  let extent = match key {
    "x"
    | "x1"
    | "x2"
    | "cx"
    | "dx"
    | "fx"
    | "rx"
    | "refX"
    | "width"
    | "markerWidth" => view.w
    "y"
    | "y1"
    | "y2"
    | "cy"
    | "dy"
    | "fy"
    | "ry"
    | "refY"
    | "height"
    | "markerHeight" => view.h
    _ => diagonal(view)
  }
  measure(s, extent, n.font)
}

///|
fn Node::num(n : Node, key : String, fallback~ : Double = 0) -> Double {
  n.length(key).unwrap_or(fallback)
}

///|
fn Node::shape(n : Node) -> Path? {
  let p = Path::new()
  match n.tag {
    "path" => return Some(path_data(scan(attr(n.attrs, "d"))))
    "rect" => {
      let w = n.num("width")
      let h = n.num("height")
      if w <= 0 || h <= 0 {
        return None
      }
      let x = n.num("x")
      let y = n.num("y")
      let (rx, ry) = n.radii()
      let rx = rx.min(w / 2)
      let ry = ry.min(h / 2)
      if rx <= 0 || ry <= 0 {
        p.rect({ x, y, w, h, })
      } else {
        p.round_rect({ x: 0, y: 0, w: w / rx, h: h / ry, }, 1, 1, 1, 1)
        return Some(
          p.transform(Affine::translate(x, y).multiply(Affine::scale(rx, ry))),
        )
      }
    }
    "circle" | "ellipse" => {
      let (rx, ry) = if n.tag == "circle" {
        (n.num("r"), n.num("r"))
      } else {
        n.radii()
      }
      if rx <= 0 || ry <= 0 {
        return None
      }
      p.ellipse(n.num("cx"), n.num("cy"), rx, ry)
    }
    "line" => {
      p.move_to(n.num("x1"), n.num("y1"))
      p.line_to(n.num("x2"), n.num("y2"))
    }
    "polyline" | "polygon" => {
      let t = scan(attr(n.attrs, "points"))
      // A point that cannot be read ends the list.
      while (Some(t.pair(pt(0, 0))) catch { _ => None }) is Some(a) {
        if p.commands.is_empty() {
          p.move_to(a.x, a.y)
        } else {
          p.line_to(a.x, a.y)
        }
      }
      if p.commands.length() < 2 {
        return None
      }
      if n.tag == "polygon" {
        p.close()
      }
    }
    _ => return None
  }
  Some(p)
}

///|
fn Node::radii(n : Node) -> (Double, Double) {
  let get = key => {
    match n.length(key) {
      Some(v) if v >= 0 => Some(v)
      _ => None
    }
  }
  match (get("rx"), get("ry")) {
    (Some(a), Some(b)) => (a, b)
    (Some(a), None) | (None, Some(a)) => (a, a)
    _ => (0, 0)
  }
}

///|
fn Scanner::until(t : Scanner, end : String) -> Unit raise SvgError {
  guard t.s[t.i:].find(end[:]) is Some(k) else { raise Invalid(t.i) }
  t.i += k + end.length()
}

///|
/// The view box of an element. One without an area counts as absent.
fn box_of(a : Map[String, String]) -> VectorRect? {
  guard a.get("viewBox") is Some(s) else { return None }
  match numbers(s) {
    [x, y, w, h] if w > 0 && h > 0 => Some({ x, y, w, h, })
    _ => None
  }
}

///|
const SourceLimit = 4194304

///|
/// Units of work for one file, from its first character to its last pixel. A unit is a pixel, a
/// filter sample or about that much, near 10 ns.
const WorkUnits : Int64 = 134217728

///|
/// Read a document. Scripts are not run and nothing outside the text is loaded.
pub fn parse_svg(s : String) -> Svg raise SvgError {
  parse_within(s, { left: WorkUnits, }, 0)
}

///|
fn parse_within(s : String, work : Work, depth : Int32) -> Svg raise SvgError {
  if s.length() > SourceLimit {
    raise Limit(0, "more than \{SourceLimit} characters")
  }
  if !work.spend(s.length()) {
    raise Limit(0, WorkLimit)
  }
  let (root, sheet) = read_xml(s, work)
  let b : Builder = {
    rules: style_rules(sheet),
    ids: Map([]),
    path: [],
    work,
    unsupported: [],
    pictures: [],
    depth,
  }
  let a = root.attrs
  let vb = box_of(a)
  // Percentages of the root refer to its view box.
  root.view = vb.unwrap_or({ x: 0, y: 0, w: 300, h: 150, })
  let given = key => {
    match root.length(key) {
      Some(v) if v > 0 => Some(v)
      _ => None
    }
  }
  let (width, height) = match (given("width"), given("height"), vb) {
    (Some(w), Some(h), _) => (w, h)
    (Some(w), None, Some(v)) => (w, v.h * w / v.w)
    (None, Some(h), Some(v)) => (v.w * h / v.h, h)
    (None, None, Some(v)) => (v.w, v.h)
    (w, h, None) => (w.unwrap_or(300), h.unwrap_or(150))
  }
  let view_box = vb.unwrap_or({ x: 0, y: 0, w: width, h: height, })
  b.build(root, view_box, 16, [])
  let svg : Svg = {
    width,
    height,
    view_box,
    unsupported: b.unsupported,
    pictures: b.pictures,
    root,
    ids: b.ids,
    work: work.left,
  }
  svg
}

///|
priv struct Builder {
  rules : Array[Rule]
  ids : Map[String, Node]
  path : Array[Node]
  work : Work
  unsupported : Array[String]
  pictures : Array[SvgPicture]
  depth : Int32
}

///|
fn Builder::build(
  b : Builder,
  n : Node,
  view : VectorRect,
  font : Double,
  outer : Array[Prop],
) -> Unit raise SvgError {
  if !b.work.spend(64 + b.rules.length() * 2 + b.path.length()) {
    raise Limit(n.pos, WorkLimit)
  }
  let a = n.attrs
  let parent = b.path.last()
  b.path.push(n)
  cascade(b.rules, b.path, b.work)
  if a.get("id") is Some(id) && !b.ids.contains(id) {
    b.ids[id] = n
  }
  // The inherited properties pass on by themselves. The others take the value of the parent.
  if parent is Some(p) {
    for
      key in [
        "clip-path", "display", "filter", "flood-color", "flood-opacity", "mask",
        "opacity", "overflow", "stop-color", "stop-opacity", "transform",
      ] {
      if a.get(key) is Some("inherit") {
        match p.attrs.get(key) {
          Some(v) => a[key] = v
          None if key == "overflow" => a[key] = "visible"
          None => a.remove(key)
        }
      }
    }
  }
  n.view = view
  n.font = if a.get("font-size") is Some(s) && s != "inherit" {
    font_size(s, font)
  } else {
    font
  }
  n.props = n.props_of(b.unsupported)
  // One that cannot be used counts as absent, also for those that refer to this element.
  for key in ["gradientTransform", "patternTransform"] {
    if a.get(key) is Some(s) &&
      (s == "none" || (parse_matrix(s) catch { _ => zero }).invert() is None) {
      a.remove(key)
    }
  }
  // `symbol` takes no transform.
  if n.tag != "symbol" &&
    (a.contains("transform") || a.contains("transform-origin")) {
    n.matrix = n.transform("transform")
  }
  n.shown = attr(a, "display") != "none" &&
    n.matrix.invert() is Some(_) &&
    allowed(a)
  for
    key in [
      "opacity", "clip-path", "mask", "filter", "mix-blend-mode", "isolation",
    ] {
    if a.get(key) is Some(v) && !(v is ("none" | "normal" | "auto" | "1")) {
      n.effects = true
    }
  }
  n.path = n.shape()
  if n.tag == "image" {
    n.picture = b.picture(n)
  }
  if n.tag == "use" &&
    a.get("href") is Some(href) &&
    href != "" &&
    link(href) is None {
    report(b.unsupported, "use: not in the file")
  }
  for item in left_out {
    let (key, value) = item
    if a.get(key) is Some(v) && (value == "" || v == value) {
      report(b.unsupported, key)
    }
  }
  for key in ["clip-path", "mask"] {
    if a.get(key) is Some(v) && v != "none" && !(url(v) is Some((_, ""))) {
      report(b.unsupported, "\{key}: \{v}")
    }
  }
  if a.get("filter") is Some(v) && filter_ids(v) is None {
    report(b.unsupported, "filter: \{v}")
  }
  if n.path is None && !is_known(n.tag) {
    report(b.unsupported, n.tag)
  }
  let view = match n.tag {
    "svg" | "symbol" | "marker" | "pattern" =>
      match box_of(a) {
        Some(v) => v
        None if n.tag == "svg" && parent is Some(_) =>
          {
            x: 0,
            y: 0,
            w: n.num("width", fallback=view.w),
            h: n.num("height", fallback=view.h),
          }
        _ => view
      }
    "clipPath" if attr(a, "clipPathUnits") == "objectBoundingBox" =>
      { x: 0, y: 0, w: 1, h: 1, }
    _ => view
  }
  let outer = if n.props.is_empty() { outer } else { outer + n.props }
  if n.tag
    is ("clipPath"
    | "mask"
    | "pattern"
    | "marker"
    | "filter"
    | "linearGradient"
    | "radialGradient") {
    n.outer = outer
  }
  for child in n.children {
    b.build(child, view, n.font, outer)
  }
  if n.tag == "filter" {
    let found = filter_faults(n)
    n.faulty = !found.is_empty()
    for name in found {
      report(b.unsupported, name)
    }
  }
  if n.tag == "switch" {
    let first = n.children.iter().find_first(k => allowed(k.attrs))
    n.children.clear()
    if first is Some(k) {
      n.children.push(k)
    }
  }
  ignore(b.path.pop())
}

///|
fn is_known(tag : String) -> Bool {
  match tag {
    "svg"
    | "g"
    | "a"
    | "defs"
    | "symbol"
    | "use"
    | "switch"
    | "clipPath"
    | "mask"
    | "pattern"
    | "marker"
    | "linearGradient"
    | "radialGradient"
    | "stop"
    | "filter"
    | "feBlend"
    | "feColorMatrix"
    | "feComponentTransfer"
    | "feComposite"
    | "feDropShadow"
    | "feFlood"
    | "feFuncA"
    | "feFuncB"
    | "feFuncG"
    | "feFuncR"
    | "feGaussianBlur"
    | "feMerge"
    | "feMergeNode"
    | "feMorphology"
    | "feOffset"
    | "image"
    | "rect"
    | "circle"
    | "ellipse"
    | "polyline"
    | "polygon"
    | "style"
    | "title"
    | "desc"
    | "metadata" => true
    _ => false
  }
}

///|
/// Properties that change nothing here, with the value that would, or "" for any.
let left_out : Array[(String, String)] = [
  ("background-color", ""),
  ("clip", ""),
  ("color-interpolation", "linearRGB"),
  ("enable-background", ""),
  ("shape-rendering", "crispEdges"),
  ("shape-rendering", "optimizeSpeed"),
]

///|
let zero : Affine = Affine::scale(0, 0)

///|
/// The conditions of an element, for a reader of English and no extensions.
fn allowed(a : Map[String, String]) -> Bool {
  if a.contains("requiredExtensions") {
    return false
  }
  if a.get("requiredFeatures") is Some(s) {
    for word in s.split(" ") {
      if !word.has_prefix("http://www.w3.org/TR/SVG11/feature#") {
        return false
      }
    }
  }
  match a.get("systemLanguage") {
    None => true
    Some(s) =>
      s.split(",").any(v => v.trim() == "en" || v.trim().has_prefix("en-"))
  }
}

///|
/// A transform attribute about its origin. One that cannot be read changes nothing.
fn Node::transform(
  n : Node,
  key : String,
  view~ : VectorRect = n.view,
  origin~ : String = "",
) -> Affine {
  let m = parse_matrix(attr(n.attrs, key)) catch { _ => Affine::identity() }
  let s = attr(n.attrs, "transform-origin", fallback=origin)
  if s == "" {
    return m
  }
  let words = s
    .split(" ")
    .map(w => w.to_owned())
    .filter(w => w != "")
    .to_array()
  let mut x = "50%"
  let mut y = "50%"
  for i, word in words {
    match word {
      "left" => x = "0"
      "right" => x = "100%"
      "top" => y = "0"
      "bottom" => y = "100%"
      "center" => ()
      _ => if i == 0 { x = word } else if i == 1 { y = word }
    }
  }
  guard measure(x, view.w, n.font) is Some(x) &&
    measure(y, view.h, n.font) is Some(y) else {
    return m
  }
  Affine::translate(x, y).multiply(m).multiply(Affine::translate(-x, -y))
}

///|
/// Place the view box `v` in `d`.
fn viewport(v : VectorRect, d : VectorRect, aspect : String) -> Affine {
  let x = d.w / v.w
  let y = d.h / v.h
  let k = if aspect.contains("slice") { x.max(y) } else { x.min(y) }
  let sx = if aspect.has_prefix("none") { x } else { k }
  let sy = if aspect.has_prefix("none") { y } else { k }
  let dx = if aspect.contains("xMin") {
    0.0
  } else if aspect.contains("xMax") {
    1.0
  } else {
    0.5
  }
  let dy = if aspect.contains("YMin") {
    0.0
  } else if aspect.contains("YMax") {
    1.0
  } else {
    0.5
  }
  Affine::translate(
    d.x + dx * (d.w - sx * v.w) - v.x * sx,
    d.y + dy * (d.h - sy * v.h) - v.y * sy,
  ).multiply(Affine::scale(sx, sy))
}
