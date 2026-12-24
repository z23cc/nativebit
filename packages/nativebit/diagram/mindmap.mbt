///|
priv struct MNode {
  label : String
  children : Array[Int32]
}

///|
priv struct Mindmap {
  nodes : Array[MNode]
}

///|
fn mind_lines(source : String) -> Array[(Int32, String)] raise Refused {
  guard source.length() <= max_source else { raise Refused }
  let parts = source.split("%%{").to_array()
  for i in 1..<parts.length() {
    guard parts[i].find("}%%") is Some(end) else { raise Refused }
    parts[i] = parts[i][end + 3:]
  }
  let lines = []
  let mut in_front = false
  parts
  .join("")
  .split("\n")
  .each(line => {
    let trimmed = line.trim()
    if trimmed == "---" && (in_front || lines.is_empty()) {
      in_front = !in_front
    } else if !in_front && trimmed != "" && !trimmed.has_prefix("%%") {
      let indent = line
        .to_array()
        .fold(init=(0, true), (acc, c) => {
          if acc.1 && c == ' ' {
            (acc.0 + 1, true)
          } else if acc.1 && c == '\t' {
            (acc.0 + 1, true)
          } else {
            (acc.0, false)
          }
        }).0
      lines.push((indent, trimmed.to_owned()))
    }
  })
  // A label in backticks may run over several lines: join them back together.
  let joined = []
  let mut open : (Int32, String)? = None
  for (indent, text) in lines {
    match open {
      Some((at, so_far)) => {
        let so_far = so_far + "\n" + text
        if text.contains_char('`') {
          joined.push((at, so_far))
          open = None
        } else {
          open = Some((at, so_far))
        }
      }
      None => {
        let ticks = text.to_array().filter(c => c == '`').length()
        if ticks % 2 == 1 && text.find("[\"`") is Some(_) {
          open = Some((indent, text))
        } else {
          joined.push((indent, text))
        }
      }
    }
  }
  guard open is None else { raise Refused }
  joined
}

///|
fn mind_node(text : String) -> String raise Refused {
  let mut text = text
  if text.find(":::") is Some(at) {
    text = text[:at].trim().to_owned()
  }
  if text.find("::icon(") is Some(at) {
    guard text[at:].find(")") is Some(end) else { raise Refused }
    text = (text[:at] + text[at + end + 1:]).trim().to_owned()
  }
  let marks : Array[(String, String)] = [
    ("))", "(("),
    ("((", "))"),
    ("{{", "}}"),
    ("[", "]"),
    ("(", ")"),
  ]
  for (open, close) in marks {
    // A closing bracket that is one short still closes, as in Mermaid.
    let closes = text.has_suffix(close) ||
      (close.length() == 2 && text.has_suffix(close[:1].to_owned()))
    if text.find(open) is Some(at) &&
      closes &&
      at + open.length() <= text.length() - close.length() {
      let inner = text[at + open.length():text.length() -
        (if text.has_suffix(close) { close.length() } else { 1 })]
      // A quoted label may itself hold brackets; it is one token.
      let quoted = inner.trim()
      if quoted.has_prefix("\"") {
        let r : Reader = { text: quoted.to_array(), at: 0, }
        if r.take("\"") {
          let word = r.run(c => c != '"')
          if r.take("\"") && r.is_done() {
            return clean(word)
          }
        }
      }
      // Brackets within the label mean the outer ones are no brackets at all.
      if !inner.contains_char('(') &&
        !inner.contains_char(')') &&
        !inner.contains_char('[') &&
        !inner.contains_char(']') {
        return bare(inner)
      }
    }
  }
  if text.find(")") is Some(at) && text.has_suffix("(") {
    return bare(text[at + 1:text.length() - 1])
  }
  bare(text)
}

///|
fn read_mindmap(source : String) -> Mindmap raise Refused {
  let lines = mind_lines(source)
  guard !lines.is_empty() && lines[0].1 == "mindmap" else { raise Refused }
  let m : Mindmap = { nodes: [], }
  // The open knots, from the root: their numbers and how far they stand in.
  let open : Array[(Int32, Int32)] = []
  for k in 1..<lines.length() {
    let (indent, text) = lines[k]
    guard m.nodes.length() < 300 else { raise Refused }
    if text.has_prefix("accTitle:") || text.has_prefix("accDescr:") {
      continue
    }
    if text.has_prefix("::icon(") || text.has_prefix(":::") {
      // An icon or a class for the knot above, on its own line.
      continue
    }
    let label = mind_node(text)
    guard !label.is_empty() && label.length() <= max_label else {
      raise Refused
    }
    let i = m.nodes.length()
    m.nodes.push({ label, children: [], })
    if k == 1 {
      open.push((i, indent))
      continue
    }
    guard !open.is_empty() else { raise Refused }
    while open.length() > 1 && open[open.length() - 1].1 >= indent {
      open.pop() |> ignore
    }
    let (parent, parent_indent) = open[open.length() - 1]
    if parent_indent >= indent {
      // Not deeper than its parent: a second root, which Mermaid refuses, too.
      raise Refused
    }
    guard open.length() <= 16 else { raise Refused }
    m.nodes[parent].children.push(i)
    open.push((i, indent))
  }
  guard !m.nodes.is_empty() else { raise Refused }
  m
}

///|
fn Mindmap::diagram(self : Mindmap, say : (Said) -> String) -> Diagram {
  let texts = self.nodes.map(node => {
    let links : Array[NodeLink] = node.children.map(c => {
      node: self.nodes[c].label,
      label: "",
      way: To,
    })
    chart_label(
      node.label,
      size=12.0,
      width=160,
      said=say(Node(node.label, links)),
    )
  })
  let paints = bg_paints(self.nodes.length(), 6, (i, p) => {
    series_color(p, i % 6)
  })
  let m = self
  let place : (Array[(Double, Double)]) -> Placed raise Refused = sizes => {
    let n = m.nodes.length()
    let box_w = Array::make(n, 0.0)
    let box_h = Array::make(n, 0.0)
    for i in 0..<n {
      box_w[i] = sizes[i].0 + 20
      box_h[i] = sizes[i].1 + 12
    }
    // How deep each knot lies, and the width of each depth.
    let depth = Array::make(n, 0)
    let order = [0]
    let mut qi = 0
    while qi < order.length() {
      for c in m.nodes[order[qi]].children {
        depth[c] = depth[order[qi]] + 1
        order.push(c)
      }
      qi += 1
    }
    let col_x : Array[Double] = [8]
    for i in 0..<n {
      while col_x.length() <= depth[i] + 1 {
        col_x.push(0)
      }
      col_x[depth[i] + 1] = col_x[depth[i] + 1].max(
        col_x[depth[i]] + box_w[i] + 46,
      )
    }
    // Each knot takes the room of what hangs below it, and stands in its middle.
    let room = Array::make(n, 0.0)
    mind_room(m, 0, box_h, room) |> ignore
    let top = Array::make(n, 0.0)
    mind_lay(m, 0, 8, box_h, room, top)
    let boxes = m.nodes.mapi((i, _) => {
      box(col_x[depth[i]], top[i], box_w[i], box_h[i])
    })
    let middles = boxes.map(b => (b.x + b.w / 2, b.y + b.h / 2))
    let mut height = 16.0
    let mut width = 16.0
    for b in boxes {
      height = height.max(b.y + b.h + 8)
      width = width.max(b.x + b.w + 8)
    }
    let behind = (p : @widgets.Palette) => {
      let out = []
      for i, node in m.nodes {
        let from = boxes[i]
        for c in node.children {
          let to = boxes[c]
          let mid = from.y + from.h / 2
          out.push(
            curve(
              (from.x + from.w, mid),
              (from.x + from.w + 23, mid),
              (to.x - 23, to.y + to.h / 2),
              (to.x, to.y + to.h / 2),
              1.2,
              p.text_muted,
            ),
          )
        }
      }
      out
    }
    Placed::{ width, height, boxes, middles, strokes: _ => [], behind, }
  }
  let said = say(Mindmap(nodes=self.nodes.length()))
  { said, texts, groups: [], paints, place, }
}

///|
fn mind_room(
  m : Mindmap,
  i : Int32,
  box_h : Array[Double],
  room : Array[Double],
) -> Double {
  let kids = m.nodes[i].children
  let mut h = box_h[i]
  if !kids.is_empty() {
    let mut sum = 0.0
    for c in kids {
      sum += mind_room(m, c, box_h, room) + 10
    }
    h = h.max(sum - 10)
  }
  room[i] = h
  h
}

///|
fn mind_lay(
  m : Mindmap,
  i : Int32,
  y : Double,
  box_h : Array[Double],
  room : Array[Double],
  top : Array[Double],
) -> Unit {
  top[i] = y + (room[i] - box_h[i]) / 2
  let mut child_y = y
  for c in m.nodes[i].children {
    mind_lay(m, c, child_y, box_h, room, top)
    child_y += room[c] + 10
  }
}
