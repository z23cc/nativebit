///|
/// Resolve `ink` in the user space of `v` and draw with it. `bounds` is the box that relative
/// units refer to.
fn SvgJob::with_paint(
  j : SvgJob,
  ink : Ink,
  v : View,
  bounds : () -> VectorRect?,
  draw : (SvgJob, Paint) -> Unit raise SvgError,
) -> Unit raise SvgError {
  match ink {
    NoInk => ()
    Color(c) => draw(j, Solid(c))
    Current => draw(j, Solid(v.style.color))
    ContextFill | ContextStroke => {
      guard v.context is Some(x) else { return }
      let matrix = Affine::translate(-v.origin.x, -v.origin.y).multiply(
        x.matrix,
      )
      guard v.matrix.invert() is Some(inv) else { return }
      let style = Style::new(x.color)
      j.with_paint(
        if ink is ContextFill {
          x.fill
        } else {
          x.stroke
        },
        { ..v, matrix, style, context: x.outer, },
        () => x.bounds,
        (j, p) => {
          draw(
            j,
            match p {
              Solid(_) => p
              _ => Transformed(p, inv.multiply(matrix))
            },
          )
        },
      )
    }
    Server(id, other) =>
      match j.svg.ids.get(id) {
        Some({ tag: "linearGradient" | "radialGradient", .. } as n) =>
          match j.gradient(n, bounds) {
            Some(p) => draw(j, p)
            None => j.with_paint(other, v, bounds, draw)
          }
        Some({ tag: "pattern", .. } as n) => {
          if v.chain.has(n) {
            return
          }
          if !j.pattern(n, v, bounds, draw) {
            j.with_paint(other, v, bounds, draw)
          }
        }
        Some(_) => ()
        None => j.with_paint(other, v, bounds, draw)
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
  let gradient = n.tag != "pattern"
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
        next.tag == "pattern"
      }) else {
      break
    }
    k = next
  }
  None
}

///|
/// A coordinate in user units or, without `user`, as a part of the box.
fn Svg::coordinate(
  svg : Svg,
  n : Node,
  key : String,
  user : Bool,
  fallback : String,
) -> Double {
  let k = svg.setter(n, key)
  let one : VectorRect = { x: 0, y: 0, w: 1, h: 1, }
  let view = if user { k.view } else { one }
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
  bounds : () -> VectorRect?,
) -> Paint? raise SvgError {
  let svg = j.svg
  guard svg.filled(n) is Some(source) else { return None }
  j.spend(128 * source.children.length())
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
    return Some(Solid(only.color))
  }
  let stops = straight_stops(stops)
  let user = attr(svg.setter(n, "gradientUnits").attrs, "gradientUnits") ==
    "userSpaceOnUse"
  let m = svg.setter(n, "gradientTransform").transform("gradientTransform")
  let m = if user {
    m
  } else {
    guard unit_box(bounds()) is Some(t) else { return None }
    t.multiply(m)
  }
  let spread : Spread = match
    attr(svg.setter(n, "spreadMethod").attrs, "spreadMethod") {
    "repeat" => Repeat
    "reflect" => Reflect
    _ => Pad
  }
  let get = (key, fallback) => svg.coordinate(n, key, user, fallback)
  if n.tag == "linearGradient" {
    let a = pt(get("x1", "0"), get("y1", "0"))
    let b = pt(get("x2", "100%"), get("y2", "0"))
    return Some(Transformed(Linear(a, b, stops, spread), m))
  }
  let r = get("r", "50%")
  if r <= 0 {
    return Some(Solid(stops[stops.length() - 1].color))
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
  if fr == 0 {
    return Some(Transformed(Radial(c, r, f, stops, spread), m))
  }
  if fr == r {
    let edge = [
      { ..stops[0], offset: 1, },
      { ..stops[stops.length() - 1], offset: 1, },
    ]
    return Some(Transformed(Radial(c, r, c, edge, Pad), m))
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
  Some(
    Transformed(
      Radial(
        c,
        r,
        f.sub(c.sub(f).mul(back)),
        stops.map(s => { ..s, offset: (s.offset + back) / whole, }),
        spread,
      ),
      m,
    ),
  )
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
  canvas : Canvas
}

///|
/// Draw with a pattern. False means that it cannot paint anything here.
fn SvgJob::pattern(
  j : SvgJob,
  n : Node,
  v : View,
  bounds : () -> VectorRect?,
  draw : (SvgJob, Paint) -> Unit raise SvgError,
) -> Bool raise SvgError {
  let svg = j.svg
  guard svg.filled(n) is Some(source) else { return false }
  let get = key => attr(svg.setter(n, key).attrs, key)
  let user = get("patternUnits") == "userSpaceOnUse"
  let relative = get("patternContentUnits") == "objectBoundingBox"
  let area : VectorRect = {
    x: svg.coordinate(n, "x", user, "0"),
    y: svg.coordinate(n, "y", user, "0"),
    w: svg.coordinate(n, "width", user, "0"),
    h: svg.coordinate(n, "height", user, "0"),
  }
  let box = if user && !relative {
    Affine::identity()
  } else {
    guard unit_box(bounds()) is Some(t) else { return false }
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
  let inside = match box_of(svg.setter(n, "viewBox").attrs) {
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
    Paint::Transformed(Pattern(tile, back, filter), place)
  }
  for t in j.tiles {
    if physical_equal(t.node, n) &&
      t.matrix.same(matrix) &&
      t.canvas.bitmap.width_px == w &&
      t.canvas.bitmap.height_px == h {
      draw(j, paint(t.canvas.bitmap))
      return true
    }
  }
  let canvas = j.surface(v.canvas, w, h)
  let inner : View = {
    canvas,
    origin: pt(0, 0),
    matrix,
    clip: None,
    style: Style::new(j.color).with_props(source.outer),
    chain: Link(n, v.chain),
    context: None,
    size: (None, None),
  }
  j.run([
    j => j.each(source.children, 0, inner),
    j => {
      if j.tiles.length() >= 4 {
        j.release(j.tiles.remove(0).canvas)
      }
      j.tiles.push({ node: n, matrix, canvas, })
      draw(j, paint(canvas.bitmap))
    },
  ])
  true
}
