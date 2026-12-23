///|
priv struct Node {
  tag : String
  viewport : VectorRect
  nested : VectorRect?
  attrs : Map[String, String]
  children : Array[Node]
  matrix : Affine
  path : Path?
  pos : Int32
}

///|
pub struct Svg {
  width : Double
  height : Double
  view_box : VectorRect
  unsupported : Array[String]
  priv root : Node
  priv ids : Map[String, Node]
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
fn value(s : String, default_value : Double, extent~ : Double = 1) -> Double {
  let t = scan(s)
  let v = t.num() catch { _ => return default_value }
  if t.take(37) {
    v * extent / 100
  } else {
    v
  }
}

///|
fn num(a : Map[String, String], key : String, fallback~ : Double = 0) -> Double {
  value(attr(a, key), fallback)
}

///|
fn shape(
  tag : String,
  a : Map[String, String],
  pos : Int32,
) -> Path? raise SvgError {
  let p = Path::new()
  match tag {
    "path" => return Some(path_data(scan(attr(a, "d"), base=pos)))
    "rect" => {
      let r : VectorRect = {
        x: num(a, "x"),
        y: num(a, "y"),
        w: num(a, "width"),
        h: num(a, "height"),
      }
      let rx = num(a, "rx", fallback=num(a, "ry")).min(r.w / 2)
      let ry = num(a, "ry", fallback=num(a, "rx")).min(r.h / 2)
      if r.w <= 0 || r.h <= 0 {
        return None
      }
      if rx > 0 && ry > 0 {
        let q = Path::new()
        q.round_rect({ x: 0, y: 0, w: r.w / rx, h: r.h / ry, }, 1, 1, 1, 1)
        return Some(
          q.transform(
            Affine::translate(r.x, r.y).multiply(Affine::scale(rx, ry)),
          ),
        )
      } else {
        p.rect(r)
      }
    }
    "circle" => p.circle(num(a, "cx"), num(a, "cy"), num(a, "r"))
    "ellipse" =>
      p.ellipse(num(a, "cx"), num(a, "cy"), num(a, "rx"), num(a, "ry"))
    "line" => {
      p.move_to(num(a, "x1"), num(a, "y1"))
      p.line_to(num(a, "x2"), num(a, "y2"))
    }
    "polyline" | "polygon" => {
      let t = scan(attr(a, "points"), base=pos)
      t.space()
      while t.peek() >= 0 {
        let x = t.num()
        let y = t.num()
        if p.commands.is_empty() {
          p.move_to(x, y)
        } else {
          p.line_to(x, y)
        }
        t.space()
      }
      if tag == "polygon" {
        p.close()
      }
    }
    _ => return None
  }
  Some(p)
}

///|
fn Scanner::until(t : Scanner, end : String) -> Unit raise SvgError {
  guard t.s[t.i:].find(end[:]) is Some(k) else { raise Invalid(t.i) }
  t.i += k + end.length()
}

///|
fn box_of(a : Map[String, String]) -> VectorRect? raise SvgError {
  guard a.get("viewBox") is Some(s) else { return None }
  guard numbers(s) is [x, y, w, h] && w > 0 && h > 0 else { raise Invalid(0) }
  Some({ x, y, w, h, })
}

///|
pub fn parse_svg(s : String) -> Svg raise SvgError {
  if s.length() > 4194304 {
    raise Limit(0)
  }
  let t = scan(s)
  ignore(t.take(65279))
  let ids : Map[String, Node] = Map([])
  let stack : Array[Node] = []
  let unsupported : Array[String] = []
  let mut root : Node? = None
  let mut count = 0
  while t.peek() >= 0 {
    t.space()
    if t.peek() < 0 {
      break
    }
    if !t.take(60) {
      if stack.is_empty() {
        raise Invalid(t.i)
      }
      t.i += 1
      continue
    }
    if t.take(63) {
      t.until("?>")
      continue
    }
    if t.take(33) {
      if t.take(45) && t.take(45) {
        t.until("-->")
      } else {
        let mut depth = 0
        while true {
          let k = t.peek()
          if k < 0 {
            raise Invalid(t.i)
          }
          t.i += 1
          if k == 34 || k == 39 {
            while !t.take(k) {
              if t.peek() < 0 {
                raise Invalid(t.i)
              }
              t.i += 1
            }
          } else if k == 91 {
            depth += 1
          } else if k == 93 {
            depth -= 1
          } else if k == 62 && depth == 0 {
            break
          }
        }
      }
      continue
    }
    if t.take(47) {
      let tag = t.name()
      t.space()
      guard stack.pop() is Some(n) && n.tag == tag && t.take(62) else {
        raise Invalid(t.i)
      }
      continue
    }
    count += 1
    if stack.length() >= 64 || count > 32768 {
      raise Limit(t.i)
    }
    let pos = t.i
    let tag = t.name()
    let a : Map[String, String] = Map([])
    let mut base = pos
    t.space()
    while t.peek() != 47 && t.peek() != 62 {
      let key = t.name()
      t.space()
      if !t.take(61) {
        raise Invalid(t.i)
      }
      t.space()
      let q = t.peek()
      if q != 34 && q != 39 {
        raise Invalid(t.i)
      }
      t.i += 1
      let start = t.i
      if key == "d" || key == "points" {
        base = start
      }
      while t.peek() >= 0 && t.peek() != q {
        t.i += 1
      }
      if t.peek() < 0 || a.contains(key) {
        raise Invalid(t.i)
      }
      a[key] = t.slice(start)
      t.i += 1
      if t.peek() > 32 && t.peek() != 47 && t.peek() != 62 {
        raise Invalid(t.i)
      }
      t.space()
    }
    let empty = t.take(47)
    if !t.take(62) {
      raise Invalid(t.i)
    }
    for item in attr(a, "style").split(";") {
      if item.split_once(":") is Some((key, v)) {
        a[key.trim().to_owned()] = v.trim().to_owned()
      }
    }
    for prop in ["filter", "mask", "mix-blend-mode"] {
      if a.contains(prop) && !unsupported.contains(prop) {
        unsupported.push(prop)
      }
    }
    let parent = if stack.last() is Some(n) {
      n.viewport
    } else {
      VectorRect::{ x: 0, y: 0, w: 300, h: 150, }
    }
    if tag is ("svg" | "rect" | "ellipse" | "circle" | "line" | "use") {
      for
        key in [
          "x", "y", "cx", "cy", "rx", "ry", "x1", "x2", "y1", "y2", "r", "width",
          "height",
        ] {
        if a.get(key) is Some(v) && v.strip_suffix("%") is Some(_) {
          let extent = match key {
            "r" => ((parent.w * parent.w + parent.h * parent.h) / 2).sqrt()
            "y" | "cy" | "ry" | "y1" | "y2" | "height" => parent.h
            _ => parent.w
          }
          a[key] = value(v, 0, extent~).to_string()
        }
      }
    }
    let nested = if tag == "svg" && !stack.is_empty() {
      Some(VectorRect::{
        x: num(a, "x"),
        y: num(a, "y"),
        w: num(a, "width", fallback=parent.w),
        h: num(a, "height", fallback=parent.h),
      })
    } else {
      None
    }
    let viewport = if tag == "svg" || tag == "symbol" {
      box_of(a).unwrap_or({
        x: 0,
        y: 0,
        w: num(a, "width", fallback=parent.w),
        h: num(a, "height", fallback=parent.h),
      })
    } else if tag == "clipPath" &&
      attr(a, "clipPathUnits") == "objectBoundingBox" {
      VectorRect::{ x: 0, y: 0, w: 1, h: 1, }
    } else {
      parent
    }
    let path = shape(tag, a, base)
    if path is None {
      match tag {
        "svg"
        | "g"
        | "defs"
        | "symbol"
        | "use"
        | "clipPath"
        | "linearGradient"
        | "radialGradient"
        | "stop"
        | "rect" => ()
        _ => if !unsupported.contains(tag) { unsupported.push(tag) }
      }
    }
    if tag == "symbol" || tag == "svg" {
      ignore(box_of(a))
    }
    let node : Node = {
      tag,
      viewport,
      nested,
      attrs: a,
      children: [],
      matrix: parse_matrix(attr(a, "transform")),
      path,
      pos,
    }
    if a.get("id") is Some(id) {
      ids[id] = node
    }
    if stack.last() is Some(parent) {
      parent.children.push(node)
    } else if root is None && tag == "svg" {
      root = Some(node)
    } else {
      raise Invalid(pos)
    }
    if !empty {
      stack.push(node)
    }
  }
  guard root is Some(node) && stack.is_empty() else { raise Invalid(t.i) }
  let a = node.attrs
  let vb = box_of(a)
  let fallback = vb.unwrap_or({ x: 0, y: 0, w: 300, h: 150, })
  let width = value(attr(a, "width"), fallback.w, extent=fallback.w)
  let height = value(attr(a, "height"), fallback.h, extent=fallback.h)
  let view_box = vb.unwrap_or({ x: 0, y: 0, w: width, h: height, })
  let svg : Svg = { width, height, view_box, unsupported, root: node, ids, }
  let budget = [65536, 262144]
  svg.validate(node, 0, budget)
  svg
}

///|
fn href(a : Map[String, String]) -> String {
  let link = attr(a, "href", fallback=attr(a, "xlink:href"))
  if link.strip_prefix("#") is Some(id) {
    id.to_owned()
  } else {
    ""
  }
}

///|
fn Svg::validate(
  svg : Svg,
  node : Node,
  depth : Int32,
  budget : Array[Int32],
) -> Unit raise SvgError {
  budget[0] -= 1
  if node.path is Some(p) {
    budget[1] -= p.commands.length()
  }
  if depth > 64 || budget[0] < 0 || budget[1] < 0 {
    raise Limit(node.pos)
  }
  if node.tag is ("use" | "linearGradient" | "radialGradient") &&
    svg.ids.get(href(node.attrs)) is Some(target) {
    svg.validate(target, depth + 1, budget)
  }
  for key in ["clip-path", "fill", "stroke"] {
    if svg.url(attr(node.attrs, key)) is Some(link) {
      svg.validate(link, depth + 1, budget)
    }
  }
  for child in node.children {
    svg.validate(child, depth + 1, budget)
  }
}

///|
fn viewport(v : VectorRect, d : VectorRect, aspect : String) -> Affine {
  let x = d.w / v.w
  let y = d.h / v.h
  let k = if aspect.contains("slice") { x.max(y) } else { x.min(y) }
  let sx = if aspect == "none" { x } else { k }
  let sy = if aspect == "none" { y } else { k }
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
