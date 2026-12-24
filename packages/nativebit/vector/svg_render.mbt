///|
fn Svg::url(svg : Svg, s : String) -> Node? {
  if s.strip_prefix("url(") is Some(t) &&
    t.strip_suffix(")") is Some(v) &&
    v.trim(chars=" \"'").strip_prefix("#") is Some(id) {
    svg.ids.get(id.to_owned())
  } else {
    None
  }
}

///|
fn Svg::paint(
  svg : Svg,
  canvas : Canvas,
  text : String,
  current : @nb.Color,
  path : Path,
) -> Paint {
  guard svg.url(text) is Some(node) else { return Solid(color(text, current)) }
  let a = node.attrs.copy()
  let mut children = node.children
  let mut link = href(a)
  for _ in 0..<32 {
    guard link != "" && svg.ids.get(link) is Some(parent) else { break }
    for k, v in parent.attrs {
      if !a.contains(k) {
        a[k] = v
      }
    }
    if children.is_empty() {
      children = parent.children
    }
    link = href(parent.attrs)
  }
  if !canvas.spend(128 * children.length()) {
    return Solid(@nb.Color::transparent())
  }
  let stops : Array[Stop] = []
  let mut last = 0.0
  for child in children {
    if child.tag != "stop" {
      continue
    }
    let style = child.attrs
    last = last.max(unit(num(style, "offset")))
    let c = color(attr(style, "stop-color"), current)
    let alpha = unit(num(style, "stop-opacity", fallback=1))
    stops.push({
      offset: last,
      color: @nb.Color::rgba(
        c.r(),
        c.g(),
        c.b(),
        byte(c.a().to_double() * alpha).to_int(),
      ),
    })
  }
  let spread : Spread = match attr(a, "spreadMethod") {
    "repeat" => Repeat
    "reflect" => Reflect
    _ => Pad
  }
  let user = attr(a, "gradientUnits") == "userSpaceOnUse"
  let v = if user {
    svg.view_box
  } else {
    VectorRect::{ x: 0, y: 0, w: 1, h: 1, }
  }
  let x = (key, k) => value(attr(a, key), k, extent=v.w)
  let y = (key, k) => value(attr(a, key), k, extent=v.h)
  let paint : Paint = if node.tag == "radialGradient" {
    let center = pt(x("cx", v.w / 2), y("cy", v.h / 2))
    let r = ((v.w * v.w + v.h * v.h) / 2).sqrt()
    Radial(
      center,
      value(attr(a, "r"), r / 2, extent=r),
      pt(x("fx", center.x), y("fy", center.y)),
      stops,
      spread,
    )
  } else {
    Linear(
      pt(x("x1", 0), y("y1", 0)),
      pt(x("x2", v.w), y("y2", 0)),
      stops,
      spread,
    )
  }
  let m = parse_matrix(attr(a, "gradientTransform")) catch {
    _ => Affine::identity()
  }
  if user {
    Transformed(paint, m)
  } else {
    let b = path.bounds()
    Transformed(
      paint,
      Affine::translate(b.x, b.y).multiply(Affine::scale(b.w, b.h)).multiply(m),
    )
  }
}

///|
fn stroke_style(a : Map[String, String]) -> StrokeStyle {
  let cap : Cap = match attr(a, "stroke-linecap") {
    "round" => Round
    "square" => Square
    _ => Butt
  }
  let join : Join = match attr(a, "stroke-linejoin") {
    "round" => Round
    "bevel" => Bevel
    _ => Miter
  }
  let dash = numbers(attr(a, "stroke-dasharray")) catch { _ => [] }
  StrokeStyle::new(
    num(a, "stroke-width", fallback=1),
    cap~,
    join~,
    dash~,
    dash_offset=num(a, "stroke-dashoffset"),
    miter_limit=num(a, "stroke-miterlimit", fallback=4),
  )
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
fn Svg::clip(
  svg : Svg,
  n : Node,
  c : Canvas,
  mask : FixedArray[Byte],
  m : Affine,
  inherited : String,
) -> Unit {
  if !c.spend(128) {
    return
  }
  let t = m.multiply(n.matrix)
  let rule = attr(n.attrs, "clip-rule", fallback=inherited)
  if n.path is Some(p) {
    if !c.spend(16 * p.commands.length() + c.bitmap.height_px) {
      return
    }
    c.raster(
      c.flat(p.transform(t)),
      rule_of(rule),
      (_, _) => pixel(@nb.Color::transparent()),
      Some(mask),
    )
  }
  if n.tag == "use" && svg.ids.get(href(n.attrs)) is Some(target) {
    svg.clip(
      target,
      c,
      mask,
      t.multiply(instance_matrix(n.attrs, target)),
      rule,
    )
  }
  for child in n.children {
    svg.clip(child, c, mask, t, rule)
  }
}

///|
fn Svg::draw(
  svg : Svg,
  c : Canvas,
  n : Node,
  parent : Map[String, String],
  current : @nb.Color,
  instance : Bool,
) -> Unit {
  if !c.spend(128 + c.bitmap.height_px) {
    return
  }
  let a = n.attrs
  if attr(a, "display") == "none" || (n.tag == "symbol" && !instance) {
    return
  }
  let style = parent.copy()
  for k, v in a {
    match k {
      "fill"
      | "visibility"
      | "stroke"
      | "fill-rule"
      | "stroke-width"
      | "stroke-linecap"
      | "stroke-linejoin"
      | "stroke-miterlimit"
      | "stroke-dasharray"
      | "stroke-dashoffset"
      | "fill-opacity"
      | "stroke-opacity" => if v != "inherit" { style[k] = v }
      _ => ()
    }
  }
  if n.path is Some(_) && attr(style, "visibility") is ("hidden" | "collapse") {
    return
  }
  let ink = if a.get("color") is Some(v) { color(v, current) } else { current }
  c.save()
  c.transform(n.matrix)
  if n.nested is Some(dst) {
    if dst.w <= 0 || dst.h <= 0 {
      c.restore()
      return
    }
    let box = Path::new()
    box.rect(dst)
    if !c.spend(c.bitmap.width_px * c.bitmap.height_px) {
      c.restore()
      return
    }
    c.clip_path(box)
    c.transform(viewport(n.viewport, dst, attr(a, "preserveAspectRatio")))
  }
  let alpha = c.state.opacity * unit(num(a, "opacity", fallback=1))
  let parent_canvas = c
  // Overlapping children and fill/stroke must share one opacity operation.
  let isolated = alpha < 1 &&
    (n.path is None || a.contains("stroke") || parent.contains("stroke"))
  let mut ox = 0
  let mut oy = 0
  let c = if isolated {
    guard svg.bounds(
        c,
        n,
        c.state.matrix,
        num(style, "stroke-width", fallback=1),
        num(style, "stroke-miterlimit", fallback=4),
      )
      is Some(d) else {
      c.restore()
      return
    }
    ox = d.x.floor().to_int().max(0)
    oy = d.y.floor().to_int().max(0)
    let w = (d.x + d.w).ceil().to_int().min(c.bitmap.width_px) - ox
    let h = (d.y + d.h).ceil().to_int().min(c.bitmap.height_px) - oy
    if w <= 0 || h <= 0 || !c.spend(w * h) {
      c.restore()
      return
    }
    let matrix = Affine::translate(-ox.to_double(), -oy.to_double()).multiply(
      c.state.matrix,
    )
    Canvas::{
      ..c,
      bitmap: try! Bitmap::new(w, h),
      lo: FixedArray::make(h, w),
      hi: FixedArray::make(h, 0),
      dirty: None,
      masks: [],
      stack: [],
      state: { matrix, opacity: 1, clip: None, },
    }
  } else {
    c
  }
  let alpha = if isolated { 1.0 } else { alpha }
  c.set_opacity(alpha)
  if svg.url(attr(a, "clip-path")) is Some(node) {
    let size = c.bitmap.width_px * c.bitmap.height_px
    if !c.spend(size) {
      parent_canvas.restore()
      return
    }
    let mask = c.take_mask()
    let t = if attr(node.attrs, "clipPathUnits") == "objectBoundingBox" {
      let box = if n.path is Some(p) {
        p.bounds()
      } else {
        svg
        .bounds(c, n, Affine::identity(), 0, 0, geometry_only=true)
        .unwrap_or(svg.view_box)
      }
      Affine::translate(box.x, box.y).multiply(Affine::scale(box.w, box.h))
    } else {
      Affine::identity()
    }
    svg.clip(node, c, mask, t, "nonzero")
    c.state = { ..c.state, clip: Some(mask), }
  }
  if n.path is Some(path) {
    let fill = attr(style, "fill", fallback="black")
    if fill != "none" {
      c.set_opacity(alpha * num(style, "fill-opacity", fallback=1))
      c.fill(
        path,
        svg.paint(c, fill, ink, path),
        rule=rule_of(attr(style, "fill-rule")),
      )
    }
    let stroke = attr(style, "stroke", fallback="none")
    if stroke != "none" {
      c.set_opacity(alpha * num(style, "stroke-opacity", fallback=1))
      c.stroke_svg(path, svg.paint(c, stroke, ink, path), style)
    }
  } else if n.tag == "use" {
    if svg.ids.get(href(a)) is Some(target) {
      c.transform(instance_matrix(a, target))
      svg.draw(c, target, style, ink, true)
    }
  } else if n.tag == "g" || n.tag == "svg" || n.tag == "symbol" {
    for child in n.children {
      svg.draw(c, child, style, ink, false)
    }
  }
  if isolated {
    if c.dirty is Some(d) {
      let dst = parent_canvas.bitmap
      let opacity = parent_canvas.state.opacity *
        unit(num(a, "opacity", fallback=1))
      for y in d.y.to_int()..<(d.y + d.h).to_int() {
        for x in d.x.to_int()..<(d.x + d.w).to_int() {
          let i = (y + oy) * dst.width_px + x + ox
          let k = match parent_canvas.state.clip {
            None => opacity
            Some(mask) => opacity * mask[i].to_int().to_double() / 255
          }
          if c.bitmap.bytes[(y * c.bitmap.width_px + x) * 4 + 3] != 0 && k > 0 {
            dst.blend(i * 4, c.bitmap.read(x, y, false), k)
          }
        }
      }
      if opacity > 0 {
        parent_canvas.mark(
          ox + d.x.to_int(),
          oy + d.y.to_int(),
          ox + (d.x + d.w).to_int(),
          oy + (d.y + d.h).to_int(),
        )
      }
    }
  }
  parent_canvas.restore()
}

///|
pub fn Svg::render(
  svg : Svg,
  c : Canvas,
  dst : VectorRect,
  current_color : @nb.Color,
) -> Bool {
  if dst.w <= 0 || dst.h <= 0 || svg.view_box.w <= 0 || svg.view_box.h <= 0 {
    return true
  }
  let work : Work = { left: 24000000, }
  let original = c
  let c = { ..c, work: Some(work), }
  c.save()
  let aspect = attr(svg.root.attrs, "preserveAspectRatio")
  if aspect.contains("slice") {
    let p = Path::new()
    p.rect(dst)
    c.clip_path(p)
  }
  c.transform(viewport(svg.view_box, dst, aspect))
  svg.draw(c, svg.root, Map([]), current_color, false)
  c.restore()
  original.dirty = c.dirty
  work.left >= 0
}

///|
fn color(s : String, current : @nb.Color) -> @nb.Color {
  if s.trim().to_lower() == "currentcolor" {
    current
  } else {
    @nb.parse_color(s).unwrap_or(@nb.Color::rgb(0, 0, 0))
  }
}
