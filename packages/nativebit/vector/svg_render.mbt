///|
/// Definitions and named elements, the last one first.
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
  context : Context?
  at : At
}

///|
/// The paint that `context-fill` and `context-stroke` stand for.
priv struct Context {
  fill : Ink
  stroke : Ink
  color : @nb.Color
  bounds : VectorRect?
  /// Its user space to pixels of the whole picture, and what lengths in it refer to.
  matrix : Affine
  space : Space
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
  let work = Work::new(svg.work)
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
      context: None,
      at: svg.top(0),
    }
    j.push(j => j.document(svg, v, dst, c.state.opacity))
  }
  j
}

///|
/// The place of the root of a document.
fn Svg::top(svg : Svg, depth : Int32) -> At {
  {
    space: svg.root.given,
    size: (None, None),
    chain: Link(svg.root, End),
    depth,
  }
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
  j.clipped(v, clip, false, (j, v) => {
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
      j.content(root, v, 1)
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
  v.at.check(n)
  j.spend(128 + n.cost + v.at.depth)
  n.lay_out(v.at.space)
  if n.path is None && is_shape(n.tag) {
    return
  }
  let v = {
    ..v,
    matrix: v.matrix.multiply(n.matrix),
    style: v.style.with_props(n.props),
  }
  let draw : Step = j => {
    if n.effects {
      j.effects(n, v, 1)
    } else {
      j.content(n, v, 1)
    }
  }
  // A long way down goes over the list of tasks, not over the stack.
  if v.at.depth % 16 == 15 {
    j.push(draw)
  } else {
    draw(j)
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
  // A clip or a mask in between may have shown the same element somewhere else.
  n.lay_out(v.at.space)
  j.svg.place(j.work, n, v.at)
  if n.path is Some(p) {
    j.shape(n, p, v, alpha)
    return
  }
  if n.tag == "image" {
    j.image(n, v, alpha)
    return
  }
  guard j.svg.inside(n, v.at) is Some({ nodes, matrix, clip, at, }) else {
    return
  }
  let context : Context? = if n.tag == "use" {
    Some({
      fill: v.style.fill,
      stroke: v.style.stroke,
      color: v.style.color,
      bounds: j.object_box(n, v.at),
      matrix: v.matrix_in_picture(),
      space: v.at.space,
      outer: v.context,
    })
  } else {
    v.context
  }
  j.clipped(v, clip, true, (j, v) => {
    let v = { ..v, matrix: v.matrix.multiply(matrix), context, at, }
    if n.tag == "use" {
      j.draw(nodes[0], v)
    } else {
      j.each(nodes, 0, v)
    }
  })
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
/// Run `draw` with its output clipped to a rectangle in user space. `several` things in it that
/// share a soft edge are clipped as one picture.
fn SvgJob::clipped(
  j : SvgJob,
  v : View,
  rect : VectorRect?,
  several : Bool,
  draw : Draw,
) -> Unit raise SvgError {
  guard rect is Some(r) else {
    draw(j, v)
    return
  }
  let c = v.canvas
  let m = v.matrix
  let box = m.map_box(r)
  if (m.b == 0 && m.c == 0) || (m.a == 0 && m.d == 0) {
    if box.x <= 0 &&
      box.y <= 0 &&
      box.x + box.w >= c.bitmap.width_px.to_double() &&
      box.y + box.h >= c.bitmap.height_px.to_double() {
      draw(j, v)
      return
    }
  }
  let p = Path::new()
  p.rect(r)
  let mask = j.mask_for(c)
  let outer = v.clip
  let v = { ..v, clip: Some(mask), }
  j.run([
    j => j.clip_shape(c, p, NonZero, m, outer, mask),
    j => {
      // Something that blends has to see what lies below.
      if several && mask.soft && !j.svg.blends {
        guard j.layer(v, box) is Some(inner) else { return }
        j.run([
          j => draw(j, inner),
          j => j.composite(inner, v, 1, Normal),
          j => j.release(inner.canvas),
        ])
      } else {
        draw(j, v)
      }
    },
    _ => c.masks.push(mask),
  ])
}

///|
fn SvgJob::mask_for(j : SvgJob, c : Canvas) -> Mask raise SvgError {
  let { width_px: width, height_px: height, .. } = c.bitmap
  // One that was used before has only its own rows to clear.
  let rows = match c.masks.last() {
    Some(mask) => (mask.bottom - mask.top).max(0)
    None => {
      j.hold(width.to_int64() * height.to_int64())
      height
    }
  }
  j.spend(rows * width / 8)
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
  j.trace(c, Trace::fill(c, p), j => {
    let s = c.shape(
      rule,
      (_, _) => pixel(@nb.Color::transparent()),
      mask=Some(mask),
    )
    j.shape_rows(c, s, s.top)
  })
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
          j.with_paint(s.fill, v, j => j.object_box(n, v.at), (j, paint) => {
            j.fill(v, p, paint, s.fill_rule, alpha * s.fill_opacity)
          })
        1 =>
          j.with_paint(s.stroke, v, j => j.object_box(n, v.at), (j, paint) => {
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
  paint : Cover,
  rule : FillRule,
  opacity : Double,
) -> Unit raise SvgError {
  let c = v.canvas
  c.state = { matrix: v.matrix, opacity, clip: v.clip, }
  if paint is Plain(paint) && c.opaque_rect(p, paint) {
    return
  }
  j.lend(c)
  j.trace(c, Trace::fill(c, p), j => {
    let s = c.shape(rule, paint.shader(v.matrix), paint?=paint.plain())
    j.shape_rows(c, s, s.top)
  })
}

///|
/// Set the length of the path of `n` and then do `after`. `sum` is what came before `points`.
fn SvgJob::measured(
  j : SvgJob,
  n : Node,
  points : Flattener,
  sum : Double,
  after : Step,
) -> Unit raise SvgError {
  let mut sum = sum
  let stop = j.work.left - StepUnits
  while !points.is_done() {
    if j.work.left < stop {
      j.push(j => j.measured(n, points, sum, after))
      return
    }
    let contour = points.next()
    j.spend(points.cost)
    guard contour is Some(c) else { continue }
    let last = c.points.length() - 1
    for i in 0..<last {
      sum += c.points[i + 1].sub(c.points[i]).norm()
    }
    if c.closed {
      sum += c.points[0].sub(c.points[last]).norm()
    }
  }
  n.long = Some(sum)
  after(j)
}

///|
fn SvgJob::stroke(
  j : SvgJob,
  n : Node,
  v : View,
  p : Path,
  paint : Cover,
  opacity : Double,
) -> Unit raise SvgError {
  // The paint may have shown this element in another space.
  n.lay_out(v.at.space)
  let c = v.canvas
  let line = v.style.line
  if line.width <= 0 {
    return
  }
  let line = match n.length("pathLength") {
    _ if line.dash.is_empty() => line
    Some(0) => {
      // A length of zero stays zero and any other one has no end.
      let first = line.dash.search_by(d => d > 0).unwrap_or(0)
      {
        ..line,
        dash: if first % 2 == 0 {
          []
        } else {
          [0, 1.0e9]
        },
        dash_offset: 0,
      }
    }
    Some(whole) if whole > 0 => {
      guard n.long is Some(real) else {
        let box = n.outline(p, j.work)
        let points = p.flattener((box.w + box.h) * 1.0e-4)
        j.measured(n, points, 0, j => j.stroke(n, v, p, paint, opacity))
        return
      }
      let k = real / whole
      {
        ..line,
        dash: line.dash.map(d => d * k),
        dash_offset: line.dash_offset * k,
      }
    }
    _ => line
  }
  j.lend(c)
  let draw = (t : Trace, cover : Cover, matrix : Affine) => {
    j.trace(c, t, j => {
      let s = c.shape(NonZero, cover.shader(matrix), paint?=cover.plain())
      j.shape_rows(c, s, s.top)
    })
  }
  if n.attrs.get("vector-effect") is Some("non-scaling-stroke") {
    // The width counts in the space around the picture: move the path there instead.
    let host = v.base.multiply(j.target.state.matrix)
    guard host.invert() is Some(inv) else { return }
    let place = inv.multiply(v.matrix)
    c.state = { matrix: host, opacity, clip: v.clip, }
    draw(
      Trace::stroke(c.state.matrix.size(), p, line, place~),
      paint.under(place),
      host,
    )
    return
  }
  c.state = { matrix: v.matrix, opacity, clip: v.clip, }
  let small = p.commands.length() <= 64 &&
    line.dash.is_empty() &&
    ({
      let box = v.matrix.map_box(n.outline(p, j.work))
      box.w.max(box.h) < 8192
    })
  if small {
    // Small enough for one step and for the cache of outlines.
    let s = c.stroke_shape(
      p,
      paint.shader(v.matrix),
      line,
      paint?=paint.plain(),
    )
    j.shape_rows(c, s, s.top)
  } else {
    draw(Trace::stroke(c.state.matrix.size(), p, line), paint, v.matrix)
  }
}
