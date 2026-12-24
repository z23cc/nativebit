///|
/// Resolve `ink` in the user space of `v` and draw with it. `bounds` is the box that relative
/// units refer to.
fn SvgJob::with_paint(
  j : SvgJob,
  ink : Ink,
  v : View,
  bounds : Bounds,
  draw : (SvgJob, Cover) -> Unit raise SvgError,
) -> Unit raise SvgError {
  match ink {
    NoInk => ()
    Color(c) => draw(j, Plain(Solid(c)))
    Current => draw(j, Plain(Solid(v.style.color)))
    ContextFill | ContextStroke => {
      guard v.context is Some(x) else { return }
      let matrix = v.base.multiply(x.matrix)
      guard v.matrix.invert() is Some(inv) else { return }
      let style = Style::new(x.color)
      j.with_paint(
        if ink is ContextFill {
          x.fill
        } else {
          x.stroke
        },
        {
          ..v,
          matrix,
          style,
          context: x.outer,
          at: { ..v.at, space: x.space, },
        },
        _ => x.bounds,
        (j, p) => draw(j, p.under(inv.multiply(matrix))),
      )
    }
    Server(id, other) =>
      match j.svg.ids.get(id) {
        Some({ tag: "linearGradient" | "radialGradient", .. } as n) =>
          match j.gradient(n, v, bounds) {
            Some(p) => draw(j, p)
            None => j.with_paint(other, v, bounds, draw)
          }
        Some({ tag: "pattern", .. } as n) => {
          if v.at.chain.has(n) {
            return
          }
          if !j.pattern(n, v, bounds, draw) {
            j.with_paint(other, v, bounds, draw)
          }
        }
        _ => j.with_paint(other, v, bounds, draw)
      }
  }
}

///|
/// The box as a transform of the unit square. One without an area gives none.
fn unit_box(r : VectorRect?) -> Affine? {
  match r {
    Some(b) if b.w > 0 && b.h > 0 =>
      Some(Affine::translate(b.x, b.y).multiply(Affine::scale(b.w, b.h)))
    _ => None
  }
}

///|
/// The element that sets `key` for `n`: itself or the first that it takes attributes from.
fn Svg::setter(svg : Svg, n : Node, key : String) -> Node {
  let shared = key is ("gradientUnits" | "gradientTransform" | "spreadMethod")
  let mut k = n
  for _ in 0..<32 {
    if k.attrs.contains(key) &&
      (shared || k.length(key) is Some(_) || !is_length(key)) {
      return k
    }
    guard link(attr(k.attrs, "href")) is Some(id) &&
      svg.ids.get(id) is Some(next) &&
      (next.tag == n.tag || (shared && next.tag.has_suffix("Gradient"))) else {
      break
    }
    k = next
  }
  n
}

///|
fn is_length(key : String) -> Bool {
  key
  is ("x"
  | "y"
  | "width"
  | "height"
  | "x1"
  | "y1"
  | "x2"
  | "y2"
  | "cx"
  | "cy"
  | "r"
  | "fx"
  | "fy"
  | "fr")
}

///|
/// The first element with children of the wanted kind among `n` and those it refers to.
fn Svg::filled(svg : Svg, n : Node) -> Node? {
  let gradient = n.tag.has_suffix("Gradient")
  let mut k = n
  for _ in 0..<32 {
    if k.children.any(c => !gradient || c.tag == "stop") {
      return Some(k)
    }
    guard link(attr(k.attrs, "href")) is Some(id) &&
      svg.ids.get(id) is Some(next) &&
      (if gradient {
        next.tag.has_suffix("Gradient")
      } else {
        next.tag == n.tag
      }) else {
      break
    }
    k = next
  }
  None
}

///|
/// A coordinate in user units or, without `user`, as a part of the box. `view` is the viewport
/// around the element that refers to `n`.
fn Svg::coordinate(
  svg : Svg,
  n : Node,
  key : String,
  user : Bool,
  fallback : String,
  view : VectorRect,
) -> Double {
  let k = svg.setter(n, key)
  let view = if user { view } else { { x: 0, y: 0, w: 1, h: 1, } }
  match k.length(key, view~) {
    Some(v) => v
    None => {
      let extent = match key {
        "y1" | "y2" | "cy" | "fy" | "y" | "height" => view.h
        "r" | "fr" => diagonal(view)
        _ => view.w
      }
      measure(fallback, extent, k.font).unwrap_or(0)
    }
  }
}

///|
fn SvgJob::gradient(
  j : SvgJob,
  n : Node,
  v : View,
  bounds : Bounds,
) -> Cover? raise SvgError {
  let svg = j.svg
  guard svg.filled(n) is Some(source) else { return None }
  j.spend(128 * source.children.length() + n.cost + source.cost)
  let base = Style::new(j.color).with_props(source.outer)
  let stops : Array[Stop] = []
  let mut last = 0.0
  for child in source.children {
    if child.tag != "stop" {
      continue
    }
    let a = child.attrs
    last = last.max(ratio(attr(a, "offset")).map(unit).unwrap_or(last))
    let s = attr(a, "stop-color", fallback="black")
    let c = match ink(s) {
      Some(Color(c)) => c
      Some(Current) => base.with_props(child.props).color
      _ => @nb.Color::rgb(0, 0, 0)
    }
    let alpha = opacity(attr(a, "stop-opacity")).unwrap_or(1)
    stops.push({
      offset: last,
      color: c.with_opacity(Float::from_double(alpha)),
    })
  }
  if stops is [only] {
    return Some(Plain(Solid(only.color)))
  }
  let stops = straight_stops(stops)
  let user = attr(svg.setter(n, "gradientUnits").attrs, "gradientUnits") ==
    "userSpaceOnUse"
  let m = svg.setter(n, "gradientTransform").transform("gradientTransform")
  let m = if user {
    m
  } else {
    guard unit_box(bounds(j)) is Some(t) else { return None }
    t.multiply(m)
  }
  let spread : Spread = match
    attr(svg.setter(n, "spreadMethod").attrs, "spreadMethod") {
    "repeat" => Repeat
    "reflect" => Reflect
    _ => Pad
  }
  let view = v.at.space.view
  let get = (key, fallback) => svg.coordinate(n, key, user, fallback, view)
  if n.tag == "linearGradient" {
    let a = pt(get("x1", "0"), get("y1", "0"))
    let b = pt(get("x2", "100%"), get("y2", "0"))
    return Some(Plain(Transformed(Linear(a, b, stops, spread), m)))
  }
  let r = get("r", "50%")
  if r <= 0 {
    return Some(Plain(Solid(stops[stops.length() - 1].color)))
  }
  let c = pt(get("cx", "50%"), get("cy", "50%"))
  let has = key => svg.setter(n, key).attrs.contains(key)
  let f = pt(
    if has("fx") {
      get("fx", "0")
    } else {
      c.x
    },
    if has("fy") {
      get("fy", "0")
    } else {
      c.y
    },
  )
  let fr = get("fr", "0").max(0)
  let far = f.sub(c).norm()
  if fr == r && far == 0 {
    // Only the edge between the first and the last color is left.
    let edge = [
      { ..stops[0], offset: 1, },
      { ..stops[stops.length() - 1], offset: 1, },
    ]
    return Some(Plain(Transformed(Radial(c, r, c, edge, Pad), m)))
  }
  if fr == 0 && far < r {
    return Some(Plain(Transformed(Radial(c, r, f, stops, spread), m)))
  }
  if !(spread is Pad) || far >= (r - fr).abs() {
    return Some(Cone({ c, r, f, fr, stops, spread, }, m))
  }
  // From the larger circle to the smaller one is the same the other way round.
  let (c, r, f, fr, stops) = if fr < r {
    (c, r, f, fr, stops)
  } else {
    let back = stops.map(s => { ..s, offset: 1.0 - s.offset, })
    back.rev_in_place()
    (f, fr, c, r, back)
  }
  // Follow the cone of circles back to where its radius is nothing: that is the focus of a
  // gradient that starts at a point, and the stops move up by the part added.
  let back = fr / (r - fr)
  let whole = 1.0 + back
  let stops = stops.map(s => { ..s, offset: (s.offset + back) / whole, })
  Some(
    Plain(
      Transformed(Radial(c, r, f.sub(c.sub(f).mul(back)), stops, spread), m),
    ),
  )
}

///|
/// What a shape is painted with: a paint of the canvas, or one that only SVG has.
priv enum Cover {
  Plain(Paint)
  /// And the way from its space to user space.
  Cone(Cone, Affine)
}

///|
fn Cover::under(c : Cover, m : Affine) -> Cover {
  match c {
    Plain(Solid(_)) => c
    Plain(p) => Plain(Transformed(p, m))
    Cone(k, t) => Cone(k, m.multiply(t))
  }
}

///|
fn Cover::plain(c : Cover) -> Paint? {
  match c {
    Plain(p) => Some(p)
    Cone(_, _) => None
  }
}

///|
fn Cover::shader(c : Cover, m : Affine) -> (Double, Double) -> Pixel {
  match c {
    Plain(p) => shader(p, m)
    Cone(k, t) => {
      let inv = m.multiply(t).invert().unwrap_or(Affine::identity())
      (x, y) => k.at(inv.apply(x, y))
    }
  }
}

///|
/// Circles from `f` with radius `fr` to `c` with radius `r`, and on in both directions. `Radial`
/// does the common case of a start inside of the end, with stops that do not repeat, much faster.
priv struct Cone {
  c : Point
  r : Double
  f : Point
  fr : Double
  stops : Array[Stop]
  spread : Spread
}

///|
/// The color of the last circle that goes through `p`, or nothing when none does.
fn Cone::at(k : Cone, p : Point) -> Pixel {
  let d = p.sub(k.f)
  let way = k.c.sub(k.f)
  let grow = k.r - k.fr
  // |d - way t| = fr + grow t
  let a = way.dot(way) - grow * grow
  let b = d.dot(way) + k.fr * grow
  let c = d.dot(d) - k.fr * k.fr
  let found = if a.abs() < 1.0e-9 {
    if b.abs() < 1.0e-9 {
      []
    } else {
      [c / (2.0 * b)]
    }
  } else {
    let q = b * b - a * c
    if q < 0 {
      []
    } else {
      let u = (b + q.sqrt()) / a
      let v = (b - q.sqrt()) / a
      [u.max(v), u.min(v)]
    }
  }
  for t in found {
    if k.fr + grow * t >= 0 {
      return ramp(k.stops, k.spread, t)
    }
  }
  pixel(@nb.Color::transparent())
}

///|
/// SVG mixes colors and alpha apart, while `Paint` mixes premultiplied colors. Stops in between
/// bring the two together where the alpha changes.
fn straight_stops(stops : Array[Stop]) -> Array[Stop] {
  let out : Array[Stop] = []
  for i, s in stops {
    if i > 0 {
      let p = stops[i - 1]
      let (a, b) = (p.color, s.color)
      if a.a() != b.a() && s.offset > p.offset {
        for k in 1..<16 {
          let t = k.to_double() / 16
          let at = (u : Int32, v : Int32) => {
            byte(u.to_double() + (v - u).to_double() * t).to_int()
          }
          out.push({
            offset: p.offset + (s.offset - p.offset) * t,
            color: @nb.Color::rgba(
              at(a.r(), b.r()),
              at(a.g(), b.g()),
              at(a.b(), b.b()),
              at(a.a(), b.a()),
            ),
          })
        }
      }
    }
    out.push(s)
  }
  out
}

///|
/// A drawn pattern tile, kept for the next shape that needs the same.
priv struct Tile {
  node : Node
  matrix : Affine
  view : VectorRect
  canvas : Canvas
}

///|
/// Draw with a pattern. False means that it cannot paint anything here.
fn SvgJob::pattern(
  j : SvgJob,
  n : Node,
  v : View,
  bounds : Bounds,
  draw : (SvgJob, Cover) -> Unit raise SvgError,
) -> Bool raise SvgError {
  let svg = j.svg
  guard svg.filled(n) is Some(source) else { return false }
  let get = key => attr(svg.setter(n, key).attrs, key)
  let user = get("patternUnits") == "userSpaceOnUse"
  let relative = get("patternContentUnits") == "objectBoundingBox"
  j.spend(n.cost + source.cost)
  let around = v.at.space.view
  let get_at = key => svg.coordinate(n, key, user, "0", around)
  let area : VectorRect = {
    x: get_at("x"),
    y: get_at("y"),
    w: get_at("width"),
    h: get_at("height"),
  }
  let box = if user && !relative {
    Affine::identity()
  } else {
    guard unit_box(bounds(j)) is Some(t) else { return false }
    t
  }
  let area = if user { area } else { box.map_box(area) }
  if area.w <= 0 || area.h <= 0 {
    return false
  }
  let place = svg.setter(n, "patternTransform").transform("patternTransform")
  let m = v.matrix.multiply(place)
  // One pixel of the tile for one of the picture, unless the tile is far larger than that.
  let sx = area.w * (m.a * m.a + m.b * m.b).sqrt()
  let sy = area.h * (m.c * m.c + m.d * m.d).sqrt()
  let most = (v.canvas.bitmap.width_px * v.canvas.bitmap.height_px)
    .max(262144)
    .to_double() *
    4
  let k = (most / (sx * sy)).sqrt().min(1)
  let side = (s : Double) => {
    (s * k).round().to_int().clamp(min=1, max=BitmapSide / 2)
  }
  let w = side(sx)
  let h = side(sy)
  let frame = box_of(svg.setter(n, "viewBox").attrs)
  if frame is Some(b) && (b.w <= 0 || b.h <= 0) {
    return false
  }
  let view = frame.unwrap_or(around)
  let inside = match frame {
    Some(vb) =>
      viewport(
        vb,
        { x: 0, y: 0, w: area.w, h: area.h, },
        get("preserveAspectRatio"),
      )
    // The content starts at the corner of the tile.
    None => if relative { { ..box, e: 0, f: 0, } } else { Affine::identity() }
  }
  let scale = Affine::scale(w.to_double() / area.w, h.to_double() / area.h)
  let matrix = scale.multiply(inside)
  // A tile of whole pixels keeps its edges sharp when no sample lies between two pixels.
  let whole = (a : Double, b : Double) => (a - b.round()).abs() < 1.0e-6
  let filter = if m.b == 0 && m.c == 0 && whole(sx, sx) && whole(sy, sy) {
    Filter::Nearest
  } else {
    Linear
  }
  let paint = (tile : Bitmap) => {
    let back = Affine::translate(area.x, area.y).multiply(
      Affine::scale(area.w / w.to_double(), area.h / h.to_double()),
    )
    Cover::Plain(Transformed(Pattern(tile, back, filter), place))
  }
  for t in j.tiles {
    if physical_equal(t.node, n) &&
      t.matrix.same(matrix) &&
      t.view.w == view.w &&
      t.view.h == view.h &&
      t.canvas.bitmap.width_px == w &&
      t.canvas.bitmap.height_px == h {
      draw(j, paint(t.canvas.bitmap))
      return true
    }
  }
  let canvas = j.surface(v.canvas, w, h)
  let inner : View = {
    canvas,
    base: Affine::identity(),
    matrix,
    clip: None,
    style: Style::new(j.color).with_props(source.outer),
    context: None,
    at: { ..v.at.within(source, view~), chain: Link(n, v.at.chain), },
  }
  j.run([
    j => j.each(source.children, 0, inner),
    j => {
      if j.tiles.length() >= 4 {
        j.release(j.tiles.remove(0).canvas)
      }
      j.tiles.push({ node: n, matrix, view, canvas, })
      draw(j, paint(canvas.bitmap))
    },
  ])
  true
}
