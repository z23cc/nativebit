///|
/// Filters work on pixels: everything here is in pixels of the canvas that the filter runs on,
/// with premultiplied colors in 8 bits.
priv struct SvgFilter {
  region : Box
  steps : Array[Primitive]
  /// How often each image is read. Image 0 is what the element draws, image `i + 1` is the result
  /// of step `i`. One that nothing reads is not made.
  uses : Array[Int32]
}

///|
priv struct Primitive {
  kind : Kind
  /// The part of the picture that keeps its result.
  area : Box
  /// Whether it computes with linear light.
  linear : Bool
}

///|
/// An image and whether only its alpha counts.
priv struct Input {
  image : Int32
  alpha : Bool
}

///|
priv enum Kind {
  Blur(Input, Double, Double)
  Offset(Input, Int32, Int32)
  Flood(Pixel)
  /// Four rows of factors for red, green, blue, alpha and one.
  Matrix(Input, Array[Double])
  /// New values of red, green, blue and alpha.
  Transfer(Input, Array[FixedArray[Byte]])
  Blend(Input, Input, Blend)
  Composite(Input, Input, Operator)
  Merge(Array[Input])
  Shadow(Input, Double, Double, Int32, Int32, Pixel)
  Spread(Input, Double, Double, Bool)
}

///|
fn Kind::inputs(k : Kind) -> Array[Input] {
  match k {
    Flood(_) => []
    Merge(list) => list
    Blend(a, b, _) | Composite(a, b, _) => [a, b]
    Blur(a, _, _)
    | Offset(a, _, _)
    | Matrix(a, _)
    | Transfer(a, _)
    | Shadow(a, _, _, _, _, _)
    | Spread(a, _, _, _) => [a]
  }
}

///|
priv enum Operator {
  Over
  In
  Out
  Atop
  Xor
  Arithmetic(Double, Double, Double, Double)
}

///|
/// Whole pixels from `x`, `y` up to `r`, `b`.
priv struct Box {
  x : Int32
  y : Int32
  r : Int32
  b : Int32
}

///|
/// The pixels that `r` touches. An edge that is on a pixel up to rounding ends there.
fn Box::of(m : Affine, r : VectorRect) -> Box {
  let d = m.map_box(r)
  let small = 1.0e-3
  {
    x: (d.x + small).floor().to_int(),
    y: (d.y + small).floor().to_int(),
    r: (d.x + d.w - small).ceil().to_int(),
    b: (d.y + d.h - small).ceil().to_int(),
  }
}

///|
fn Box::cut(a : Box, b : Box) -> Box {
  { x: a.x.max(b.x), y: a.y.max(b.y), r: a.r.min(b.r), b: a.b.min(b.b), }
}

///|
fn Box::moved(a : Box, x : Int32, y : Int32) -> Box {
  { x: a.x + x, y: a.y + y, r: a.r + x, b: a.b + y, }
}

///|
/// The filters of `n`, or none when something in them is wrong: then `n` is not drawn.
fn SvgJob::filters(j : SvgJob, n : Node, m : Affine) -> Array[SvgFilter]? {
  let list : Array[SvgFilter] = []
  guard n.attrs.get("filter") is Some(value) else { return Some(list) }
  guard filter_ids(value) is Some(ids) else { return Some(list) }
  let mut broken = false
  for id in ids {
    guard j.svg.ids.get(id) is Some({ tag: "filter", .. } as target) else {
      // Without one of them there is no filter at all.
      return Some([])
    }
    if j.svg.filled(target) is Some(source) &&
      source.children.any(k => is_left_out(k.tag)) {
      return Some([])
    }
    match j.filter(target, m, () => j.object_box(n)) {
      Some(f) => list.push(f)
      None => broken = true
    }
  }
  if list.is_empty() && broken {
    None
  } else {
    Some(list)
  }
}

///|
/// The filters that the property names. None for filter functions, which are reported and do
/// nothing.
fn filter_ids(value : String) -> Array[String]? {
  let ids : Array[String] = []
  let mut rest = value
  while rest != "" && rest != "none" {
    guard url(rest) is Some((id, more)) else { return None }
    ids.push(id)
    rest = more
  }
  Some(ids)
}

///|
/// The primitives that a filter with one of them can not be drawn without.
fn is_left_out(tag : String) -> Bool {
  tag
  is ("feConvolveMatrix"
  | "feDiffuseLighting"
  | "feDisplacementMap"
  | "feImage"
  | "feSpecularLighting"
  | "feTile"
  | "feTurbulence")
}

///|
fn SvgJob::filter(
  j : SvgJob,
  n : Node,
  m : Affine,
  bounds : () -> VectorRect?,
) -> SvgFilter? {
  let svg = j.svg
  let get = key => attr(svg.setter(n, key).attrs, key)
  let user = get("filterUnits") == "userSpaceOnUse"
  let relative = get("primitiveUnits") == "objectBoundingBox"
  let box = if user && !relative {
    Affine::identity()
  } else {
    guard unit_box(bounds()) is Some(t) else { return None }
    t
  }
  let at = (key, fallback) => svg.coordinate(n, key, user, fallback)
  let region : VectorRect = {
    x: at("x", "-10%"),
    y: at("y", "-10%"),
    w: at("width", "120%"),
    h: at("height", "120%"),
  }
  if region.w <= 0 || region.h <= 0 {
    return None
  }
  let region = if user { region } else { box.map_box(region) }
  guard svg.filled(n) is Some(source) else { return None }
  let kx = m.a * (if relative { box.a } else { 1 })
  let ky = m.d * (if relative { box.d } else { 1 })
  let steps : Array[Primitive] = []
  let names : Array[String] = []
  let areas : Array[VectorRect] = []
  let base = Style::new(j.color).with_props(source.outer)
  for child in source.children {
    let part = (key : String) => {
      let one : VectorRect = { x: 0, y: 0, w: 1, h: 1, }
      let v = child.length(key, view=if relative { one } else { child.view })
      match key {
        "x" => v.map(x => if relative { box.e + x * box.a } else { x })
        "y" => v.map(y => if relative { box.f + y * box.d } else { y })
        "width" => v.map(w => if relative { w * box.a } else { w })
        _ => v.map(h => if relative { h * box.d } else { h })
      }
    }
    let style = base.with_props(child.props)
    let input = (n : Node, key : String) => {
      let name = attr(n.attrs, key)
      let from = match name {
        "SourceGraphic" | "SourceAlpha" => 0
        "BackgroundImage" | "BackgroundAlpha" | "FillPaint" | "StrokePaint" => 0
        _ => {
          let mut k = steps.length()
          while k > 0 && names[k - 1] != name {
            k -= 1
          }
          if k > 0 && name != "" {
            k
          } else {
            steps.length()
          }
        }
      }
      { image: from, alpha: name == "SourceAlpha", }
    }
    guard primitive(child, style, kx, ky, input) is Some(kind) else { continue }
    // Without a size of its own it gets the area of its inputs.
    let e = Extent::new()
    for input in kind.inputs() {
      e.add(
        Affine::identity(),
        if input.image == 0 {
          region
        } else {
          areas[input.image - 1]
        },
      )
    }
    let whole = e.rect().unwrap_or(region)
    let area : VectorRect = {
      x: part("x").unwrap_or(whole.x),
      y: part("y").unwrap_or(whole.y),
      w: part("width").unwrap_or(whole.w).max(0),
      h: part("height").unwrap_or(whole.h).max(0),
    }
    steps.push({ kind, area: Box::of(m, area), linear: style.linear_filters, })
    names.push(attr(child.attrs, "result"))
    areas.push(area)
  }
  if steps.is_empty() {
    return None
  }
  let uses = Array::make(steps.length() + 1, 0)
  uses[steps.length()] = 1
  for i = steps.length() - 1; i >= 0; i = i - 1 {
    if uses[i + 1] > 0 {
      for input in steps[i].kind.inputs() {
        uses[input.image] += 1
      }
    }
  }
  Some({ region: Box::of(m, region), steps, uses, })
}

///|
/// The numbers of an attribute, or `fallback` when there is not one.
fn Node::number(n : Node, key : String, fallback : Double) -> Double {
  match numbers(attr(n.attrs, key)) {
    [v, ..] => safe(v)
    _ => fallback
  }
}

///|
/// A primitive with its lengths in pixels.
fn primitive(
  n : Node,
  style : Style,
  kx : Double,
  ky : Double,
  input : (Node, String) -> Input,
) -> Kind? {
  let a = n.attrs
  let flood = () => {
    let c = match ink(attr(a, "flood-color", fallback="black")) {
      Some(Color(c)) => c
      Some(Current) => style.color
      _ => @nb.Color::rgb(0, 0, 0)
    }
    pixel(c.with_opacity(Float::from_double(unit_of(a, "flood-opacity"))))
  }
  // One number for both axes, or two. Any other count gives none.
  let pair = (key : String) => {
    match numbers(attr(a, key)) {
      [x] => Some((x, x))
      [x, y] => Some((x, y))
      _ => None
    }
  }
  let sigma = (fallback : Double) => {
    let (x, y) = if a.contains("stdDeviation") {
      pair("stdDeviation").unwrap_or((0.0, 0.0))
    } else {
      (fallback, fallback)
    }
    let small = (v : Double) => if v < 0.05 { 0.0 } else { safe(v) }
    (small(x * kx), small(y * ky))
  }
  let shift = (fallback : Double) => {
    (
      safe(n.number("dx", fallback) * kx).round().to_int(),
      safe(n.number("dy", fallback) * ky).round().to_int(),
    )
  }
  match n.tag {
    "feGaussianBlur" => {
      let (x, y) = sigma(0)
      Some(Blur(input(n, "in"), x, y))
    }
    "feOffset" => {
      let (x, y) = shift(0)
      Some(Offset(input(n, "in"), x, y))
    }
    "feFlood" => Some(Flood(flood()))
    "feDropShadow" => {
      let (x, y) = sigma(2)
      let (dx, dy) = shift(2)
      Some(Shadow(input(n, "in"), x, y, dx, dy, flood()))
    }
    "feColorMatrix" => Some(Matrix(input(n, "in"), color_matrix(a)))
    "feComponentTransfer" =>
      Some(
        Transfer(
          input(n, "in"),
          ["feFuncR", "feFuncG", "feFuncB", "feFuncA"].map(tag => {
            let mut table = FixedArray::makei(256, i => i.to_byte())
            for child in n.children {
              if child.tag == tag && child.transfer() is Some(t) {
                table = t
              }
            }
            table
          }),
        ),
      )
    "feBlend" => {
      let mode = match blend_mode(attr(a, "mode")) {
        // Only the property has it.
        Plus => Normal
        mode => mode
      }
      Some(Blend(input(n, "in"), input(n, "in2"), mode))
    }
    "feComposite" => {
      let k = key => n.number(key, 0)
      let op = match attr(a, "operator") {
        "in" => In
        "out" => Out
        "atop" => Atop
        "xor" => Xor
        "lighter" => Arithmetic(0, 1, 1, 0)
        "arithmetic" => Arithmetic(k("k1"), k("k2"), k("k3"), k("k4"))
        _ => Over
      }
      Some(Composite(input(n, "in"), input(n, "in2"), op))
    }
    "feMerge" =>
      Some(
        Merge(
          n.children
          .filter(k => k.tag == "feMergeNode")
          .map(k => input(k, "in")),
        ),
      )
    "feMorphology" => {
      let (x, y) = pair("radius").unwrap_or((0.0, 0.0))
      // Without a radius on both axes it changes nothing.
      let on = x > 0 && y > 0
      Some(
        Spread(
          input(n, "in"),
          if on {
            safe(x * kx)
          } else {
            0
          },
          if on {
            safe(y * ky)
          } else {
            0
          },
          attr(a, "operator") == "dilate",
        ),
      )
    }
    _ => None
  }
}

///|
fn color_matrix(a : Map[String, String]) -> Array[Double] {
  let v = numbers(attr(a, "values")).map(safe)
  match (attr(a, "type"), v) {
    ("saturate", [s, ..]) => turned_colors(s, 0)
    ("hueRotate", [d, ..]) =>
      turned_colors(@math.cos(d * Pi / 180), @math.sin(d * Pi / 180))
    ("luminanceToAlpha", _) =>
      [
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0.2125, 0.7154, 0.0721, 0, 0,
      ]
    ("saturate" | "hueRotate", _) => turned_colors(1, 0)
    _ => if v.length() == 20 { v } else { turned_colors(1, 0) }
  }
}

///|
/// Distances from gray times `c`, and a quarter turn of them times `s`.
fn turned_colors(c : Double, s : Double) -> Array[Double] {
  [
    0.213 + 0.787 * c - 0.213 * s,
    0.715 - 0.715 * c - 0.715 * s,
    0.072 - 0.072 * c + 0.928 * s,
    0,
    0,
    0.213 - 0.213 * c + 0.143 * s,
    0.715 + 0.285 * c + 0.14 * s,
    0.072 - 0.072 * c - 0.283 * s,
    0,
    0,
    0.213 - 0.213 * c - 0.787 * s,
    0.715 - 0.715 * c + 0.715 * s,
    0.072 + 0.928 * c + 0.072 * s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]
}

///|
/// The new value for each value of a channel.
fn Node::transfer(n : Node) -> FixedArray[Byte]? {
  let v = numbers(attr(n.attrs, "tableValues")).map(safe)
  let count = v.length()
  let slope = n.number("slope", 1)
  let intercept = n.number("intercept", 0)
  let amplitude = n.number("amplitude", 1)
  let exponent = n.number("exponent", 1)
  let offset = n.number("offset", 0)
  let kind = attr(n.attrs, "type")
  if !(kind is ("identity" | "table" | "discrete" | "linear" | "gamma")) {
    return None
  }
  Some(
    FixedArray::makei(256, i => {
      let c = i.to_double() / 255
      let r = match kind {
        "table" if count > 1 => {
          let at = c * (count - 1).to_double()
          let k = at.to_int().min(count - 2)
          v[k] + (at - k.to_double()) * (v[k + 1] - v[k])
        }
        "table" | "discrete" if count > 0 =>
          v[(c * count.to_double()).to_int().min(count - 1)]
        "linear" => slope * c + intercept
        "gamma" => amplitude * @math.pow(c, exponent) + offset
        _ => c
      }
      byte(unit(r) * 255)
    }),
  )
}

///|
/// How far a pixel can get, so that what lies outside of the canvas is still drawn when it
/// matters, and how far a blur looks over the edge of the region.
fn SvgFilter::reach(f : SvgFilter) -> (Int32, Int32) {
  let mut sum = 0.0
  let mut edge = 0.0
  for step in f.steps {
    let (blur, way) = match step.kind {
      Blur(_, x, y) => (x.max(y), 0.0)
      Offset(_, x, y) => (0, x.abs().max(y.abs()).to_double())
      Shadow(_, sx, sy, x, y, _) =>
        (sx.max(sy), x.abs().max(y.abs()).to_double())
      Spread(_, x, y, _) => (0, x.max(y) + 1)
      _ => (0, 0)
    }
    let blur = if blur > 0 { 4.0 * blur + 2 } else { 0.0 }
    sum += blur + way
    edge = edge.max(blur)
  }
  (sum.min(1.0e6).to_int(), edge.min(1.0e6).to_int())
}

///|
/// The space that filters run in: the axes of the element, without turning or skewing.
fn filter_space(m : Affine) -> Affine {
  if m.b == 0 && m.c == 0 && m.a > 0 && m.d > 0 {
    m
  } else {
    Affine::scale(
      (m.a * m.a + m.b * m.b).sqrt(),
      (m.c * m.c + m.d * m.d).sqrt(),
    )
  }
}

///|
/// Draw with `content` and put the result through `filters`. `done` gets the view with it, or is
/// not called when nothing can be seen.
fn SvgJob::filtered(
  j : SvgJob,
  v : View,
  space : Affine,
  filters : Array[SvgFilter],
  content : Draw,
  done : Draw,
) -> Unit raise SvgError {
  // From where the filter runs to the canvas of `v`.
  guard space.invert() is Some(inv) else { return }
  let place = v.matrix.multiply(inv)
  let turned = !physical_equal(space, v.matrix)
  guard place.invert() is Some(back) else { return }
  let b = v.canvas.bitmap
  let (top, bottom) = match v.clip {
    Some(k) => (k.top.min(b.height_px), k.bottom)
    None => (0, b.height_px)
  }
  if top >= bottom {
    return
  }
  let seen = Box::of(back, {
    x: 0,
    y: top.to_double(),
    w: b.width_px.to_double(),
    h: (bottom - top).to_double(),
  })
  // A blur wider than the canvas is close to flat: more around it would not show.
  let most = b.width_px.max(b.height_px)
  let far = filters.fold(init=0, (n, f) => n + f.reach().0).min(most)
  let mut box : Box = {
    x: seen.x - far,
    y: seen.y - far,
    r: seen.r + far,
    b: seen.b + far,
  }
  if filters is [only] {
    // The boxes of a blur follow each other: what one puts over the edge the next one needs.
    let edge = only.reach().1.min(most)
    box = box.cut({
      x: only.region.x - edge,
      y: only.region.y - edge,
      r: only.region.r + edge,
      b: only.region.b + edge,
    })
  }
  if box.x >= box.r || box.y >= box.b {
    return
  }
  let (w, h) = (box.r - box.x, box.b - box.y)
  let slide = Affine::translate(-box.x.to_double(), -box.y.to_double())
  let inner = {
    ..v,
    canvas: j.surface(v.canvas, w, h),
    base: slide.multiply(back).multiply(v.base),
    matrix: slide.multiply(space),
    clip: None,
  }
  let last = Ref(inner.canvas)
  let steps : Array[Step] = [j => content(j, inner)]
  for f in filters {
    steps.push(j => j.filter_all(f, last, box))
  }
  steps.push(j => {
    if !turned {
      done(j, { ..inner, canvas: last.val, })
      return
    }
    let area : VectorRect = { x: 0, y: 0, w: w.to_double(), h: h.to_double(), }
    let m = place.multiply(
      Affine::translate(box.x.to_double(), box.y.to_double()),
    )
    guard j.layer(v, m.map_box(area)) is Some(outer) else { return }
    j.run([
      j => {
        let m = outer.base
          .multiply(v.base.invert().unwrap_or(v.base))
          .multiply(m)
        j.bitmap(outer, last.val.bitmap, area, m, Linear, 1)
      },
      j => j.release(last.val),
      j => done(j, outer),
    ])
  })
  j.run(steps)
}

///|
/// The images of a filter while it runs, whether each is in linear light, and how many readers
/// it still has.
priv struct FilterRun {
  images : Array[Canvas]
  linear : Array[Bool]
  uses : Array[Int32]
}

///|
/// Replace `last` by what the filter makes of it.
fn SvgJob::filter_all(
  j : SvgJob,
  f : SvgFilter,
  last : Ref[Canvas],
  box : Box,
) -> Unit {
  let run : FilterRun = {
    images: [last.val],
    linear: [false],
    uses: f.uses.copy(),
  }
  let place = (b : Box) => b.moved(-box.x, -box.y)
  let steps : Array[Step] = [j => j.crop(run.images[0], place(f.region))]
  if run.uses[0] == 0 {
    steps.push(j => j.release(run.images[0]))
  }
  for i, primitive in f.steps {
    if run.uses[i + 1] == 0 {
      // Nothing reads it, and the inputs do not count it as a reader.
      steps.push(_ => {
        run.images.push(run.images[0])
        run.linear.push(false)
      })
      continue
    }
    steps.push(j => {
      let steps : Array[Step] = []
      let (out, linear) = j.primitive(run, primitive, steps)
      run.images.push(out)
      run.linear.push(linear)
      steps.push(j => j.crop(out, place(primitive.area)))
      j.run(steps)
    })
  }
  steps.push(j => {
    let steps : Array[Step] = []
    let out = j.take(
      run,
      { image: f.steps.length(), alpha: false, },
      false,
      steps,
    )
    last.val = out
    steps.push(j => j.crop(out, place(f.region)))
    j.run(steps)
  })
  j.run(steps)
}

///|
/// Clear what is outside of `box`.
fn SvgJob::crop(j : SvgJob, c : Canvas, box : Box) -> Unit raise SvgError {
  let b = c.bitmap
  let whole : Box = { x: 0, y: 0, r: b.width_px, b: b.height_px, }
  let box = box.cut(whole)
  c.mark(0, 0, b.width_px, b.height_px)
  if box.x == 0 && box.y == 0 && box.r == b.width_px && box.b == b.height_px {
    return
  }
  j.rows(0, b.height_px, b.width_px / 4 + 1, (top, bottom) => {
    for y in top..<bottom {
      let row = y * b.stride
      let (x, r) = if y >= box.y && y < box.b && box.x < box.r {
        (box.x, box.r)
      } else {
        (b.width_px, b.width_px)
      }
      for span in [(0, x), (r, b.width_px)] {
        // An empty span at the very end counts as out of bounds.
        if span.0 < span.1 {
          b.bytes.fill(b'\x00', start=row + span.0 * 4, end=row + span.1 * 4)
        }
      }
    }
  })
}

///|
/// An image to write on, in the wanted light, once `steps` have run. Its last reader gets the
/// image itself. Who takes an image releases it or passes it on.
fn SvgJob::take(
  j : SvgJob,
  run : FilterRun,
  input : Input,
  linear : Bool,
  steps : Array[Step],
) -> Canvas raise SvgError {
  let i = input.image
  let from = run.images[i]
  let b = from.bitmap
  run.uses[i] -= 1
  let last = run.uses[i] == 0
  let same = run.linear[i] == linear && !input.alpha
  if last && same {
    return from
  }
  let out = if last && !input.alpha {
    from
  } else {
    j.surface(from, b.width_px, b.height_px)
  }
  let (src, dst) = (b.bytes, out.bitmap.bytes)
  let table = if same || input.alpha {
    None
  } else {
    Some(j.light_table(linear))
  }
  steps.push(j => {
    j.rows(0, b.height_px, b.width_px, (top, bottom) => {
      let start = top * b.stride
      let end = bottom * b.stride
      if same {
        src.blit_to(dst, len=end - start, src_offset=start, dst_offset=start)
        return
      }
      for i = start; i < end; i = i + 4 {
        let a = src[i + 3]
        dst[i + 3] = a
        if table is Some(t) {
          let a = a.to_int()
          for k in i..<(i + 3) {
            let v = src[k].to_int()
            dst[k] = if a == 255 {
              t[v]
            } else if a == 0 {
              b'\x00'
            } else {
              let v = t[((v * 255 + a / 2) / a).min(255)].to_int()
              ((v * a + 127) / 255).to_byte()
            }
          }
        }
      }
    })
  })
  if last && input.alpha {
    steps.push(j => j.release(from))
  }
  out
}

///|
/// From sRGB to linear light or back, for values of 8 bits.
fn SvgJob::light_table(j : SvgJob, linear : Bool) -> FixedArray[Byte] {
  let (to, back) = match j.lights {
    Some(t) => t
    None => {
      let make = (f : (Double) -> Double) => {
        FixedArray::makei(256, i => byte(f(i.to_double() / 255) * 255))
      }
      let t = (
        make(c => {
          if c <= 0.04045 {
            c / 12.92
          } else {
            @math.pow((c + 0.055) / 1.055, 2.4)
          }
        }),
        make(c => {
          if c <= 0.0031308 {
            c * 12.92
          } else {
            1.055 * @math.pow(c, 1.0 / 2.4) - 0.055
          }
        }),
      )
      j.lights = Some(t)
      t
    }
  }
  if linear {
    to
  } else {
    back
  }
}

///|
/// The result of one primitive once `steps` have run, and whether it is in linear light.
fn SvgJob::primitive(
  j : SvgJob,
  run : FilterRun,
  primitive : Primitive,
  steps : Array[Step],
) -> (Canvas, Bool) raise SvgError {
  let linear = primitive.linear
  let take = (j : SvgJob, input) => j.take(run, input, linear, steps)
  let first = run.images[0]
  let w = first.bitmap.width_px
  let h = first.bitmap.height_px
  let out = match primitive.kind {
    Blur(input, x, y) => {
      let out = take(j, input)
      steps.push(j => j.blur(out, x, y))
      out
    }
    Offset(input, dx, dy) => {
      let linear = run.linear[input.image]
      let from = j.take(run, input, linear, steps)
      if dx == 0 && dy == 0 {
        return (from, linear)
      }
      let out = j.surface(first, w, h)
      steps.push(j => j.move_to(from, out, dx, dy))
      steps.push(j => j.release(from))
      return (out, linear)
    }
    Flood(p) => {
      let out = j.surface(first, w, h)
      steps.push(j => j.each_pixel(out, (_, _) => p))
      return (out, false)
    }
    Matrix(input, m) => {
      let out = take(j, input)
      steps.push(j => {
        j.each_pixel(out, (p, _) => {
          let a = p.a / 255
          let k = if a > 0 { 1.0 / p.a } else { 0.0 }
          let (r, g, b) = (p.r * k, p.g * k, p.b * k)
          let row = (i : Int32) => {
            unit(
              m[i] * r + m[i + 1] * g + m[i + 2] * b + m[i + 3] * a + m[i + 4],
            )
          }
          let a = row(15) * 255
          { b: row(10) * a, g: row(5) * a, r: row(0) * a, a, }
        })
      })
      out
    }
    Transfer(input, t) => {
      let out = take(j, input)
      steps.push(j => {
        j.each_pixel(out, (p, _) => {
          let a = t[3][p.a.to_int()].to_int().to_double()
          let k = if p.a > 0 { 255.0 / p.a } else { 0.0 }
          let one = (t : FixedArray[Byte], v : Double) => {
            t[byte(v * k).to_int()].to_int().to_double() * a / 255
          }
          { b: one(t[2], p.b), g: one(t[1], p.g), r: one(t[0], p.r), a, }
        })
      })
      out
    }
    Blend(top, under, mode) => {
      let top = take(j, top)
      let out = take(j, under)
      steps.push(j => j.combine(top, out, (p, q) => mode.mix(q, p, 1)))
      out
    }
    Composite(top, under, op) => {
      let top = take(j, top)
      let out = take(j, under)
      steps.push(j => j.combine(top, out, (p, q) => op.mix(p, q)))
      out
    }
    Merge(list) => {
      guard list is [bottom, .. rest] else {
        return (j.surface(first, w, h), linear)
      }
      let out = take(j, bottom)
      for input in rest {
        let top = take(j, input)
        steps.push(j => j.combine(top, out, (p, q) => Operator::Over.mix(p, q)))
      }
      out
    }
    Shadow(input, x, y, dx, dy, color) => {
      let out = take(j, input)
      let shadow = j.surface(first, w, h)
      let color = if linear { color.mapped(j.light_table(true)) } else { color }
      steps.push(j => {
        j.each_pixel(shadow, (_, i) => {
          color.times(out.bitmap.bytes[i + 3].to_int().to_double() / 255)
        })
      })
      steps.push(j => j.blur(shadow, x, y))
      steps.push(j => {
        let s = shadow.bitmap
        j.each_pixel(out, (p, i) => {
          let x = i / 4 % w - dx
          let y = i / 4 / w - dy
          if x < 0 || y < 0 || x >= w || y >= h {
            p
          } else {
            Operator::Over.mix(p, s.read(x, y, false))
          }
        })
      })
      steps.push(j => j.release(shadow))
      out
    }
    Spread(input, x, y, wide) => {
      let out = take(j, input)
      steps.push(j => j.spread(out, x, wide, false))
      steps.push(j => j.spread(out, y, wide, true))
      out
    }
  }
  (out, linear)
}

///|
fn Pixel::times(p : Pixel, k : Double) -> Pixel {
  { b: p.b * k, g: p.g * k, r: p.r * k, a: p.a * k, }
}

///|
fn Pixel::plus(p : Pixel, q : Pixel) -> Pixel {
  { b: p.b + q.b, g: p.g + q.g, r: p.r + q.r, a: p.a + q.a, }
}

///|
/// The color with each channel looked up without its alpha.
fn Pixel::mapped(p : Pixel, table : FixedArray[Byte]) -> Pixel {
  if p.a <= 0 {
    return p
  }
  let one = (v : Double) => {
    table[byte(v * 255 / p.a).to_int()].to_int().to_double() * p.a / 255
  }
  { b: one(p.b), g: one(p.g), r: one(p.r), a: p.a, }
}

///|
/// `p` with `q` below it.
fn Operator::mix(op : Operator, p : Pixel, q : Pixel) -> Pixel {
  let a = p.a / 255
  let b = q.a / 255
  match op {
    Over => p.plus(q.times(1 - a))
    In => p.times(b)
    Out => p.times(1 - b)
    Atop => p.times(b).plus(q.times(1 - a))
    Xor => p.times(1 - b).plus(q.times(1 - a))
    Arithmetic(k1, k2, k3, k4) => {
      let one = (u : Double, v : Double, most : Double) => {
        safe(k1 * u * v / 255 + k2 * u + k3 * v + k4 * 255).clamp(
          min=0,
          max=most,
        )
      }
      let a = one(p.a, q.a, 255)
      { b: one(p.b, q.b, a), g: one(p.g, q.g, a), r: one(p.r, q.r, a), a, }
    }
  }
}

///|
/// Replace every pixel. The function also gets the offset of the pixel.
fn SvgJob::each_pixel(
  j : SvgJob,
  c : Canvas,
  f : (Pixel, Int32) -> Pixel,
) -> Unit raise SvgError {
  let b = c.bitmap
  j.rows(0, b.height_px, b.width_px * 2, (top, bottom) => {
    for y in top..<bottom {
      for x in 0..<b.width_px {
        let i = y * b.stride + x * 4
        b.write(i, f(b.read(x, y, false), i))
      }
    }
  })
}

///|
/// Put `f` of `top` and `under` into `under`. That is the end of `top`.
fn SvgJob::combine(
  j : SvgJob,
  top : Canvas,
  under : Canvas,
  f : (Pixel, Pixel) -> Pixel,
) -> Unit {
  let b = top.bitmap
  j.run([
    j => {
      j.each_pixel(under, (q, i) => {
        f(b.read(i / 4 % b.width_px, i / b.stride, false), q)
      })
    },
    j => j.release(top),
  ])
}

///|
fn SvgJob::move_to(
  j : SvgJob,
  from : Canvas,
  to : Canvas,
  dx : Int32,
  dy : Int32,
) -> Unit raise SvgError {
  let b = from.bitmap
  let width = b.width_px - dx.abs()
  if width <= 0 {
    return
  }
  let top = dy.max(0)
  let bottom = b.height_px + dy.min(0)
  j.rows(top, bottom, b.width_px / 4 + 1, (top, bottom) => {
    for y in top..<bottom {
      b.bytes.blit_to(
        to.bitmap.bytes,
        len=width * 4,
        src_offset=(y - dy) * b.stride + (-dx).max(0) * 4,
        dst_offset=y * b.stride + dx.max(0) * 4,
      )
    }
  })
}

///|
/// Blur with these deviations. From 2 pixels on five boxes come close enough to the curve, for a
/// price that does not depend on the size.
fn SvgJob::blur(
  j : SvgJob,
  c : Canvas,
  x : Double,
  y : Double,
) -> Unit raise SvgError {
  if x <= 0 && y <= 0 {
    return
  }
  let other = j.surface(c, c.bitmap.width_px, c.bitmap.height_px)
  let steps : Array[Step] = []
  let (a, b) = (c.bitmap, other.bitmap)
  let mut from = a
  let mut to = b
  for axis in [(x, false), (y, true)] {
    let (sigma, down) = axis
    let passes : Array[Pass] = if sigma <= 0 {
      []
    } else if sigma < 2 {
      [Weights(weights(sigma))]
    } else {
      boxes(sigma).map(r => Mean(r))
    }
    for pass in passes {
      let (src, dst) = (from, to)
      steps.push(j => j.blur_pass(src, dst, pass, down))
      from = dst
      to = src
    }
  }
  if physical_equal(from, b) {
    steps.push(j => {
      j.rows(0, a.height_px, a.width_px / 4 + 1, (top, bottom) => {
        b.bytes.blit_to(
          a.bytes,
          len=(bottom - top) * a.stride,
          src_offset=top * a.stride,
          dst_offset=top * a.stride,
        )
      })
    })
  }
  steps.push(j => j.release(other))
  j.run(steps)
}

///|
priv enum Pass {
  /// The mean of so many pixels on both sides.
  Mean(Int32)
  /// Weights for the middle and one side, in parts of 65536.
  Weights(FixedArray[Int32])
}

///|
fn weights(sigma : Double) -> FixedArray[Int32] {
  let r = (3.0 * sigma).ceil().to_int()
  let w = FixedArray::makei(r + 1, i => {
    let d = i.to_double() / sigma
    @math.exp(-d * d / 2)
  })
  let mut sum = w[0]
  for i in 1..<=r {
    sum += 2 * w[i]
  }
  let parts = w.map(v => (v / sum * 65536).round().to_int())
  let mut rest = 65536
  for i in 1..<=r {
    rest -= 2 * parts[i]
  }
  parts[0] = rest
  parts
}

///|
/// The radii of five boxes with the deviation `sigma` together.
fn boxes(sigma : Double) -> Array[Int32] {
  let n = 5.0
  let v = 12.0 * sigma * sigma
  let w = ((v / n).sqrt() + 1).floor().to_int()
  let w = if w % 2 == 0 { w - 1 } else { w }
  let u = w.to_double()
  let small = ((v - n * u * u - 4.0 * n * u - 3.0 * n) / (-4.0 * u - 4))
    .round()
    .to_int()
  Array::makei(5, i => if i < small { (w - 1) / 2 } else { (w + 1) / 2 })
}

///|
fn SvgJob::blur_pass(
  j : SvgJob,
  from : Bitmap,
  to : Bitmap,
  pass : Pass,
  down : Bool,
) -> Unit raise SvgError {
  let (src, dst) = (from.bytes, to.bytes)
  let stride = from.stride
  let height = from.height_px
  // The bytes from one pixel to the next one along the pass, and how many there are.
  let (gap, count) = if down { (stride, height) } else { (4, from.width_px) }
  match pass {
    Weights(w) =>
      j.rows(0, height, from.width_px * w.length() / 2, (top, bottom) => {
        for i in (top * stride)..<(bottom * stride) {
          let at = if down { i / stride } else { i % stride / 4 }
          let mut sum = src[i].to_int() * w[0]
          for k in 1..<w.length() {
            if at >= k {
              sum += src[i - k * gap].to_int() * w[k]
            }
            if at + k < count {
              sum += src[i + k * gap].to_int() * w[k]
            }
          }
          dst[i] = ((sum + 32768) >> 16).to_byte()
        }
      })
    Mean(r) => {
      let part = 16777216U / (2 * r + 1).reinterpret_as_uint()
      let mean = (sum : Int32) => {
        ((sum.reinterpret_as_uint() * part + 8388608U) >> 24).to_byte()
      }
      if down {
        // One sum for each byte of a row, kept from band to band.
        let sums = FixedArray::make(stride, 0)
        for y in 0..<r.min(height) {
          for i in 0..<stride {
            sums[i] += src[y * stride + i].to_int()
          }
        }
        j.spend(r.min(height) * from.width_px / 2)
        j.rows(0, height, from.width_px / 2 + 1, (top, bottom) => {
          for y in top..<bottom {
            let row = y * stride
            if y + r < height {
              let next = row + r * stride
              for i in 0..<stride {
                sums[i] += src[next + i].to_int()
              }
            }
            for i in 0..<stride {
              dst[row + i] = mean(sums[i])
            }
            if y >= r {
              let last = row - r * stride
              for i in 0..<stride {
                sums[i] -= src[last + i].to_int()
              }
            }
          }
        })
      } else {
        j.rows(0, height, from.width_px / 2 + 1, (top, bottom) => {
          for y in top..<bottom {
            for channel in 0..<4 {
              let row = y * stride + channel
              let mut sum = 0
              for x in 0..<r.min(count) {
                sum += src[row + x * 4].to_int()
              }
              for x in 0..<count {
                if x + r < count {
                  sum += src[row + (x + r) * 4].to_int()
                }
                dst[row + x * 4] = mean(sum)
                if x >= r {
                  sum -= src[row + (x - r) * 4].to_int()
                }
              }
            }
          }
        })
      }
    }
  }
}

///|
/// The largest or smallest value of each channel within a radius, along rows or columns.
fn SvgJob::spread(
  j : SvgJob,
  c : Canvas,
  radius : Double,
  largest : Bool,
  down : Bool,
) -> Unit raise SvgError {
  let b = c.bitmap
  let (count, lines, gap, line) = if down {
    (b.height_px, b.width_px, b.stride, 4)
  } else {
    (b.width_px, b.height_px, 4, b.stride)
  }
  let before = radius.min(count.to_double()).round().to_int()
  if before == 0 {
    return
  }
  let size = 2 * before + 1
  // There is nothing outside of the image.
  let buffer = FixedArray::make(count + 2 * size, b'\x00')
  let mut levels = 1
  while 1 << levels < size {
    levels += 1
  }
  j.rows(0, lines, count * levels, (top, bottom) => {
    for y in top..<bottom {
      for channel in 0..<4 {
        let start = y * line + channel
        buffer.fill(b'\x00')
        for x in 0..<count {
          buffer[size + x] = b.bytes[start + x * gap]
        }
        // Each round doubles how many values an entry stands for.
        let mut have = 1
        while have < size {
          let step = have.min(size - have)
          for i in 0..<(buffer.length() - step) {
            let (u, v) = (buffer[i], buffer[i + step])
            buffer[i] = if (u < v) == largest { v } else { u }
          }
          have += step
        }
        for x in 0..<count {
          b.bytes[start + x * gap] = buffer[size + x - before]
        }
      }
    }
  })
}
