///|
/// What a drag shows on top of a document: nodes away from their places, and an edge taken off. Only
/// the widget has a document with one, to draw it and to find what is drawn. Nothing is planned on it.
priv struct Shift {
  keys : Map[UInt64, Unit]
  dx : Double
  dy : Double
  /// The edges with one end at these nodes, and the box around the nodes in their places.
  border : Array[UInt64]
  bounds : Box?
  hides : UInt64?
}

///|
fn Shift::new(doc : Document, nodes : Array[Node], hides? : UInt64) -> Shift {
  let keys = Map([])
  let mut bounds : Box? = None
  for n in nodes {
    keys[n.key] = ()
    let at = n.spot().at
    bounds = Some(bounds.map(b => b.join(at)).unwrap_or(at))
  }
  let border = []
  for n in nodes {
    for k in doc.links.get(n.key).unwrap_or([]) {
      let e = doc.edges[k].0
      if !(keys.contains(e.from.node) && keys.contains(e.to.node)) {
        border.push(k)
      }
    }
  }
  { keys, dx: 0, dy: 0, border, bounds, hides, }
}

///|
fn Document::shifted(self : Document, by : Shift) -> Document {
  let extent = match (self.extent, by.bounds) {
    (Some(all), Some(b)) => Some(all.join(b.by(by.dx, by.dy)))
    _ => self.extent
  }
  { ..self, extent, shift: Some(by), }
}

///|
fn Box::by(self : Box, dx : Double, dy : Double) -> Box {
  { x0: self.x0 + dx, y0: self.y0 + dy, x1: self.x1 + dx, y1: self.y1 + dy, }
}

///|
/// The node where it is shown.
fn Document::at(self : Document, key : UInt64) -> Node {
  let n = self.nodes[key]
  match self.shift {
    Some(s) if s.keys.contains(key) => { ..n, x: n.x + s.dx, y: n.y + s.dy, }
    _ => n
  }
}

///|
/// The nodes that touch `area`, in the order of the document.
fn Document::nodes_at(self : Document, area : Box) -> Array[Node] {
  let found = []
  let add = (k : UInt64) => found.push(self.rank(self.nodes[k]))
  match self.shift {
    None => self.node_grid.query(area, s => add(s.key))
    Some(by) => {
      self.node_grid.query(area, s => if !by.keys.contains(s.key) { add(s.key) })
      self.node_grid.query(area.by(-by.dx, -by.dy), s => {
        if by.keys.contains(s.key) {
          add(s.key)
        }
      })
    }
  }
  found.sort()
  found.map(at => self.at(at.1))
}

///|
/// The edges whose bounds touch `area`, by key.
fn Document::edges_at(self : Document, area : Box) -> Array[Edge] {
  let keys = []
  match self.shift {
    None => self.edge_grid.query(area, s => keys.push(s.key))
    Some(by) => {
      // Both ends at rest, both moved, or, routed again, one of the two.
      let moved = (k : UInt64) => {
        let e = self.edges[k].0
        (by.keys.contains(e.from.node), by.keys.contains(e.to.node))
      }
      self.edge_grid.query(area, s => {
        if moved(s.key) is (false, false) && by.hides != Some(s.key) {
          keys.push(s.key)
        }
      })
      if !by.keys.is_empty() {
        self.edge_grid.query(area.by(-by.dx, -by.dy), s => {
          if moved(s.key) is (true, true) {
            keys.push(s.key)
          }
        })
      }
      for k in by.border {
        if self.run(self.edges[k].0).bounds() is Some(b) && b.meets(area) {
          keys.push(k)
        }
      }
    }
  }
  keys.sort()
  keys.map(k => self.edges[k].0)
}
