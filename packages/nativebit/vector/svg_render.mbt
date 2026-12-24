///|
/// The definitions and named elements around what is being drawn, to find cycles.
priv enum Chain {
  End
  Link(Node, Chain)
}

///|
fn Chain::has(c : Chain, n : Node) -> Bool {
  for rest = c {
    match rest {
      End => break false
      Link(k, next) =>
        if physical_equal(k, n) {
          break true
        } else {
          continue next
        }
    }
  }
}

///|
/// Where and how to draw.
priv struct View {
  canvas : Canvas
  /// Pixels of the whole picture to pixels of `canvas`.
  base : Affine
  /// User space to pixels of `canvas`.
  matrix : Affine
  clip : Mask?
  style : Style
  chain : Chain
  context : Context?
  /// The size that a `use` gives to an `svg` it refers to.
  size : (Double?, Double?)
}

///|
/// The paint that `context-fill` and `context-stroke` stand for.
priv struct Context {
  fill : Ink
  stroke : Ink
  color : @nb.Color
  bounds : VectorRect?
  /// Its user space to pixels of the whole picture.
  matrix : Affine
  outer : Context?
}

///|
/// Draw into `dst` until done. On `Limit` a part of the picture is on the canvas.
pub fn Svg::render(
  svg : Svg,
  c : Canvas,
  dst : VectorRect,
  current_color : @nb.Color,
) -> Unit raise SvgError {
  ignore(svg.start(c, dst, current_color).step(() => false))
}

///|
/// Begin to draw into `dst`. Nothing is drawn before the first step, and nothing else may draw
/// on `c` before the last one.
pub fn Svg::start(
  svg : Svg,
  c : Canvas,
  dst : VectorRect,
  current_color : @nb.Color,
) -> SvgJob {
  let work : Work = { left: svg.work, }
  let canvas = { ..c, work: Some(work), raster: no_rows, dirty: None, }
  let output = c.bitmap.bytes.length().to_int64()
  let j : SvgJob = {
    svg,
    canvas,
    raster: no_rows,
    target: c,
    work,
    tasks: [],
    color: current_color,
    lights: None,
    tiles: [],
    pos: 0,
    layer_bytes: 0,
    max_layer_bytes: (output * 6).max(67108864),
  }
  if dst.w > 0 && dst.h > 0 {
    c.ready()
    j.raster = c.raster
    c.raster = no_rows
    let v : View = {
      canvas,
      base: Affine::identity(),
      matrix: c.state.matrix,
      clip: c.state.clip,
      style: Style::new(current_color),
      chain: Link(svg.root, End),
      context: None,
      size: (None, None),
    }
    j.push(j => j.document(svg, v, dst, c.state.opacity))
  }
  j
}

///|
fn SvgJob::document(
  j : SvgJob,
  svg : Svg,
  v : View,
  dst : VectorRect,
  opacity : Double,
) -> Unit raise SvgError {
  let root = svg.root
  if !root.shown {
    return
  }
  let aspect = attr(root.attrs, "preserveAspectRatio")
  let clip = if aspect.contains("slice") { Some(dst) } else { None }
  j.clipped(v, clip, (j, v) => {
    let matrix = if root.attrs.contains("transform") {
      // Seen from outside the root is a box of a page: its transform applies between its size and
      // its view box, about the middle.
      let size : VectorRect = { x: 0, y: 0, w: svg.width, h: svg.height, }
      let turn = root.transform("transform", view=size, origin="50% 50%")
      v.matrix
      .multiply(viewport(size, dst, aspect))
      .multiply(turn)
      .multiply(viewport(svg.view_box, size, aspect))
    } else {
      v.matrix.multiply(viewport(svg.view_box, dst, aspect))
    }
    let v = { ..v, matrix, style: v.style.with_props(root.props), }
    if root.effects || opacity != 1 {
      j.effects(root, v, opacity)
    } else {
      j.each(root.children, 0, v)
    }
  })
}

///|
fn SvgJob::each(
  j : SvgJob,
  nodes : Array[Node],
  from : Int32,
  v : View,
) -> Unit raise SvgError {
  let mut i = from
  while i < nodes.length() && !nodes[i].shown {
    i += 1
  }
  if i < nodes.length() {
    let n = nodes[i]
    if i + 1 < nodes.length() {
      j.push(j => j.each(nodes, i + 1, v))
    }
    if n.tag != "symbol" {
      j.draw(n, v)
    }
  }
}

///|
fn SvgJob::draw(j : SvgJob, n : Node, v : View) -> Unit raise SvgError {
  if !n.shown {
    return
  }
  j.pos = n.pos
  j.spend(128)
  let v = {
    ..v,
    matrix: v.matrix.multiply(n.matrix),
    style: v.style.with_props(n.props),
  }
  if n.effects {
    j.effects(n, v, 1)
  } else {
    j.content(n, v, 1)
  }
}

///|
/// Draw what is in `n` or its shape. `alpha` is for a node that paints only once.
fn SvgJob::content(
  j : SvgJob,
  n : Node,
  v : View,
  alpha : Double,
) -> Unit raise SvgError {
  if n.path is Some(p) {
    j.shape(n, p, v, alpha)
    return
  }
  match n.tag {
    "image" => j.image(n, v, alpha)
    "g" | "a" | "switch" | "symbol" => {
      let chain = if n.attrs.contains("id") {
        Link(n, v.chain)
      } else {
        v.chain
      }
      j.each(n.children, 0, { ..v, chain, })
    }
    "svg" => {
      if physical_equal(n, j.svg.root) {
        j.each(n.children, 0, v)
        return
      }
      guard placement(n, n, v.size) is Some((m, clip)) else { return }
      j.clipped({ ..v, size: (None, None), }, clip, (j, v) => {
        j.each(n.children, 0, { ..v, matrix: v.matrix.multiply(m), })
      })
    }
    "use" => {
      guard j.svg.target(n, v.chain) is Some(target) else { return }
      let context : Context = {
        fill: v.style.fill,
        stroke: v.style.stroke,
        color: v.style.color,
        bounds: j.object_box(n),
        matrix: v.matrix_in_picture(),
        outer: v.context,
      }
      let v = { ..v, chain: Link(target, v.chain), context: Some(context), }
      if target.tag == "symbol" {
        guard placement(target, n, (None, None)) is Some((m, clip)) else {
          return
        }
        j.clipped(v, clip, (j, v) => {
          j.draw(target, { ..v, matrix: v.matrix.multiply(m), })
        })
      } else {
        let matrix = v.matrix.multiply(
          Affine::translate(n.num("x"), n.num("y")),
        )
        let size = (n.length("width"), n.length("height"))
        j.draw(target, { ..v, matrix, size, })
      }
    }
    _ => ()
  }
}

///|
fn View::matrix_in_picture(v : View) -> Affine {
  v.base.invert().unwrap_or(v.base).multiply(v.matrix)
}

///|
/// The element a `use` shows, unless that would show the `use` again.
fn Svg::target(svg : Svg, n : Node, chain : Chain) -> Node? {
  guard link(attr(n.attrs, "href")) is Some(id) &&
    svg.ids.get(id) is Some(target) else {
    return None
  }
  if physical_equal(target, n) || chain.has(target) {
    None
  } else {
    Some(target)
  }
}

///|
fn link(href : String) -> String? {
  href.trim().strip_prefix("#").map(id => id.to_owned())
}

///|
/// The space inside an `svg` or `symbol` that is placed by the size attributes of `by`, and the
/// rectangle it is clipped to outside of that space.
fn placement(
  n : Node,
  by : Node,
  size : (Double?, Double?),
) -> (Affine, VectorRect?)? {
  let get = key => {
    match by.length(key) {
      None => n.length(key)
      v => v
    }
  }
  let own_w = get("width")
  let own_h = get("height")
  let moved = n.tag == "symbol"
  let d : VectorRect = {
    x: by.num("x") + (if moved { n.num("x") } else { 0 }),
    y: by.num("y") + (if moved { n.num("y") } else { 0 }),
    w: size.0.unwrap_or(own_w.unwrap_or(by.view.w)),
    h: size.1.unwrap_or(own_h.unwrap_or(by.view.h)),
  }
  if d.w <= 0 || d.h <= 0 {
    return None
  }
  let m = match box_of(n.attrs) {
    Some(b) => viewport(b, d, attr(n.attrs, "preserveAspectRatio"))
    None => Affine::translate(d.x, d.y)
  }
  let sized = moved ||
    size is ((Some(_), _) | (_, Some(_))) ||
    (own_w is Some(_) && own_h is Some(_))
  let open = attr(n.attrs, "overflow") is ("visible" | "auto")
  Some((m, if sized && !open { Some(d) } else { None }))
}

///|
/// Run `draw` with its output clipped to a rectangle in user space.
fn SvgJob::clipped(
  j : SvgJob,
  v : View,
  rect : VectorRect?,
  draw : (SvgJob, View) -> Unit raise SvgError,
) -> Unit raise SvgError {
  guard rect is Some(r) else {
    draw(j, v)
    return
  }
  let c = v.canvas
  let m = v.matrix
  if (m.b == 0 && m.c == 0) || (m.a == 0 && m.d == 0) {
    let d = m.map_box(r)
    if d.x <= 0 &&
      d.y <= 0 &&
      d.x + d.w >= c.bitmap.width_px.to_double() &&
      d.y + d.h >= c.bitmap.height_px.to_double() {
      draw(j, v)
      return
    }
  }
  let p = Path::new()
  p.rect(r)
  let mask = j.mask_for(c)
  j.run([
    j => j.clip_shape(c, p, NonZero, m, v.clip, mask),
    j => draw(j, { ..v, clip: Some(mask), }),
    _ => c.masks.push(mask),
  ])
}

///|
fn SvgJob::mask_for(j : SvgJob, c : Canvas) -> Mask raise SvgError {
  let pixels = c.bitmap.width_px * c.bitmap.height_px
  j.spend(pixels / 8)
  if c.masks.is_empty() {
    j.hold(pixels.to_int64())
  }
  c.take_mask()
}

///|
/// Add a shape to `mask`, inside of `clip`.
fn SvgJob::clip_shape(
  j : SvgJob,
  c : Canvas,
  p : Path,
  rule : FillRule,
  matrix : Affine,
  clip : Mask?,
  mask : Mask,
) -> Unit raise SvgError {
  j.lend(c)
  c.state = { matrix, opacity: 1, clip, }
  for contour in c.flat(p) {
    c.add_edges(contour.points)
  }
  let s = c.shape(
    rule,
    (_, _) => pixel(@nb.Color::transparent()),
    mask=Some(mask),
  )
  j.shape_rows(c, s, s.top)
}

///|
fn SvgJob::shape(
  j : SvgJob,
  n : Node,
  p : Path,
  v : View,
  alpha : Double,
) -> Unit raise SvgError {
  let s = v.style
  if !s.visible {
    return
  }
  let part = (k : Int32) => {
    (j : SvgJob) => {
      match k {
        0 =>
          j.with_paint(s.fill, v, j => j.object_box(n), (j, paint) => {
            j.fill(v, p, paint, s.fill_rule, alpha * s.fill_opacity)
          })
        1 =>
          j.with_paint(s.stroke, v, j => j.object_box(n), (j, paint) => {
            j.stroke(n, v, p, paint, alpha * s.stroke_opacity)
          })
        _ => j.markers(n, p, v)
      }
    }
  }
  let marked = s.marker_start != "" || s.marker_mid != "" || s.marker_end != ""
  if marked {
    j.run([part(s.order.0), part(s.order.1), part(s.order.2)])
  } else if s.stroke is NoInk {
    part(0)(j)
  } else if s.fill is NoInk {
    part(1)(j)
  } else if s.order is ((1, _, _) | (2, 1, _)) {
    j.run([part(1), part(0)])
  } else {
    j.run([part(0), part(1)])
  }
}

///|
fn SvgJob::fill(
  j : SvgJob,
  v : View,
  p : Path,
  paint : Paint,
  rule : FillRule,
  opacity : Double,
) -> Unit raise SvgError {
  let c = v.canvas
  c.state = { matrix: v.matrix, opacity, clip: v.clip, }
  if c.opaque_rect(p, paint) {
    return
  }
  j.lend(c)
  for contour in c.flat(p) {
    c.add_edges(contour.points)
  }
  let s = c.shape(rule, shader(paint, v.matrix), paint~)
  j.shape_rows(c, s, s.top)
}

///|
fn SvgJob::stroke(
  j : SvgJob,
  n : Node,
  v : View,
  p : Path,
  paint : Paint,
  opacity : Double,
) -> Unit raise SvgError {
  let c = v.canvas
  let line = match n.length("pathLength") {
    Some(0) => { ..v.style.line, dash: [], }
    Some(whole) if whole > 0 && !v.style.line.dash.is_empty() => {
      let k = p.length(tolerance=0.01) / whole
      let line = v.style.line
      {
        ..line,
        dash: line.dash.map(d => d * k),
        dash_offset: line.dash_offset * k,
      }
    }
    _ => v.style.line
  }
  if line.width <= 0 {
    return
  }
  j.lend(c)
  let s = if n.attrs.get("vector-effect") is Some("non-scaling-stroke") {
    // The width counts in the space around the picture: move the path there instead.
    let host = v.base.multiply(j.target.state.matrix)
    guard host.invert() is Some(inv) else { return }
    let m = inv.multiply(v.matrix)
    c.state = { matrix: host, opacity, clip: v.clip, }
    c.add_stroke(p.transform(m), line)
    let paint = Transformed(paint, m)
    c.shape(NonZero, shader(paint, host), paint~)
  } else {
    c.state = { matrix: v.matrix, opacity, clip: v.clip, }
    c.stroke_shape(p, paint, line)
  }
  j.shape_rows(c, s, s.top)
}
