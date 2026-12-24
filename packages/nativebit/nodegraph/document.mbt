///|
/// Why an edit, or the data of a new document, is not possible. The numbers are keys: of the node or
/// edge it is about, for `Full` of the node and its port.
#derive(Eq, Debug)
pub suberror Problem {
  /// The key is used twice.
  Duplicate(UInt64)
  /// There is no such node, port or edge.
  Missing(UInt64)
  Locked(UInt64)
  /// A size that is not above zero, or a place more than a million points away.
  Bounds(UInt64)
  /// It has changed since the edit was planned.
  Stale(UInt64)
  /// The two sides of a `Change` have different keys. Remove the one and add the other.
  Renamed(UInt64)
  /// The parent of the node is no group, or lies in the node itself.
  Parent(UInt64)
  /// The edge does not go from an output to an input.
  Direction(UInt64)
  /// The ports of the edge are of different kinds.
  Kind(UInt64)
  /// The port has more edges than its `max`.
  Full(UInt64, UInt64)
  /// A second edge between the same two ports.
  Twice(UInt64)
  /// The edge goes from a node to itself.
  Loop(UInt64)
  /// The edge closes a circle.
  Cycle(UInt64)
  /// What the app's `connects` said.
  Refused(String)
}

///|
#derive(Eq, Debug)
pub(all) enum Side {
  Left
  Right
  Top
  Bottom
}

///|
/// A place of a node where edges begin (`input` false) or end. `at` is how far along `side` it is, in
/// points from the top or left end. Ports of one `kind` can be connected. `max` is how many edges
/// there may be, 0 for any number.
#derive(Eq, Debug)
pub(all) struct Port {
  key : UInt64
  name : String
  side : Side
  at : Double
  input : Bool
  kind : Int32
  max : Int32
}

///|
/// An input is on the left and takes one edge, unless told otherwise.
pub fn Port::input(
  key : UInt64,
  name : String,
  at : Double,
  side~ : Side = Left,
  kind~ : Int32 = 0,
  max~ : Int32 = 1,
) -> Port {
  { key, name, side, at, input: true, kind, max, }
}

///|
/// An output is on the right and has any number of edges, unless told otherwise.
pub fn Port::output(
  key : UInt64,
  name : String,
  at : Double,
  side~ : Side = Right,
  kind~ : Int32 = 0,
  max~ : Int32 = 0,
) -> Port {
  { key, name, side, at, input: false, kind, max, }
}

///|
/// A node, `w` by `h` points with its corner at `(x, y)` of the document, also when it has a parent.
///
/// The size is part of the document and not measured from what the node shows: nodes that are out of
/// view have no widgets, and their edges still need their size. When the content of a node grows,
/// send a `Resize`.
///
/// A `group` can be the parent of other nodes. They move and are removed with it. A `locked` node
/// is one that `Document::plan` refuses to move, resize or remove; it can still be connected. The
/// keys of ports are the node's own.
#derive(Eq, Debug)
pub(all) struct Node {
  key : UInt64
  name : String
  x : Double
  y : Double
  w : Double
  h : Double
  parent : UInt64?
  ports : ReadOnlyArray[Port]
  locked : Bool
  group : Bool
}

///|
pub fn Node::new(
  key : UInt64,
  name : String,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
  ports~ : Array[Port] = [],
  parent? : UInt64,
  locked~ : Bool = false,
  group~ : Bool = false,
) -> Node {
  let ports = ReadOnlyArray::from_array(ports)
  { key, name, x, y, w, h, parent, ports, locked, group, }
}

///|
pub fn Node::port(self : Node, key : UInt64) -> Port? {
  for p in self.ports {
    if p.key == key {
      return Some(p)
    }
  }
  None
}

///|
fn Node::spot(self : Node) -> Spot {
  {
    key: self.key,
    at: { x0: self.x, y0: self.y, x1: self.x + self.w, y1: self.y + self.h, },
  }
}

///|
pub fn Node::rect(self : Node) -> @nb.Rect {
  self.spot().at.rect()
}

///|
/// Farther from zero nothing can be: a million points still have a sixteenth of a point on a host.
const Limit : Double = 1000000

///|
fn Node::check(self : Node) -> Unit raise Problem {
  let near = (v : Double) => v >= -Limit && v <= Limit
  guard near(self.x) &&
    near(self.y) &&
    self.w > 0 &&
    self.w <= Limit &&
    self.h > 0 &&
    self.h <= Limit else {
    raise Bounds(self.key)
  }
  for i, p in self.ports {
    guard !p.at.is_nan() && !p.at.is_inf() else { raise Bounds(self.key) }
    for j in 0..<i {
      if self.ports[j].key == p.key {
        raise Duplicate(p.key)
      }
    }
  }
}

///|
/// One end of an edge.
#derive(Eq, Debug, Hash)
pub(all) struct End {
  node : UInt64
  port : UInt64
}

///|
#derive(Eq, Debug)
pub(all) enum Line {
  Curve
  Step
  Straight
}

///|
#derive(Eq, Debug)
pub(all) enum Arrows {
  NoArrow
  AtEnd
  AtBoth
}

///|
#derive(Eq, Debug)
pub(all) enum EdgeColor {
  Semantic(@widgets.Tone)
  Custom(@nb.Color)
}

///|
/// An edge from an output to an input. Without a `color` it has that of secondary text.
#derive(Eq, Debug)
pub(all) struct Edge {
  key : UInt64
  from : End
  to : End
  label : String
  line : Line
  arrows : Arrows
  dashed : Bool
  color : EdgeColor?
}

///|
/// An edge from the port `from` to the port `to`, each written as (node, port).
pub fn Edge::new(
  key : UInt64,
  from : (UInt64, UInt64),
  to : (UInt64, UInt64),
  label~ : String = "",
  line~ : Line = Curve,
  arrows~ : Arrows = AtEnd,
  dashed~ : Bool = false,
  color? : EdgeColor,
) -> Edge {
  {
    key,
    from: { node: from.0, port: from.1, },
    to: { node: to.0, port: to.1, },
    label,
    line,
    arrows,
    dashed,
    color,
  }
}

///|
fn Edge::joins(self : Edge, other : Edge) -> Bool {
  self.from == other.from && self.to == other.to
}

///|
/// One node or edge as it was and as it is after, with the same key: added without a `before`,
/// removed without an `after`.
#derive(Eq, Debug)
pub(all) struct Change[T] {
  before : T?
  after : T?
}

///|
/// A step from one document to the next, all of it or nothing. `Document::plan` makes one, and an app
/// makes its own with `Edit::new`, to add nodes for example. That is the app's own decision: a locked
/// node does not stop it, nor does `connects`.
#derive(Eq, Debug)
pub struct Edit {
  nodes : ReadOnlyArray[Change[Node]]
  edges : ReadOnlyArray[Change[Edge]]
  /// The groups the plan went through, with the nodes that were in them.
  priv read : ReadOnlyArray[(UInt64, Array[UInt64])]
  /// The ends the app's `connects` is asked about.
  priv asks : ReadOnlyArray[(End, End)]
}

///|
pub fn Edit::new(
  nodes~ : Array[Change[Node]] = [],
  edges~ : Array[Change[Edge]] = [],
) -> Edit {
  {
    nodes: ReadOnlyArray::from_array(nodes),
    edges: ReadOnlyArray::from_array(edges),
    read: [],
    asks: [],
  }
}

///|
/// The edit that takes this one back. It does not ask `connects`, and neither does its own inverse.
pub fn Edit::inverse(self : Edit) -> Edit {
  {
    nodes: self.nodes.map(c => { before: c.after, after: c.before, }),
    edges: self.edges.map(c => { before: c.after, after: c.before, }),
    read: self.read,
    asks: [],
  }
}

///|
/// This edit and `next`, planned on what this one makes, in one, so that the steps of a held key are
/// one to undo. `None` when they do not change the same nodes, or change edges.
pub fn Edit::merge(self : Edit, next : Edit) -> Edit? {
  guard self.edges.is_empty() &&
    next.edges.is_empty() &&
    self.nodes.length() == next.nodes.length() &&
    self.read.length() == next.read.length() else {
    return None
  }
  let after = Map([])
  for c in next.nodes {
    if c.before is Some(n) {
      after[n.key] = c
    }
  }
  let nodes = []
  for c in self.nodes {
    guard c.after is Some(n) &&
      after.get(n.key) is Some(to) &&
      to.before == c.after else {
      return None
    }
    nodes.push({ before: c.before, after: to.after, })
  }
  let read = Map::from_iter(next.read.iter())
  guard self.read.iter().all(r => read.get(r.0) == Some(r.1)) else {
    return None
  }
  Some({ ..self, nodes: ReadOnlyArray::from_array(nodes), })
}

///|
pub fn Edit::is_empty(self : Edit) -> Bool {
  self.nodes.is_empty() && self.edges.is_empty()
}

///|
/// What a document allows and how its edges run.
priv struct Rules {
  duplicates : Bool
  loops : Bool
  cycles : Bool
  connects : (Document, End, End) -> String?
  route : ((Edge, RouteEnd, RouteEnd) -> Array[@engine.Stroke])?
}

///|
/// Nodes and the edges between them. A document never changes: `apply` makes a new one that shares
/// what is the same, so keeping old ones for undo is cheap.
///
/// It has one order, from the bottom to the top: groups, the outer before the inner, then the other
/// nodes, each by key. Edges lie between the two. Nodes are drawn, listed, found under the pointer and
/// read out in it.
struct Document {
  nodes : @hashmap.HashMap[UInt64, Node]
  edges : @hashmap.HashMap[UInt64, (Edge, Spot)]
  /// The edges of a node and the nodes in a group, by key.
  links : @hashmap.HashMap[UInt64, Array[UInt64]]
  inside : @hashmap.HashMap[UInt64, Array[UInt64]]
  /// How many groups a group is in.
  depths : @hashmap.HashMap[UInt64, Int32]
  /// The nodes in the order of the document: `rank` and key.
  order : Array[(Int32, UInt64)]
  node_grid : Grid
  edge_grid : Grid
  extent : Box?
  rules : Rules
  shift : Shift?
}

///|
/// Checks the data, and raises what is wrong with it.
///
/// `duplicates` allows more than one edge between the same two ports, which are then drawn beside
/// each other, `loops` edges from a node to itself, and `cycles` circles of edges. `connects` is the
/// app's own rule: it gets the document and the two ends and gives the reason to refuse, or `None`.
/// It is asked when an edge is planned and again when that edit is applied, about the document it is
/// applied to; not for data that is there already or for an undo.
///
/// `route` replaces the way edges run. It gives curves, each beginning where the one before ends, and
/// is used to draw an edge, to find it under the pointer and to place its label. Only their points
/// count: an edge has its own width and colour. It must give the same curves for the same values.
pub fn Document::new(
  nodes : Array[Node],
  edges : Array[Edge],
  duplicates~ : Bool = false,
  loops~ : Bool = false,
  cycles~ : Bool = false,
  connects~ : (Document, End, End) -> String? = (_, _, _) => None,
  route? : (Edge, RouteEnd, RouteEnd) -> Array[@engine.Stroke],
) -> Document raise Problem {
  let empty : Document = {
    nodes: @hashmap.HashMap::empty(),
    edges: @hashmap.HashMap::empty(),
    links: @hashmap.HashMap::empty(),
    inside: @hashmap.HashMap::empty(),
    depths: @hashmap.HashMap::empty(),
    order: [],
    node_grid: Grid::new(),
    edge_grid: Grid::new(),
    extent: None,
    rules: { duplicates, loops, cycles, connects, route, },
    shift: None,
  }
  empty.apply(
    Edit::new(
      nodes=nodes.map(n => { before: None, after: Some(n), }),
      edges=edges.map(e => { before: None, after: Some(e), }),
    ),
  )
}

///|
/// Whether it is the same document, not one with the same content.
pub impl Eq for Document with fn equal(self, other) {
  physical_equal(self, other)
}

///|
pub fn Document::node(self : Document, key : UInt64) -> Node? {
  self.nodes.get(key).map(_ => self.at(key))
}

///|
pub fn Document::edge(self : Document, key : UInt64) -> Edge? {
  self.edges.get(key).map(e => e.0)
}

///|
/// All nodes, in the order of the document. This and `edges` go through all of it.
pub fn Document::nodes(self : Document) -> Array[Node] {
  self.order.map(at => self.nodes[at.1])
}

///|
/// Above every group.
const NoGroup : Int32 = 0x7FFFFFFF

///|
fn Document::rank(self : Document, node : Node) -> (Int32, UInt64) {
  (if node.group { self.depths[node.key] } else { NoGroup }, node.key)
}

///|
/// All edges, by key.
pub fn Document::edges(self : Document) -> Array[Edge] {
  let out = Array(capacity=self.edges.length())
  self.edges.each((_, e) => out.push(e.0))
  out.sort_by((a, b) => a.key.compare(b.key))
  out
}

///|
pub fn Document::node_count(self : Document) -> Int32 {
  self.order.length()
}

///|
pub fn Document::edge_count(self : Document) -> Int32 {
  self.edges.length()
}

///|
/// The edges that begin or end at the node, by key.
pub fn Document::edges_of(self : Document, node : UInt64) -> Array[Edge] {
  self.links.get(node).unwrap_or([]).map(k => self.edges[k].0)
}

///|
/// The nodes directly in the group, by key.
pub fn Document::children(self : Document, group : UInt64) -> Array[UInt64] {
  self.inside.get(group).unwrap_or([]).copy()
}

///|
/// Which of all nodes it is, counted from 0 in the order of the document.
pub fn Document::position(self : Document, node : UInt64) -> Int32? {
  guard self.node(node) is Some(n) else { return None }
  let rank = self.rank(n)
  let mut low = 0
  let mut high = self.order.length()
  while low < high {
    let mid = (low + high) / 2
    if self.order[mid] < rank {
      low = mid + 1
    } else {
      high = mid
    }
  }
  Some(low)
}

///|
/// The rectangle around all nodes and edges, empty when there are none.
pub fn Document::extent(self : Document) -> @nb.Rect {
  match self.extent {
    Some(b) => b.rect()
    None => @nb.Rect::zero()
  }
}

///|
/// The nodes that touch `area`, in the order of the document.
pub fn Document::nodes_in(self : Document, area : @nb.Rect) -> Array[Node] {
  self.nodes_at(Box::of(area.sanitize()))
}

///|
/// The edges whose curves may touch `area`, by key: their bounds do.
pub fn Document::edges_in(self : Document, area : @nb.Rect) -> Array[Edge] {
  self.edges_at(Box::of(area.sanitize()))
}

///|
fn around(x : Double, y : Double, reach : Double) -> Box {
  { x0: x - reach, y0: y - reach, x1: x + reach, y1: y + reach, }
}

///|
/// The node at a point, the one on top where several are; a group only where no other node is.
pub fn Document::node_at(self : Document, x : Double, y : Double) -> Node? {
  self.nodes_at(around(x, y, 0)).last()
}

///|
/// The edge nearest to a point and at most `reach` from it, the one on top of equal ones. What counts
/// is what a graph draws of the edge at `scale`: its line with the arrow heads, from the rim of one
/// port to that of the other, and only the line below 40 %.
pub fn Document::edge_at(
  self : Document,
  x : Double,
  y : Double,
  reach : Double,
  scale~ : Double = 1,
) -> Edge? {
  let mut best = reach
  let mut found = None
  for e in self.edges_at(around(x, y, reach)) {
    let route = self.run(e)
    // The heads are what lies farthest from the way.
    if route.distance(x, y) - Head > best {
      continue
    }
    let d = route.shown_distance(e, x, y, scale)
    if d <= best {
      best = d
      found = Some(e)
    }
  }
  found
}

///|
/// How the edge runs, for one of this document.
pub fn Document::route(self : Document, edge : UInt64) -> Route? {
  self.edges.get(edge).map(e => self.run(e.0))
}

///|
/// The route of an edge whose nodes and ports are there.
fn Document::run(self : Document, e : Edge) -> Route {
  let from = self.at(e.from.node)
  let to = self.at(e.to.node)
  // Its place among the edges between the same two ports.
  let (lane, lanes) = if self.rules.duplicates {
    let same = self.siblings(e)
    (same.search(e.key).unwrap_or(0), same.length())
  } else {
    (0, 1)
  }
  let offset = lane.to_double() - (lanes - 1).to_double() * 0.5
  let a = RouteEnd::of(from, from.port(e.from.port).unwrap(), offset)
  let b = RouteEnd::of(to, to.port(e.to.port).unwrap(), offset)
  self.way(e, a, b)
}

///|
fn Document::way(
  self : Document,
  e : Edge,
  a : RouteEnd,
  b : RouteEnd,
) -> Route {
  {
    curves: ReadOnlyArray::from_array(
      match self.rules.route {
        Some(route) =>
          route(e, a, b).map(c => {
            arc((c.x0, c.y0), (c.x1, c.y1), (c.x2, c.y2), (c.x3, c.y3))
          })
        None => run_edge(e, a, b)
      },
    ),
  }
}

///|
/// The edges between the same ports as `e`, by key.
fn Document::siblings(self : Document, e : Edge) -> Array[UInt64] {
  let a = self.links.get(e.from.node).unwrap_or([])
  let b = self.links.get(e.to.node).unwrap_or([])
  (if a.length() < b.length() { a } else { b }).filter(k => {
    self.edges[k].0.joins(e)
  })
}
