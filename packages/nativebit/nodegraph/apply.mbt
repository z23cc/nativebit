///|
/// The document after `edit`. It raises `Stale` when something the edit says or its plan relied on is
/// no longer so: a node or edge it changes is not as it was, a node it removes has got another edge
/// or child, a group it moves holds other nodes. An edit that would break a rule of the document
/// raises that rule, a port that has been filled since for example, and so does one the app's
/// `connects` refuses now. The document is as it was then.
pub fn Document::apply(self : Document, edit : Edit) -> Document raise Problem {
  for item in edit.read {
    let (group, inside) = item
    if self.inside.get(group).unwrap_or([]) != inside {
      raise Stale(group)
    }
  }
  for c in edit.nodes {
    if c is { before: Some(a), after: Some(b), } && a.key != b.key {
      raise Renamed(b.key)
    }
  }
  for c in edit.edges {
    if c is { before: Some(a), after: Some(b), } && a.key != b.key {
      raise Renamed(b.key)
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
    node_grid: self.node_grid.update(node_out, node_in),
  }
  let next = next.nest(edit)
  next.check(self, edit)
  let next = next.place(self, edit, edge_out, node_out, node_in)
  for ends in edit.asks {
    if (self.rules.connects)(self, ends.0, ends.1) is Some(reason) {
      raise Refused(reason)
    }
  }
  next
}

///|
/// Finds again how deep the groups lie that `edit` has put elsewhere, and all in them, and with it
/// the order of the nodes.
fn Document::nest(self : Document, edit : Edit) -> Document raise Problem {
  let moved = []
  let mut depths = self.depths
  let mut same = true
  for c in edit.nodes {
    if c is { before: Some(a), after: Some(b), } &&
      a.parent == b.parent &&
      a.group == b.group {
      continue
    }
    if c is { before: None, after: None, } {
      continue
    }
    let key = match c {
      { after: Some(n), .. } | { before: Some(n), .. } => n.key
      _ => continue
    }
    self.check_parent(key)
    same = same &&
      c
      is {
        before: Some({ group: false, .. }),
        after: Some({ group: false, .. }),
      }
    depths = depths.remove(key)
    if c.after is Some({ group: true, .. }) {
      moved.push(key)
    }
  }
  if same {
    return self
  }
  // The depth of each of them, -1 while the way up from another goes through it.
  let found : Map[UInt64, Int32?] = Map([])
  let left = moved.copy()
  while left.pop() is Some(k) {
    if !found.contains(k) {
      found[k] = None
      for i in self.inside.get(k).unwrap_or([]) {
        if self.nodes[i].group {
          left.push(i)
        }
      }
    }
  }
  for k in [..moved, ..found.keys()] {
    let way = []
    let mut at = Some(k)
    let mut depth = -1
    while at is Some(g) {
      match found.get(g) {
        None => {
          depth = depths[g]
          break
        }
        Some(Some(-1)) => raise Parent(g)
        Some(Some(d)) => {
          depth = d
          break
        }
        Some(None) => {
          found[g] = Some(-1)
          way.push(g)
          at = self.nodes[g].parent
        }
      }
    }
    while way.pop() is Some(g) {
      depth += 1
      found[g] = Some(depth)
      depths = depths.insert(g, depth)
    }
  }
  let next = { ..self, depths, }
  let order = Array(capacity=self.nodes.length())
  self.nodes.each((_, n) => order.push(next.rank(n)))
  order.sort()
  { ..next, order, }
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
      (Some(a), Some(b)) => if a.ports != b.ports { touched[a.key] = () }
      (Some(n), None) | (None, Some(n)) => touched[n.key] = ()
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
/// Checks that a node with others in it is a group, and that its own parent is one.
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
  if node.parent is Some(k) {
    guard self.nodes.get(k) is Some(p) else { raise Missing(k) }
    if !p.group {
      raise Parent(key)
    }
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
/// beside an edge it added or took away, and with them the extent.
fn Document::place(
  self : Document,
  old : Document,
  edit : Edit,
  out : Array[Spot],
  node_out : Array[Spot],
  node_in : Array[Spot],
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
  let next = { ..self, edges, edge_grid: old.edge_grid.update(out, into), }
  let around = (all : Box?, at : Box) => {
    match all {
      Some(b) => Some(b.join(at))
      None => Some(at)
    }
  }
  // Only what was at the border can make it smaller.
  let shrinks = old.extent is Some(e) &&
    [..node_out, ..out].any(s => {
      s.at.x0 <= e.x0 || s.at.y0 <= e.y0 || s.at.x1 >= e.x1 || s.at.y1 >= e.y1
    })
  let extent = if shrinks {
    let all = self.nodes.fold(init=None, (all, _, n) => around(all, n.spot().at))
    edges.fold(init=all, (all, _, e) => around(all, e.1.at))
  } else {
    [..node_in, ..into].fold(init=old.extent, (all, s) => around(all, s.at))
  }
  { ..next, extent, }
}
