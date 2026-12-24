///|
/// The document after `edit`. It raises `Stale` when something the edit says or its plan relied on is
/// no longer so: a node or edge it changes is not as it was, a node it removes has got another edge
/// or child, a group it moves holds other nodes. An edit that would break a rule of the document
/// raises that rule, a port that has been filled since for example. The document is as it was then.
pub fn Document::apply(self : Document, edit : Edit) -> Document raise Problem {
  for item in edit.read {
    let (group, inside) = item
    if self.inside.get(group).unwrap_or([]) != inside {
      raise Stale(group)
    }
  }
  let mut nodes = self.nodes
  let mut edges = self.edges
  // Everything out, then everything in, so that the order of the changes does not matter.
  let node_out = []
  let node_in = []
  let child_out = []
  let child_in = []
  for c in edit.nodes {
    if c.before is Some(n) {
      guard nodes.get(n.key) == Some(n) else { raise Stale(n.key) }
      nodes = nodes.remove(n.key)
      node_out.push(n.spot())
      if n.parent is Some(p) {
        child_out.push((p, n.key))
      }
    }
  }
  for c in edit.nodes {
    if c.after is Some(n) {
      guard nodes.get(n.key) is None else { raise Duplicate(n.key) }
      n.check()
      nodes = nodes.insert(n.key, n)
      node_in.push(n.spot())
      if n.parent is Some(p) {
        child_in.push((p, n.key))
      }
    }
  }
  let link_out = []
  let link_in = []
  let ends = (e : Edge) => {
    if e.from.node == e.to.node {
      [e.from.node]
    } else {
      [e.from.node, e.to.node]
    }
  }
  let edge_out = []
  let nowhere : Spot = { key: 0UL, at: { x0: 0, y0: 0, x1: 0, y1: 0, }, }
  for c in edit.edges {
    if c.before is Some(e) {
      guard edges.get(e.key) is Some((now, spot)) && now == e else {
        raise Stale(e.key)
      }
      edges = edges.remove(e.key)
      edge_out.push(spot)
      for n in ends(e) {
        link_out.push((n, e.key))
      }
    }
  }
  for c in edit.edges {
    if c.after is Some(e) {
      guard edges.get(e.key) is None else { raise Duplicate(e.key) }
      edges = edges.insert(e.key, (e, nowhere))
      for n in ends(e) {
        link_in.push((n, e.key))
      }
    }
  }
  let next : Document = {
    ..self,
    nodes,
    edges,
    links: regroup(self.links, link_out, link_in, k => k),
    inside: regroup(self.inside, child_out, child_in, k => k),
    order: self.reorder(edit, nodes),
    node_grid: self.node_grid.update(node_out, node_in),
    extent: if edit.nodes.is_empty() {
      self.extent
    } else {
      nodes.fold(init=None, (all : Box?, _, n) => {
        match all {
          Some(b) => Some(b.join(n.spot().at))
          None => Some(n.spot().at)
        }
      })
    },
  }
  next.check(self, edit)
  next.place(self, edit, edge_out)
}

///|
fn Document::reorder(
  self : Document,
  edit : Edit,
  nodes : @hashmap.HashMap[UInt64, Node],
) -> Array[UInt64] {
  let added = []
  let mut fewer = false
  for c in edit.nodes {
    match (c.before, c.after) {
      (Some(a), Some(b)) if a.key == b.key => ()
      (before, after) => {
        fewer = fewer || before is Some(_)
        if after is Some(n) {
          added.push(n.key)
        }
      }
    }
  }
  if !fewer && added.is_empty() {
    return self.order
  }
  let order = self.order.filter(k => nodes.contains(k))
  // A key that was removed and added again under another change is there already.
  for k in added {
    if !self.nodes.contains(k) {
      order.push(k)
    }
  }
  order.sort()
  order
}

///|
/// Checks this document, `edit` after `old`, where the edit has been.
fn Document::check(
  self : Document,
  old : Document,
  edit : Edit,
) -> Unit raise Problem {
  let touched : Map[UInt64, Unit] = Map([])
  for c in edit.nodes {
    match (c.before, c.after) {
      (Some(a), Some(b)) => {
        if a.key != b.key || a.ports != b.ports {
          touched[a.key] = ()
          touched[b.key] = ()
        }
        if a.key != b.key || a.parent != b.parent || a.group != b.group {
          self.check_parent(a.key)
          self.check_parent(b.key)
        }
      }
      (Some(n), None) | (None, Some(n)) => {
        touched[n.key] = ()
        self.check_parent(n.key)
      }
      (None, None) => ()
    }
  }
  let starts = []
  for c in edit.edges {
    if c.before is Some(e) {
      touched[e.from.node] = ()
      touched[e.to.node] = ()
    }
    if c.after is Some(e) {
      touched[e.from.node] = ()
      touched[e.to.node] = ()
      if !(c.before is Some(b) && b.joins(e)) {
        starts.push(e.from.node)
      }
    }
  }
  for key, _ in touched {
    self.check_links(old, key)
  }
  if !self.rules.cycles {
    self.check_cycles(starts)
  }
}

///|
fn Document::check_parent(self : Document, key : UInt64) -> Unit raise Problem {
  let inside = self.inside.get(key) is Some(_)
  guard self.nodes.get(key) is Some(node) else {
    if inside {
      raise Stale(key)
    }
    return
  }
  if inside && !node.group {
    raise Parent(key)
  }
  let mut at = node.parent
  let mut steps = 0
  while at is Some(k) {
    guard self.nodes.get(k) is Some(p) else { raise Missing(k) }
    steps += 1
    if !p.group || k == key || steps > self.order.length() {
      raise Parent(key)
    }
    at = p.parent
  }
}

///|
/// Checks the edges at the node `key`.
fn Document::check_links(
  self : Document,
  old : Document,
  key : UInt64,
) -> Unit raise Problem {
  let links = self.links.get(key).unwrap_or([])
  guard self.nodes.get(key) is Some(node) else {
    if links.is_empty() {
      return
    }
    raise if old.nodes.contains(key) { Stale(key) } else { Missing(key) }
  }
  let count : Map[UInt64, Int32] = Map([])
  let pairs : Map[(UInt64, End), Unit] = Map([])
  let port = (e : Edge, end : End, input : Bool) => {
    guard node.port(end.port) is Some(p) else { raise Missing(end.port) }
    if p.input != input {
      raise Direction(e.key)
    }
    let n = count.get(p.key).unwrap_or(0) + 1
    count[p.key] = n
    if p.max > 0 && n > p.max {
      raise Full(key, p.key)
    }
  }
  for k in links {
    let e = self.edges[k].0
    if e.from.node == e.to.node && !self.rules.loops {
      raise Loop(k)
    }
    // Direction first, for an edge drawn the wrong way round.
    if e.from.node == key {
      port(e, e.from, false)
    }
    if e.to.node == key {
      port(e, e.to, true)
      if !self.rules.duplicates {
        if pairs.contains((e.to.port, e.from)) {
          raise Twice(k)
        }
        pairs[(e.to.port, e.from)] = ()
      }
    }
    if self.nodes.get(e.from.node) is Some(a) &&
      self.nodes.get(e.to.node) is Some(b) &&
      a.port(e.from.port) is Some(p) &&
      b.port(e.to.port) is Some(q) &&
      p.kind != q.kind {
      raise Kind(k)
    }
  }
}

///|
/// Follows the edges from `starts` and raises the first that comes back to a node it is still in.
fn Document::check_cycles(
  self : Document,
  starts : Array[UInt64],
) -> Unit raise Problem {
  // `true` while the way goes through the node.
  let open : Map[UInt64, Bool] = Map([])
  let way : Array[(UInt64, Array[UInt64], Ref[Int32])] = []
  let enter = (n : UInt64) => {
    open[n] = true
    way.push((n, self.links.get(n).unwrap_or([]), Ref(0)))
  }
  for start in starts {
    if open.contains(start) {
      continue
    }
    enter(start)
    while way.last() is Some((node, links, at)) {
      if at.val == links.length() {
        open[node] = false
        way.pop() |> ignore
        continue
      }
      let k = links[at.val]
      at.val += 1
      let e = self.edges[k].0
      if e.from.node != node || e.to.node == node {
        continue
      }
      match open.get(e.to.node) {
        Some(true) => raise Cycle(k)
        Some(false) => ()
        None => enter(e.to.node)
      }
    }
  }
}

///|
/// Finds the routes again of the edges that `edit` changed, of those at nodes it moved, and of those
/// beside an edge it added or took away.
fn Document::place(
  self : Document,
  old : Document,
  edit : Edit,
  out : Array[Spot],
) -> Document raise Problem {
  let again : Map[UInt64, Unit] = Map([])
  for c in edit.nodes {
    if c.after is Some(n) &&
      !(c.before is Some(b) &&
      b.x == n.x &&
      b.y == n.y &&
      b.w == n.w &&
      b.h == n.h &&
      b.ports == n.ports) {
      for k in self.links.get(n.key).unwrap_or([]) {
        again[k] = ()
      }
    }
  }
  for c in edit.edges {
    if c.after is Some(e) {
      again[e.key] = ()
    }
    if self.rules.duplicates {
      for e in [c.before, c.after] {
        if e is Some(e) {
          for k in self.siblings(e) {
            again[k] = ()
          }
        }
      }
    }
  }
  let fresh : Map[UInt64, Unit] = Map([])
  for c in edit.edges {
    if c.after is Some(e) {
      fresh[e.key] = ()
    }
  }
  let into = []
  let mut edges = self.edges
  for k, _ in again {
    let (e, before) = self.edges[k]
    if !fresh.contains(k) {
      out.push(before)
    }
    let near = (v : Double) => v >= -4 * Limit && v <= 4 * Limit
    guard self.run(e).bounds() is Some(at) &&
      near(at.x0) &&
      near(at.y0) &&
      near(at.x1) &&
      near(at.y1) else {
      raise Bounds(k)
    }
    let spot : Spot = { key: k, at, }
    into.push(spot)
    edges = edges.insert(k, (e, spot))
  }
  { ..self, edges, edge_grid: old.edge_grid.update(out, into), }
}
