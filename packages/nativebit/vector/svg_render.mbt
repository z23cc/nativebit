///|
fn Svg::url(svg : Svg, s : String) -> Node? {
  if s.strip_prefix("url(#") is Some(t) && t.strip_suffix(")") is Some(id) {
    svg.ids.get(id.to_owned())
  } else {
    None
  }
}

///|
fn Svg::paint(
  svg : Svg,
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
  let v = if user { svg.view_box } else { Rect::{ x: 0, y: 0, w: 1, h: 1, } }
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
fn Svg::clip(svg : Svg, n : Node, p : Path, m : Affine) -> Unit {
  let t = m.multiply(n.matrix)
  if n.path is Some(q) {
    p.commands.append(q.transform(t).commands)
  }
  if n.tag == "use" && svg.ids.get(href(n.attrs)) is Some(target) {
    svg.clip(
      target,
      p,
      t.multiply(Affine::translate(num(n.attrs, "x"), num(n.attrs, "y"))),
    )
  }
  for child in n.children {
    svg.clip(child, p, t)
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
  let a = n.attrs
  if attr(a, "display") == "none" || (n.tag == "symbol" && !instance) {
    return
  }
  let style = parent.copy()
  for k, v in a {
    match k {
      "fill"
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
  let ink = if a.get("color") is Some(v) { color(v, current) } else { current }
  c.save()
  c.transform(n.matrix)
  let alpha = c.state.opacity * unit(num(a, "opacity", fallback=1))
  let parent_canvas = c
  // Overlapping children and fill/stroke must share one opacity operation.
  let isolated = alpha < 1 &&
    (n.path is None || a.contains("stroke") || parent.contains("stroke"))
  let c = if isolated {
    let bitmap = match c.layers.pop() {
      Some(b) => {
        b.bytes.fill(0)
        b
      }
      None => Bitmap::new(c.bitmap.width_px, c.bitmap.height_px)
    }
    Canvas::{
      ..c,
      bitmap,
      dirty: None,
      stack: [],
      state: { matrix: c.state.matrix, opacity: 1, clip: None, },
    }
  } else {
    c
  }
  let alpha = if isolated { 1.0 } else { alpha }
  c.set_opacity(alpha)
  if svg.url(attr(a, "clip-path")) is Some(node) {
    let q = Path::new()
    svg.clip(node, q, Affine::identity())
    c.clip_path(q, rule=rule_of(attr(node.attrs, "clip-rule")))
  }
  if n.path is Some(path) {
    let fill = attr(style, "fill", fallback="black")
    if fill != "none" {
      c.set_opacity(alpha * num(style, "fill-opacity", fallback=1))
      c.fill(
        path,
        svg.paint(fill, ink, path),
        rule=rule_of(attr(style, "fill-rule")),
      )
    }
    let stroke = attr(style, "stroke", fallback="none")
    if stroke != "none" {
      c.set_opacity(alpha * num(style, "stroke-opacity", fallback=1))
      c.stroke(path, svg.paint(stroke, ink, path), stroke_style(style))
    }
  } else if n.tag == "use" {
    if svg.ids.get(href(a)) is Some(target) {
      c.transform(Affine::translate(num(a, "x"), num(a, "y")))
      if target.tag == "symbol" &&
        (box_of(target.attrs) catch { _ => None }) is Some(v) {
        let d : Rect = {
          x: 0,
          y: 0,
          w: num(a, "width", fallback=v.w),
          h: num(a, "height", fallback=v.h),
        }
        c.transform(viewport(v, d, attr(target.attrs, "preserveAspectRatio")))
      }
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
          let i = y * dst.width_px + x
          let k = match parent_canvas.state.clip {
            None => opacity
            Some(mask) => opacity * mask[i].to_int().to_double() / 255
          }
          if c.bitmap.bytes[i * 4 + 3] != 0 && k > 0 {
            dst.blend(i * 4, c.bitmap.read(x, y, false), k)
          }
        }
      }
      if opacity > 0 {
        parent_canvas.mark(
          d.x.to_int(),
          d.y.to_int(),
          (d.x + d.w).to_int(),
          (d.y + d.h).to_int(),
        )
      }
    }
    parent_canvas.layers.push(c.bitmap)
    if c.state.clip is Some(k) {
      c.masks.push(k)
    }
  }
  parent_canvas.restore()
}

///|
pub fn Svg::render(
  svg : Svg,
  c : Canvas,
  dst : Rect,
  current_color : @nb.Color,
) -> Unit {
  if dst.w <= 0 || dst.h <= 0 || svg.view_box.w <= 0 || svg.view_box.h <= 0 {
    return
  }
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
}
