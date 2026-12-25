///|
priv enum Shape {
  Rect
  Round
  Stadium
  Circle
  Subroutine
  Cylinder
  Diamond
  Hexagon
  /// How far its corners stand in, as parts of its height: at the top left, top right, bottom right
  /// and bottom left.
  Slanted(Double, Double, Double, Double)
  Flag
  Outline(String)
  Symbol(String, Double, Double, Bool)
  /// A state without a name, by its word in Mermaid: `choice`, `fork` or `join`, or else `start` or
  /// `end`.
  Mark(String)
}

///|
/// A node, or a subgraph.
priv struct Node {
  mut label : String
  mut shape : Shape
  /// The subgraph it is in, or -1.
  mut parent : Int32
  mut group : Bool
  mut flow : Flow?
}

///|
priv enum Tip {
  Plain
  Arrow
  Dot
  Cross
  /// An arrow of two lines.
  Open
  Relation(String)
}

///|
priv enum Pen {
  Solid
  Dotted
  Thick
  Hidden
}

///|
priv struct Edge {
  from : Int32
  to : Int32
  label : String
  pen : Pen
  start : Tip
  end : Tip
}

///|
priv struct Graph {
  mut flow : Flow
  mut title : String
  c4_names : Array[(String, String)]
  styles : Styles
  tables : Map[Int32, Table]
  nodes : Array[Node]
  edges : Array[Edge]
  index : Map[String, Int32]
  /// The subgraphs that the text is in, from the outside.
  open : Array[Int32]
  /// Each beside a node, and whether that is on its left.
  notes : Array[(Int32, Bool, String)]
}

///|
fn Graph::new() -> Graph {
  {
    styles: Styles::new(),
    tables: Map([]),
    flow: Down,
    title: "",
    c4_names: [],
    nodes: [],
    edges: [],
    index: Map([]),
    open: [],
    notes: [],
  }
}

///|
/// The shapes with the marks around their labels, longer marks first.
let shapes : Array[(String, String, Shape)] = [
  ("(((", ")))", Circle),
  ("((", "))", Circle),
  ("([", "])", Stadium),
  ("[[", "]]", Subroutine),
  ("[(", ")]", Cylinder),
  ("{{", "}}", Hexagon),
  ("[/", "/]", Slanted(0.2, 0, 0.2, 0)),
  ("[/", "\\]", Slanted(0.2, 0.2, 0, 0)),
  ("[\\", "\\]", Slanted(0, 0.2, 0, 0.2)),
  ("[\\", "/]", Slanted(0, 0, 0.2, 0.2)),
  ("[", "]", Rect),
  ("(", ")", Round),
  ("{", "}", Diamond),
  (">", "]", Flag),
]

///|
fn flow_of(name : StringView) -> Flow? {
  match name {
    "TB" | "TD" => Some(Down)
    "BT" => Some(Up)
    "LR" => Some(Right)
    "RL" => Some(Left)
    _ => None
  }
}

///|
/// Reads a flowchart as Mermaid does. Styles, classes and clicks are read over.
fn read_flowchart(r : Reader) -> Graph raise Refused {
  let g = Graph::new()
  guard r.id() is ("graph" | "flowchart" | "flowchart-elk") else {
    raise Refused
  }
  r.blanks()
  if !r.is_done() {
    guard flow_of(r.id()) is Some(flow) else { raise Refused }
    g.flow = flow
    r.blanks()
    guard r.is_done() else { raise Refused }
  }
  for ;; {
    r.run(c => is_blank(c) || c is ('\n' | ';')) |> ignore
    guard r.at < r.text.length() else { break }
    let start = r.at
    let word = r.id()
    let alone = r.is_done()
    let blank = is_blank(r.peek())
    match word {
      "style" | "classDef" | "linkStyle" | "class" | "click" if blank => {
        g.styles.read(word.to_lower(), r.statement())
        continue
      }
      "accTitle" | "accDescr" =>
        if r.skip_told(brace=word == "accDescr") {
          continue
        }
      "direction" if blank =>
        if flow_of(r.statement()) is Some(flow) {
          if g.open.last() is Some(group) {
            g.nodes[group].flow = Some(flow)
          }
          continue
        }
      "subgraph" if alone || blank => {
        g.read_group(r)
        continue
      }
      "end" if alone || blank => {
        guard g.open.pop() is Some(_) else { raise Refused }
        r.blanks()
        guard r.is_done() else { raise Refused }
        continue
      }
      _ => ()
    }
    r.at = start
    let mut from = g.read_nodes(r)
    while r.link() is Some(link) {
      r.run(c => is_blank(c) || c == '\n') |> ignore
      let to = g.read_nodes(r)
      for a in from {
        for b in to {
          guard g.edges.length() < max_links else { raise Refused }
          g.edges.push({ ..link, from: a, to: b, })
        }
      }
      from = to
    }
    r.blanks()
    guard r.is_done() else { raise Refused }
  }
  g.check()
  for n in g.nodes {
    n.label = flow_label(n.label)
  }
  for i, e in g.edges {
    g.edges[i] = { ..e, label: flow_label(e.label), }
  }
  g
}

///|
/// Only when all is read is it known which names are those of subgraphs, and what is in them.
fn Graph::check(self : Graph) -> Unit raise Refused {
  let { nodes, edges, .. } = self
  let groups = nodes.iter().filter(n => n.group).count()
  guard self.open.is_empty() &&
    !nodes.is_empty() &&
    nodes.length() - groups <= max_nodes &&
    groups <= max_groups else {
    raise Refused
  }
  for i, node in nodes {
    let mut depth = 0
    let mut at = if node.group { i } else { node.parent }
    while at >= 0 {
      depth += 1
      guard depth <= max_depth else { raise Refused }
      at = nodes[at].parent
    }
    guard node.label.length() <= max_label else { raise Refused }
  }
  guard edges.all(e => e.label.length() <= max_label) else { raise Refused }
  // A link from a subgraph to what is in it leads nowhere.
  guard !edges.any(e => {
    self.is_within(e.from, e.to) || self.is_within(e.to, e.from)
  }) else {
    raise Refused
  }
}

///|
/// Whether `node` is in `group`, however deep.
fn Graph::is_within(self : Graph, node : Int32, group : Int32) -> Bool {
  let mut at = self.nodes[node].parent
  while at >= 0 {
    if at == group {
      return true
    }
    at = self.nodes[at].parent
  }
  false
}

///|
/// The name of a node, "" where there is none. A mark that begins a link ends it.
fn Reader::id(self : Reader) -> String {
  let start = self.at
  while self.at < self.text.length() {
    let c = self.peek()
    let next = self.peek(ahead=1)
    guard !is_blank(c) &&
      !"\n[](){}<>|&;,:\"~^@".contains_char(c) &&
      !(c == '-' && next is ('-' | '.' | '>')) &&
      !(c == '=' && next == '=') else {
      break
    }
    self.at += 1
  }
  self.since(start)
}

///|
/// The node with this name, which is new or has been there before. It belongs to the innermost
/// subgraph that names it, and of others to the first.
fn Graph::mention(self : Graph, id : String) -> Int32 raise Refused {
  let here = self.open.last().unwrap_or(-1)
  if self.index.get(id) is Some(i) {
    let parent = self.nodes[i].parent
    if here >= 0 &&
      here != i &&
      !self.is_within(here, i) &&
      (parent < 0 || self.is_within(here, parent)) {
      self.nodes[i].parent = here
    }
    return i
  }
  guard self.nodes.length() < max_nodes + max_groups else { raise Refused }
  self.index[id] = self.nodes.length()
  self.nodes.push({
    label: id,
    shape: Rect,
    parent: here,
    group: false,
    flow: None,
  })
  self.nodes.length() - 1
}

///|
/// One node, or several with `&` between them.
fn Graph::read_nodes(self : Graph, r : Reader) -> Array[Int32] raise Refused {
  let all = []
  for ;; {
    r.blanks()
    let id = r.id()
    guard id != "" else { raise Refused }
    let i = self.mention(id)
    all.push(i)
    for shape in shapes {
      if r.take(shape.0) {
        let same = shapes.filter(s => s.0 == shape.0)
        let (label, k) = r.label(same.map(s => s.1))
        self.nodes[i].label = label
        self.nodes[i].shape = same[k].2
        break
      }
    }
    r.blanks()
    if r.take("@{") {
      r.attributes(self.nodes[i])
    }
    self.styles.suffix(id, r)
    r.blanks()
    guard r.take("&") else { break }
  }
  all
}

///|
/// What follows `subgraph`: a name, or a name and a title. Links find it by a name without spaces.
fn Graph::read_group(self : Graph, r : Reader) -> Unit raise Refused {
  r.blanks()
  let start = r.at
  let mut id = r.id()
  r.blanks()
  let mut title = id
  if id == "" || !r.is_done() {
    let pair = [("[", "]"), ("(", ")"), ("{", "}")]
      .iter()
      .find_first(p => id != "" && r.take(p.0))
    if pair is Some((_, closer)) {
      title = r.label([closer]).0
    } else {
      r.at = start
      title = if r.take("\"") {
        let quoted = r.run(c => c != '"')
        guard r.take("\"") else { raise Refused }
        clean(quoted)
      } else {
        clean(r.run(c => !(c is ('\n' | ';' | '[' | '"'))))
      }
      id = if title == "" || title.contains(" ") {
        "subgraph \{self.nodes.length()}"
      } else {
        title
      }
      r.blanks()
      if title != "" && r.take("[") {
        title = r.label(["]"]).0
      }
    }
    r.blanks()
    guard r.is_done() else { raise Refused }
  }
  // A `;` that ends an entity ends no statement, and Mermaid takes neither here.
  let head = r.since(start)
  guard !(r.peek() == ';' &&
    head.rev_find("#") is Some(k) &&
    k + 1 < head.length() &&
    head[k + 1:].iter().all(c => c.is_ascii_alphabetic() || c.is_ascii_digit())) else {
    raise Refused
  }
  let i = self.mention(id)
  let node = self.nodes[i]
  guard !node.group &&
    self.nodes.iter().filter(n => n.group).count() < max_groups else {
    raise Refused
  }
  node.group = true
  node.label = title
  self.open.push(i)
}

///|
/// The mark at an end of a link.
fn Reader::tip(self : Reader) -> Tip {
  let tip : Tip = match self.peek() {
    '>' | '<' => Arrow
    'o' => Dot
    'x' => Cross
    _ => return Plain
  }
  self.at += 1
  tip
}

///|
/// The link that follows, without its ends, or `None` where the statement is over.
fn Reader::link(self : Reader) -> Edge? raise Refused {
  self.blanks()
  let edge : Edge = {
    from: -1,
    to: -1,
    label: "",
    pen: Solid,
    start: Plain,
    end: Plain,
  }
  if self.has("~~~") {
    self.run(c => c == '~') |> ignore
    return Some({ ..edge, pen: Hidden, })
  }
  let first = if self.peek() is ('<' | 'x' | 'o') { 1 } else { 0 }
  let c = self.peek(ahead=first)
  let next = self.peek(ahead=first + 1)
  guard (c is ('-' | '=') && next == c) || (c == '-' && next == '.') else {
    return None
  }
  let start = if first == 1 { self.tip() } else { Plain }
  let pen = if next == '.' { Dotted } else if c == '=' { Thick } else { Solid }
  // The strokes of the link. It is whole when there are enough of them, or when it has its mark.
  let strokes = () => {
    let marks = self.at
    if pen is Dotted {
      self.take("-") |> ignore
      self.run(c => c == '.') |> ignore
      self.take("-")
    } else {
      self.run(m => m == c) |> ignore
      self.at - marks > 2 || self.peek() is ('>' | 'o' | 'x')
    }
  }
  if strokes() {
    let end = self.tip()
    self.blanks()
    let label = if self.take("|") { self.label(["|"]).0 } else { "" }
    return Some({ ..edge, label, pen, start, end, })
  }
  // The text stands in the link: `-- text -->`.
  let from = self.at
  let mut quoted = false
  while self.at < self.text.length() {
    if self.peek() == '"' {
      quoted = !quoted
    }
    if !quoted &&
      (if pen is Dotted { self.has(".-") } else { self.has("\{c}\{c}") }) {
      let (text, start) = match self.since(from).trim() {
        [.. text, '<'] => (text, Arrow)
        text => (text, start)
      }
      let label = bare(text)
      if pen is Dotted {
        self.take(".-") |> ignore
      } else {
        self.run(m => m == c) |> ignore
      }
      return Some({ ..edge, label, pen, start, end: self.tip(), })
    }
    self.at += 1
  }
  raise Refused
}
