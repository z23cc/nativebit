///|
/// What an element gets from the elements around it: what relative lengths refer to, and the style
/// of text.
priv struct Space {
  view : VectorRect
  font : Double
  text : TextStyle
}

///|
/// Around the root of a document.
fn Space::new(view : VectorRect) -> Space {
  { view, font: 16, text: plain_text, }
}

///|
/// Whether lengths are the same in both.
fn Space::same(a : Space, b : Space) -> Bool {
  a.font == b.font &&
  a.view.x == b.view.x &&
  a.view.y == b.view.y &&
  a.view.w == b.view.w &&
  a.view.h == b.view.h
}

///|
/// An element with everything that can be worked out before it is drawn.
///
/// There is no link to the parent: with counted references it would never be freed. A definition
/// is drawn far from its place in the tree, so it carries the properties it inherits (`outer`).
priv struct Node {
  name : String
  /// The local name in the SVG namespace, or "" for a foreign element.
  tag : String
  /// The computed values, as text. Selectors look at `authored`, which is the same map until a
  /// style writes something.
  attrs : Map[String, String]
  mut authored : Map[String, String]
  /// In a `text` they are the shapes of its letters in the space of `placed`. Laying it out again
  /// makes a new array, for something may still draw from the old one.
  mut children : Array[Node]
  /// What is in a `text`.
  mut parts : Array[Node]
  mut placed : Space?
  pos : Int32
  /// The space that `lay_out` was last done for, and the font size of the element in it.
  mut given : Space
  mut font : Double
  /// Whether anything depends on that space.
  mut relative : Bool
  /// Whether it says anything about the style of text but its size.
  mut lettered : Bool
  /// What it costs to read the attributes again.
  mut cost : Int32
  mut props : Array[Prop]
  mut outer : Outer
  mut matrix : Affine
  mut shown : Bool
  mut effects : Bool
  mut path : Path?
  /// Commands of `path` that end inside of a segment of the author, such as an arc.
  mut inner : Array[Int32]
  mut bounds : VectorRect?
  /// The length of the path, once dashes needed it.
  mut long : Double?
  mut picture : Picture?
  /// A filter that is left out, because something in it is not supported.
  mut faulty : Bool
  /// The box of the whole text, on the text and on the shapes of its letters.
  mut box : VectorRect?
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
    authored: attrs,
    children: [],
    parts: [],
    placed: None,
    pos,
    given: Space::new({ x: 0, y: 0, w: 0, h: 0, }),
    font: 16,
    relative: false,
    lettered: false,
    cost: 0,
    props: [],
    outer: Root,
    matrix: Affine::identity(),
    shown: true,
    effects: false,
    path: None,
    inner: [],
    bounds: None,
    long: None,
    picture: None,
    faulty: false,
    box: None,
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
  /// Whether anything in it blends with what lies below.
  priv blends : Bool
  /// About the memory that it takes, without the pixels of `pictures`.
  bytes : Int64
  /// The work that each drawing of it may cost.
  priv work : Int64
  priv fonts : Fonts?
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
fn Node::length(
  n : Node,
  key : String,
  view~ : VectorRect = n.given.view,
) -> Double? {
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
fn is_shape(tag : String) -> Bool {
  tag
  is ("path" | "rect" | "circle" | "ellipse" | "line" | "polyline" | "polygon")
}

///|
/// Work out everything that depends on the space around an element, unless that was done for the
/// same one. A `use` can show an element in another space than its own, so whoever looks at one
/// comes through here first.
fn Node::lay_out(n : Node, s : Space) -> Unit {
  if n.relative && !n.given.same(s) {
    n.resolve(s)
  }
}

///|
/// The space for the children of `n`, which was laid out in `s`.
fn Node::space(n : Node, s : Space) -> Space {
  let font = if n.relative || n.sized() { n.font } else { s.font }
  let text = if n.lettered { s.text.enter(n, false) } else { s.text }
  { view: s.view, font, text, }
}

///|
fn Node::sized(n : Node) -> Bool {
  n.attrs.contains("font-size")
}

///|
fn Node::resolve(n : Node, s : Space) -> Unit {
  n.given = s
  n.font = match n.attrs.get("font-size") {
    Some(v) if v != "inherit" => font_size(v, s.font)
    _ => s.font
  }
  n.props = n.props_of()
  if n.attrs.contains("transform") || n.attrs.contains("transform-origin") {
    n.matrix = n.transform("transform")
  }
  // The points of these do not depend on the space.
  if n.path is Some(_) && n.tag is ("path" | "polygon" | "polyline") {
    return
  }
  n.inner = []
  n.path = n.shape()
  // The bounds of a long path take too long for a slice of drawing.
  n.bounds = match n.path {
    Some(p) if p.commands.length() > 4096 => Some(p.tight_bounds())
    _ => None
  }
  n.long = None
}

///|
/// Whether a value has a unit that depends on the space around the element.
fn is_relative(key : String, v : String) -> Bool {
  if key is ("href" | "xlink:href" | "d" | "points" | "id" | "class" | "style") {
    return false
  }
  if key == "font-size" && !(v.length() > 0 && digit(v[0].to_int())) {
    return true
  }
  v.contains("%") ||
  (
    v.length() > 0 &&
    (digit(v[0].to_int()) || v[0].to_int() is ('.' | '-' | '+' | ' ')) &&
    (v.to_lower().contains("em") || v.to_lower().contains("ex"))
  )
}

///|
fn Node::shape(n : Node) -> Path? {
  let p = Path::new()
  match n.tag {
    "path" => return Some(path_data(scan(attr(n.attrs, "d")), n.inner))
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
/// The view box of an element, unless there is none or it is wrong. One without an area is right,
/// and nothing in it is drawn.
fn box_of(a : Map[String, String]) -> VectorRect? {
  guard a.get("viewBox") is Some(s) else { return None }
  match numbers(s, most=4) {
    [x, y, w, h] if w >= 0 && h >= 0 => Some({ x, y, w, h, })
    _ => None
  }
}

///|
/// The viewport that an `svg` or a `symbol` opens.
priv struct Frame {
  /// From the space inside to the one around it.
  matrix : Affine
  /// In the space around it.
  clip : VectorRect?
  view : VectorRect
}

///|
/// `size` is what a `use` says about an element that it refers to directly.
fn Node::frame(
  n : Node,
  view : VectorRect,
  size : (Double?, Double?),
) -> Frame? {
  let side = (given : Double?, key : String, all : Double) => {
    match (given, n.length(key)) {
      (Some(v), _) if v >= 0 => v
      (_, Some(v)) if v >= 0 => v
      _ => all
    }
  }
  let d : VectorRect = {
    x: n.num("x"),
    y: n.num("y"),
    w: side(size.0, "width", view.w),
    h: side(size.1, "height", view.h),
  }
  let (matrix, view) = match box_of(n.attrs) {
    Some(b) => {
      if b.w <= 0 || b.h <= 0 {
        return None
      }
      (viewport(b, d, attr(n.attrs, "preserveAspectRatio")), b)
    }
    None =>
      (Affine::translate(d.x, d.y), VectorRect::{ x: 0, y: 0, w: d.w, h: d.h, })
  }
  if d.w <= 0 || d.h <= 0 {
    return None
  }
  let open = attr(n.attrs, "overflow") is ("visible" | "auto")
  Some({ matrix, view, clip: if open { None } else { Some(d) }, })
}

///|
/// Where in a document an element is met.
priv struct At {
  /// What the lengths of the element refer to.
  space : Space
  /// The size that a `use` gives to the element it refers to.
  size : (Double?, Double?)
  /// The definitions and named elements around it, to find cycles.
  chain : Chain
  depth : Int32
}

///|
/// How deep elements may be nested, in the file, with the files in it and when every `use` is
/// followed. A page in a browser has the smallest stack: it ends at about 700.
const MaxDepth = 128

///|
/// The place of the children of a definition that is used at `at`. Its lengths refer to the
/// viewport there, and its text to the style at the definition.
fn At::within(
  at : At,
  n : Node,
  view~ : VectorRect = at.space.view,
) -> At raise SvgError {
  at.check(n)
  {
    space: { ..n.space(n.given), view, font: n.font, },
    size: (None, None),
    chain: Link(n, at.chain),
    depth: at.depth + 1,
  }
}

///|
fn At::check(at : At, n : Node) -> Unit raise SvgError {
  if at.depth >= MaxDepth {
    raise Limit(n.pos, "elements nested deeper than \{MaxDepth}")
  }
}

///|
/// What an element shows in place of a shape, and where. Drawing and measuring both use this.
priv struct Inside {
  nodes : Array[Node]
  matrix : Affine
  clip : VectorRect?
  at : At
}

///|
fn Svg::inside(svg : Svg, n : Node, at : At) -> Inside? {
  n.lay_out(at.space)
  let space = n.space(at.space)
  let chain = if n.attrs.contains("id") { Link(n, at.chain) } else { at.chain }
  let inner : At = { space, size: (None, None), chain, depth: at.depth + 1, }
  let none = Affine::identity()
  match n.tag {
    "svg" if physical_equal(n, svg.root) =>
      Some({ nodes: n.children, matrix: none, clip: None, at: inner, })
    "g" | "a" | "switch" | "text" | "tspan" =>
      Some({ nodes: n.children, matrix: none, clip: None, at: inner, })
    "svg" | "symbol" => {
      guard n.frame(space.view, at.size) is Some({ matrix, clip, view, }) else {
        return None
      }
      let at = { ..inner, space: { ..space, view, }, }
      Some({ nodes: n.children, matrix, clip, at, })
    }
    "use" => {
      guard svg.target(n, at.chain) is Some(target) else { return None }
      let size = if target.tag is ("svg" | "symbol") {
        (n.length("width"), n.length("height"))
      } else {
        (None, None)
      }
      let matrix = Affine::translate(n.num("x"), n.num("y"))
      let at = { ..inner, size, chain: Link(target, at.chain), }
      Some({ nodes: [target], matrix, clip: None, at, })
    }
    _ => None
  }
}

///|
fn Svg::place(svg : Svg, work : Work, n : Node, at : At) -> Unit raise SvgError {
  if n.tag == "text" && svg.fonts is Some(fonts) {
    { fonts, work, unsupported: svg.unsupported, }.place(n, at.space)
  }
}

///|
const SourceLimit = 4194304

///|
/// Units of work for one drawing. A unit is a pixel, a filter sample or about that much, near
/// 10 ns.
const WorkUnits : Int64 = 134217728

///|
/// Units of work for reading a file, which is done in one piece.
const ReadUnits : Int64 = 67108864

///|
/// Read a document. Scripts are not run and nothing outside the text is loaded.
///
/// `glyphs` answers the outlines of a piece of text, in the numbers that
/// `platform/common/nb_outline.h` describes, or none when it cannot. Without it `text` is left out
/// and listed in `unsupported`.
pub fn parse_svg(
  s : String,
  glyphs? : (FontQuery) -> FixedArray[Double],
) -> Svg raise SvgError {
  let svg = parse_within(s, Work::new(ReadUnits), 0, glyphs.map(Fonts::new))
  { ..svg, work: WorkUnits, }
}

///|
/// `depth` counts the elements around the file.
fn parse_within(
  s : String,
  work : Work,
  depth : Int32,
  fonts : Fonts?,
) -> Svg raise SvgError {
  if s.length() > SourceLimit {
    raise Limit(0, "more than \{SourceLimit} characters")
  }
  if !work.spend(s.length()) {
    raise Limit(0, WorkLimit)
  }
  let (root, sheets) = read_xml(s, work, depth)
  let unsupported : Array[String] = []
  let rules = style_rules(sheets, unsupported, work)
  let b : Builder = {
    rules,
    ids: Map([]),
    path: [],
    work,
    unsupported,
    pictures: [],
    depth,
    blends: false,
    fonts,
  }
  b.style(root)
  let vb = box_of(root.attrs)
  let full = vb is Some(v) && v.w > 0 && v.h > 0
  // Percentages of the root refer to its view box.
  let basis = if full { vb } else { None }
  let view = basis.unwrap_or({ x: 0, y: 0, w: 300, h: 150, })
  root.resolve(Space::new(view))
  let given = key => {
    match root.length(key) {
      Some(v) if v >= 0 => Some(v)
      _ => None
    }
  }
  let (width, height) = match (given("width"), given("height"), basis) {
    (Some(w), Some(h), _) => (w, h)
    (Some(w), None, Some(v)) => (w, v.h * w / v.w)
    (None, Some(h), Some(v)) => (v.w * h / v.h, h)
    (None, None, Some(v)) => (v.w, v.h)
    (w, h, None) => (w.unwrap_or(300), h.unwrap_or(150))
  }
  let view_box = basis.unwrap_or({ x: 0, y: 0, w: width, h: height, })
  b.build(root, Space::new(view_box), Root)
  if !work.spend(0) {
    raise Limit(0, WorkLimit)
  }
  if width <= 0 || height <= 0 || (vb is Some(_) && !full) {
    root.shown = false
  }
  let svg : Svg = {
    width,
    height,
    view_box,
    unsupported: b.unsupported,
    pictures: b.pictures,
    root,
    ids: b.ids,
    blends: b.blends,
    bytes: work.bytes,
    work: work.left,
    fonts,
  }
  svg
}

///|
priv struct Builder {
  rules : RuleIndex
  ids : Map[String, Node]
  path : Array[Node]
  work : Work
  unsupported : Array[String]
  pictures : Array[SvgPicture]
  depth : Int32
  mut blends : Bool
  fonts : Fonts?
}

///|
/// Write what style sheets and the parent say over the attributes of `n`.
fn Builder::style(b : Builder, n : Node) -> Unit raise SvgError {
  let a = n.attrs
  let mut size = 0
  for key, v in a {
    size += key.length() + v.length()
  }
  n.cost = size / 8
  if !b.work.spend(64 + b.path.length() + size / 2) {
    raise Limit(n.pos, WorkLimit)
  }
  let parent = b.path.last()
  b.path.push(n)
  cascade(b.rules, b.path, b.work, b.unsupported)
  ignore(b.path.pop())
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
  // One that cannot be used counts as absent, also for those that refer to this element.
  for key in ["gradientTransform", "patternTransform"] {
    if a.get(key) is Some(s) &&
      (s == "none" || (parse_matrix(s) catch { _ => zero }).invert() is None) {
      a.remove(key)
    }
  }
  // `symbol` takes no transform.
  if n.tag == "symbol" {
    a.remove("transform")
  }
  b.work.keep(600 + a.length() * 150)
  for key, v in a {
    b.work.keep(v.length() * 2)
    n.relative = n.relative || is_relative(key, v)
    if text_keys.contains(key) {
      // It is read again wherever the element is shown.
      n.lettered = true
      n.cost += 16 + v.length()
    }
  }
  // Every use of it in another space reads all of it again but its points.
  if n.relative {
    let points = attr(a, "d").length() + attr(a, "points").length()
    n.cost += (n.cost - points / 8) * 7
  }
}

///|
/// The elements that only others show, or that nothing shows.
fn is_never_drawn(tag : String) -> Bool {
  match tag {
    "defs"
    | "clipPath"
    | "mask"
    | "pattern"
    | "marker"
    | "filter"
    | "linearGradient"
    | "radialGradient"
    | "stop"
    | "style"
    | "script"
    | "title"
    | "desc"
    | "metadata"
    | "" => true
    _ => false
  }
}

///|
fn Builder::build(
  b : Builder,
  n : Node,
  space : Space,
  outer : Outer,
) -> Unit raise SvgError {
  let a = n.attrs
  let parent = b.path.last()
  // The size of the root had to be known before.
  if parent is Some(_) {
    b.style(n)
  }
  b.path.push(n)
  if a.get("id") is Some(id) && !b.ids.contains(id) {
    b.ids[id] = n
  }
  n.resolve(space)
  if n.path is Some(p) {
    b.work.keep(p.commands.length() * 80)
  }
  n.shown = attr(a, "display") != "none" &&
    n.matrix.invert() is Some(_) &&
    !is_never_drawn(n.tag) &&
    allowed(a)
  if !(attr(a, "mix-blend-mode") is ("" | "normal")) {
    b.blends = true
  }
  for
    key in [
      "opacity", "clip-path", "mask", "filter", "mix-blend-mode", "isolation",
    ] {
    if a.get(key) is Some(v) && !(v is ("none" | "normal" | "auto" | "1")) {
      n.effects = true
    }
  }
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
  for key in ["fill", "stroke"] {
    if a.get(key) is Some(v) && v.contains("url(") && url(v) is None {
      report(b.unsupported, "\{key}: not in the file")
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
  if attr(a, "stroke-linejoin") is ("miter-clip" | "arcs") {
    report(b.unsupported, "stroke-linejoin: \{attr(a, "stroke-linejoin")}")
  }
  let view = match n.tag {
    "svg" | "symbol" if parent is Some(_) =>
      match n.frame(space.view, (None, None)) {
        Some(f) => f.view
        None => space.view
      }
    "marker" | "pattern" => box_of(a).unwrap_or(space.view)
    _ => space.view
  }
  let outer = if n.props.is_empty() { outer } else { Within(n.props, outer) }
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
  let inner = { ..n.space(space), view, }
  for child in n.children {
    if child.tag == "#text" {
      continue
    }
    b.build(child, inner, outer)
    if n.tag == "filter" ||
      n.tag.has_prefix("fe") ||
      n.tag.has_suffix("Gradient") {
      // Whoever refers to it reads all of these.
      n.cost += child.cost + 8
    }
  }
  if n.tag == "filter" {
    let found = filter_faults(n)
    n.faulty = !found.is_empty()
    for name in found {
      report(b.unsupported, name)
    }
  }
  if n.tag is ("tspan" | "a") {
    b.check_text(n)
  }
  if n.tag == "text" {
    n.parts = n.children
    n.children = []
    if b.fonts is Some(fonts) {
      if !b.work.spend(b.path.length() * 64) {
        raise Limit(n.pos, WorkLimit)
      }
      b.path.each(k => b.check_text(k))
      let t = { fonts, work: b.work, unsupported: b.unsupported, }
      t.place(n, space)
    } else {
      report(b.unsupported, "text")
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
    | "text"
    | "tspan"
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
  ("transform-box", "content-box"),
  ("transform-box", "fill-box"),
  ("transform-box", "stroke-box"),
  ("text-rendering", "optimizeSpeed"),
]

///|
let zero : Affine = Affine::scale(0, 0)

///|
/// The conditions of an element, for a reader of English and no extensions.
fn allowed(a : Map[String, String]) -> Bool {
  if a.contains("requiredExtensions") {
    return false
  }
  match a.get("systemLanguage") {
    None => true
    Some(s) =>
      s
      .to_lower()
      .split(",")
      .any(v => v.trim() == "en" || v.trim().has_prefix("en-"))
  }
}

///|
/// A transform attribute about its origin. One that cannot be read changes nothing.
fn Node::transform(
  n : Node,
  key : String,
  view~ : VectorRect = n.given.view,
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
