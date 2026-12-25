///|
/// The room between the text of a node and its border, on both sides together.
let pad_x : Double = 28

///|
let pad_y : Double = 18

///|
/// How large a node is around a text of this size.
fn Shape::around(self : Shape, w : Double, h : Double) -> (Double, Double) {
  let (wide, high) = (w + pad_x, h + pad_y)
  match self {
    Circle => {
      let d = (w * w + h * h).sqrt() + 18
      (d, d)
    }
    // Its text takes two thirds of its width and a third of its height.
    Diamond => ((w + 16) * 1.5, h * 3)
    Symbol(_, x, y, _) => (wide.max(x), high + y)
    Outline("tri" | "flip") => (wide * 2, high * 2)
    Outline("das") => (wide + 34, high + 12)
    Outline("double") => Circle.around(w + 10, h + 10)
    Outline("docs" | "stack") => (wide + 12, high + 18)
    Outline(_) => (wide + 14, high + 14)
    Cylinder => (wide, high + 8)
    Subroutine => (wide + 12, high)
    Rect | Round => (wide, high)
    // The same without a text, and for a bar that lies across a flow that goes down.
    Mark("choice") => (28, 28)
    Mark("fork" | "join") => (70, 6)
    Mark(_) => (14, 14)
    Stadium | Hexagon | Slanted(_, _, _, _) | Flag => (wide + high / 3, high)
  }
}

///|
/// The corners of a shape that is not a box.
fn Shape::corners(self : Shape, b : Box) -> Array[(Double, Double)] {
  let { x, y, w, h, } = b
  // How far they stand in follows the height, but not that of many lines.
  let s = h.min(72)
  let six = k => {
    [
      (x + k, y),
      (x + w - k, y),
      (x + w, y + h / 2),
      (x + w - k, y + h),
      (x + k, y + h),
      (x, y + h / 2),
    ]
  }
  match self {
    Diamond | Mark("choice") => six(w / 2)
    Hexagon => six(s / 3)
    Slanted(a, b, c, d) =>
      [
        (x + a * s, y),
        (x + w - b * s, y),
        (x + w - c * s, y + h),
        (x + d * s, y + h),
      ]
    Flag =>
      [(x, y), (x + w, y), (x + w, y + h), (x, y + h), (x + s / 4, y + h / 2)]
    _ => []
  }
}

///|
/// Draws what a box with a border does not: the shapes with other corners, and lines within a node.
fn Shape::draw(
  self : Shape,
  b : Box,
  p : @widgets.Palette,
  out : Array[@engine.Stroke],
) -> Unit {
  match self {
    Outline(name) => return outline(name, b, p.text_muted, out)
    Symbol(name, w, h, top) =>
      return symbol(
        name,
        Box::{
          x: b.x + (b.w - w) / 2,
          y: if top {
            b.y + b.h - h
          } else {
            b.y
          },
          w,
          h,
        },
        p.text_muted,
        out,
      )
    _ => ()
  }
  let color = p.text_muted
  let line = (a : (Double, Double), b : (Double, Double)) => {
    out.push(
      @engine.Stroke::line(a.0, a.1, b.0, b.1, width=1, color~).round_ends(),
    )
  }
  let corners = self.corners(b)
  if self is (Diamond | Hexagon | Mark("choice")) {
    // Filled with two triangles, and what is between them.
    let y = corners[2].1
    let (left, right) = (corners[0].0, corners[1].0)
    let fill = (from, to) => {
      @engine.Stroke::line(from, y, to, y, width=b.h, color=p.bg_input)
    }
    out.push(fill(left, right))
    out.push(fill(left, b.x).tapered(0))
    out.push(fill(right, b.x + b.w).tapered(0))
  }
  for i, corner in corners {
    line(corner, corners[(i + 1) % corners.length()])
  }
  match self {
    Subroutine =>
      for x in [b.x + 6, b.x + b.w - 6] {
        line((x, b.y), (x, b.y + b.h))
      }
    Cylinder => {
      let (x, y) = (b.x + b.w, b.y + 6)
      let low = y + 7
      out.push(
        @engine.Stroke::curve(
          b.x,
          y,
          b.x + 8,
          low,
          x - 8,
          low,
          x,
          y,
          width=1,
          color~,
        ),
      )
    }
    Mark("end") => {
      let (x, y) = (b.x + b.w / 2, b.y + b.h / 2)
      out.push(@engine.Stroke::line(x, y, x, y, width=7, color~).round_ends())
    }
    _ => ()
  }
}

///|
fn Shape::paint(
  self : Shape,
  p : @widgets.Palette,
  b : Box,
) -> @engine.PaintStyle {
  let radius = match self {
    Rect | Subroutine | Outline("lined" | "pane" | "div" | "tag") => 4.0
    Round | Cylinder => 10.0
    Stadium | Circle | Outline("double") | Mark("start" | "end") => b.h / 2
    Mark("fork" | "join") => 2.0
    _ => return @engine.PaintStyle::default()
  }
  {
    ..@engine.PaintStyle::default(),
    bg: if self is Mark("start" | "fork" | "join") {
      p.text_muted
    } else {
      p.bg_input
    },
    border_color: p.text_muted,
    radius: @nb.Corners::all(Float::from_double(radius)),
  }
}

///|
fn Curve::stroke(
  self : Curve,
  width : Double,
  color : @nb.Color,
) -> @engine.Stroke {
  let { a, b, c, d, } = self
  @engine.Stroke::curve(a.0, a.1, b.0, b.1, c.0, c.1, d.0, d.1, width~, color~)
}

///|
/// Takes so much away from the end of a path. The answer is where it ended.
fn cut(path : Array[Curve], by : Double) -> (Double, Double) {
  let end = path[path.length() - 1].d
  let mut left = by
  while path.pop() is Some(curve) {
    let length = curve.stroke(1, @nb.Color::transparent()).length()
    if length > left {
      let t = 1.0 - left / length
      let mix = (a : (Double, Double), b : (Double, Double)) => {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t)
      }
      let { a, b, c, d, } = curve
      let (ab, bc, cd) = (mix(a, b), mix(b, c), mix(c, d))
      let (abc, bcd) = (mix(ab, bc), mix(bc, cd))
      path.push({ a, b: ab, c: abc, d: mix(abc, bcd), })
      break
    }
    left -= length
  }
  end
}

///|
/// Draws the mark at the end of a path, and shortens the path to it.
fn Tip::draw(
  self : Tip,
  path : Array[Curve],
  color : @nb.Color,
  out : Array[@engine.Stroke],
) -> Unit {
  guard !path.is_empty() else { return }
  let by : Double = match self {
    Relation(_) => 12
    Plain => return
    Arrow => 9
    Open => 8
    Dot => 3.5
    Cross => 5
  }
  let first = path[0].a
  let end = cut(path, by)
  let base = path.last().map_or(first, curve => curve.d)
  let line = (a : (Double, Double), b : (Double, Double), width) => {
    @engine.Stroke::line(a.0, a.1, b.0, b.1, width~, color~)
  }
  match self {
    Relation(mark) => record_tip(mark, base, end, color, out)
    Arrow => out.push(line(base, end, 8).tapered(0))
    Dot => out.push(line(base, base, 7).round_ends())
    // Only level lines have it.
    Open => {
      let (dx, dy) = (end.0 - base.0, end.1 - base.1)
      let norm = (dx * dx + dy * dy).sqrt().max(0.01)
      let (px, py) = (-dy / norm * 5, dx / norm * 5)
      out.push(line(base, end, 1.2))
      out.push(line((base.0 + px, base.1 + py), end, 1.2))
      out.push(line((base.0 - px, base.1 - py), end, 1.2))
    }
    _ => {
      let (x, y) = base
      out.push(line((x - 4, y - 4), (x + 4, y + 4), 1.5))
      out.push(line((x - 4, y + 4), (x + 4, y - 4), 1.5))
    }
  }
}

///|
fn Edge::draw(
  self : Edge,
  path : Array[Curve],
  color : @nb.Color,
  out : Array[@engine.Stroke],
  ink~ : Ink = theme,
) -> Unit {
  let color = ink.stroke.unwrap_or(color)
  let path = path.copy()
  self.end.draw(path, color, out)
  turn(path)
  self.start.draw(path, color, out)
  turn(path)
  let line = path.map(curve => {
    curve.stroke(if self.pen is Thick { 2.5 } else { 1.2 }, color)
  })
  out.append(
    if ink.dash is Some((dash, gap)) {
      @engine.dash_route(line, dash, gap)
    } else if self.pen is Dotted {
      @engine.dash_route(line, 3, 3)
    } else {
      line
    },
  )
}

///|
fn Edge::way(self : Edge) -> LinkWay {
  match (self.start, self.end) {
    (Plain, Plain) => Plain
    (Plain, _) | (_, Plain) => To
    _ => Both
  }
}

///|
/// Every node with how deep it lies, from the bottom. A subgraph is named before or after what is in
/// it, and lies below that.
fn Graph::layers(self : Graph) -> Array[(Int32, Int32)] {
  let layers = self.nodes.mapi((i, node) => {
    let mut depth = if node.group { 0 } else { max_depth + 1 }
    let mut at = node.parent
    while node.group && at >= 0 {
      depth += 1
      at = self.nodes[at].parent
    }
    (depth, i)
  })
  layers.sort()
  layers
}

///|
fn Graph::diagram(
  self : Graph,
  say : (Said) -> String,
  states~ : Bool = false,
  kind~ : String = "",
) -> Diagram {
  let { nodes, edges, notes, .. } = self
  let names = nodes.mapi((i, node) => {
    if node.shape is Mark(word) {
      say(Mark(word))
    } else if kind == "c4" &&
      i < self.c4_names.length() &&
      self.c4_names[i].0 != "" {
      self.c4_names[i].0
    } else {
      node.label
    }
  })
  let shown = edges.filter(e => !(e.pen is Hidden))
  let said : Array[Array[NodeLink]] = nodes.map(_ => [])
  for edge in shown {
    let { from, to, label, start, end, .. } = edge
    if kind is ("er" | "class") {
      let tip = fn(t : Tip) { if t is Relation(mark) { mark } else { "" } }
      let line = if edge.pen is Dotted { ".." } else { "--" }
      let relation = [tip(start), line, tip(end), label]
        .filter(t => t != "")
        .join(" ")
      said[from].push({ node: names[to], label: relation, way: Plain, })
      continue
    }
    if kind == "req" {
      said[from].push({ node: names[to], label, way: To, })
      continue
    }
    let spoken_label = if kind == "c4" { c4_one_line(label) } else { label }
    let way = edge.way()
    let add = (at : Int32, other : Int32) => {
      said[at].push({ node: names[other], label: spoken_label, way, })
    }
    if !(way is To && end is Plain) {
      add(from, to)
    }
    if !(way is To && start is Plain) && (way is To || from != to) {
      add(to, from)
    }
  }
  let texts : Array[Label] = nodes.mapi((i, node) => {
    let name = if kind == "c4" &&
      i < self.c4_names.length() &&
      self.c4_names[i].1 != "" {
      self.c4_names[i].1
    } else {
      self.tables.get(i).map_or(names[i], t => t.describe(names[i]))
    }
    let said = say(Node(name, said[i]))
    if node.group {
      {
        text: node.label,
        size: 12.0,
        muted: true,
        width: 320,
        said,
        within: -1,
      }
    } else {
      {
        text: node.label,
        size: 13.0,
        muted: false,
        width: label_width,
        said,
        within: -1,
      }
    }
  })
  // Which text each link has.
  let named = edges.map(e => {
    guard e.label != "" else { return -1 }
    texts.push({
      text: e.label,
      size: 12.0,
      muted: true,
      width: label_width,
      said: "",
      within: -1,
    })
    texts.length() - 1
  })
  let first_note = texts.length()
  for note in notes {
    let (i, _, text) = note
    let said = say(Note([names[i]], text))
    let width = label_width
    texts.push({ ..chart_label(text, size=12.0, width~), said, })
  }
  let layers = self.layers()
  let styles = self.styles
  let pens = styles.resolve(self.index, layers, named)
  for i, node in nodes {
    if node.shape.open_label() && styles.labels.get(i) is Some(ink) {
      styles.labels[i] = { ..ink, fill: None, color: None, }
    }
  }
  let grids = self.cells(texts)
  let title_at = if self.title != "" {
    texts.push(chart_title(self.title))
    texts.length() - 1
  } else {
    -1
  }
  let place = (sizes : Array[(Double, Double)]) => {
    let items : Array[Item] = nodes.mapi((i, node) => {
      let { parent, group, flow, shape, .. } = node
      let (w, h) = sizes[i]
      let (width, height) = if group {
        (w + 24, if node.label == "" { 0.0 } else { h })
      } else {
        shape.around(w, h)
      }
      let tip = shape is (Diamond | Circle | Mark("start" | "end" | "choice"))
      let pointed = (tip, tip || shape is (Stadium | Hexagon | Flag))
      let waist = match shape {
        Diamond | Mark("choice") => 0.5
        Circle => 0.87
        _ => 1.0
      }
      let bar = shape is Mark("fork" | "join")
      { parent, group, width, height, flow, pointed, waist, bar, }
    })
    for pair in grids {
      let (i, grid) = pair
      let (width, height) = grid.measure(sizes, sizes[i])
      items[i] = { ..items[i], width, height, }
    }
    let links : Array[Link] = edges.mapi((i, e) => {
      let (width, height) = if named[i] < 0 {
        (0.0, 0.0)
      } else {
        // The line stops short of its label.
        (sizes[named[i]].0 + 12, sizes[named[i]].1 + 4)
      }
      { from: e.from, to: e.to, side: 0, width, height, }
    })
    for k, note in notes {
      let (i, left, _) = note
      let (w, h) = sizes[first_note + k]
      let side = if left { -1 } else { 1 }
      links.push({ from: i, to: i, side, width: w + 16, height: h + 10, })
    }
    let { width: raw_w, height: raw_h, boxes, routes, } = lay_out(
      items,
      links,
      flow=self.flow,
    )
    let (width, height) = if title_at >= 0 {
      let (tw, th) = sizes[title_at]
      let w = raw_w.max(tw + 8.0)
      let dy = th + 12.0
      let dx = (w - raw_w) / 2.0
      for i, b in boxes {
        boxes[i] = { ..b, x: b.x + dx, y: b.y + dy, }
      }
      for i, r in routes {
        let (lx, ly) = r.label
        routes[i] = {
          label: (lx + dx, ly + dy),
          curves: r.curves.map(c => {
            a: (c.a.0 + dx, c.a.1 + dy),
            b: (c.b.0 + dx, c.b.1 + dy),
            c: (c.c.0 + dx, c.c.1 + dy),
            d: (c.d.0 + dx, c.d.1 + dy),
          }),
        }
      }
      (w, raw_h + dy)
    } else {
      (raw_w, raw_h)
    }
    let middles = boxes.mapi((i, b) => {
      let y = if nodes[i].group {
        b.y + title_top + sizes[i].1 / 2
      } else if nodes[i].shape is Cylinder {
        b.y + b.h / 2 + 4
      } else {
        b.y + b.h / 2
      }
      let x = b.x + b.w / 2
      match nodes[i].shape {
        Symbol(_, _, h, top) => (x, if top { y - h / 2 } else { y + h / 2 })
        Outline("tri") => (x, y + b.h / 4)
        Outline("flip") => (x, y - b.h / 4)
        Outline("stack" | "docs") => (x - 5, y + 3)
        Outline("div" | "pane" | "disk" | "slope") => (x, y + 6)
        _ => (x, y)
      }
    })
    for i, route in routes {
      if i >= edges.length() || named[i] >= 0 {
        middles.push(route.label)
      }
    }
    let rules = []
    for pair in grids {
      let (i, grid) = pair
      let b = boxes[i]
      middles[i] = (b.x + b.w / 2, b.y + 7 + sizes[i].1 / 2)
      grid.place(b, sizes, middles, rules)
    }
    if title_at >= 0 {
      middles.push((width / 2.0, 2.0 + sizes[title_at].1 / 2.0))
    }
    let strokes = (p : @widgets.Palette) => {
      let out = rules.map(c => c.stroke(1, p.border))
      for i, node in nodes {
        let ink = styles.labels.get(i).unwrap_or(theme)
        ink.draw(node, boxes[i], p, out)
      }
      for i, edge in edges {
        if !(edge.pen is Hidden) {
          if named[i] >= 0 && pens[i].fill is Some(color) {
            let (x, y) = routes[i].label
            let (w, h) = sizes[named[i]]
            out.push(
              @engine.Stroke::line(
                x - w / 2 - 4,
                y,
                x + w / 2 + 4,
                y,
                width=h + 2,
                color~,
              ),
            )
          }
          edge.draw(routes[i].curves, p.text_muted, out, ink=pens[i])
        }
      }
      for route in routes[edges.length():] {
        let line = route.curves.map(curve => curve.stroke(1, p.text_muted))
        out.append(@engine.dash_route(line, 3, 3))
      }
      out
    }
    let boxes = layers.map(layer => boxes[layer.1])
    for i, route in routes[edges.length():] {
      let { width: w, height: h, .. } = links[edges.length() + i]
      let (x, y) = route.label
      boxes.push({ x: x - w / 2, y: y - h / 2, w, h, })
    }
    Placed::{ width, height, boxes, middles, strokes, behind: _ => [], }
  }
  let paints = layers.map(layer => {
    let node = nodes[layer.1]
    (p, b) => {
      let ink = styles.labels.get(layer.1).unwrap_or(theme)
      let paint = if !node.group {
        node.shape.paint(ink.palette(p), b)
      } else {
        {
          ..@engine.PaintStyle::default(),
          // One within another stands out from it.
          bg: ink.fill.unwrap_or(
            if layer.0 % 2 == 0 {
              p.bg_hover
            } else {
              p.bg_surface
            },
          ),
          border_color: ink.stroke.unwrap_or(p.border),
          radius: @nb.Corners::all(6.0),
        }
      }
      if ink.dash is Some(_) {
        { ..paint, border_color: @nb.Color::transparent(), }
      } else {
        paint
      }
    }
  })
  for _ in notes {
    paints.push(paint_note)
  }
  let said = if kind == "er" {
    say(Entities(self.tables.length(), edges.length()))
  } else if kind == "class" {
    say(Classes(self.tables.length(), edges.length()))
  } else if kind == "req" {
    say(Requirements(items=nodes.length(), relations=edges.length()))
  } else if kind == "c4" {
    let elements = nodes.iter().filter(n => !n.group).count()
    say(C4(elements~, relations=shown.length()))
  } else if states {
    let states = nodes.iter().filter(n => !(n.shape is Mark(_))).count()
    say(States(states~, transitions=edges.length()))
  } else {
    let nodes = nodes.iter().filter(n => !n.group).count()
    say(Flowchart(nodes~, links=shown.length()))
  }
  { said, texts, groups: [], paints, place, }
}

///|
fn paint_note(p : @widgets.Palette, _ : Box) -> @engine.PaintStyle {
  let (bg, border_color) = (p.bg_elevated, p.warning)
  let radius = @nb.Corners::all(4)
  { ..@engine.PaintStyle::default(), bg, border_color, radius, }
}
