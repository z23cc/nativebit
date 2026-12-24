///|
/// What a user or an app wants to do with a document.
pub(all) enum Action {
  /// Nodes by a distance, with what is in them.
  Move(Array[UInt64], Double, Double)
  /// A node to `(x, y, w, h)`. An app sends it too when the content of a node has grown.
  Resize(UInt64, Double, Double, Double, Double)
  Connect(Edge)
  /// An edge to other ends.
  Reconnect(UInt64, End, End)
  /// Nodes, with what is in them and all their edges, and edges.
  Remove(Array[UInt64], Array[UInt64])
  /// Nodes into a group, or out of all groups. They stay where they are.
  Reparent(Array[UInt64], UInt64?)
}

///|
/// The edit that does `action`, or the reason why it is not possible. It changes nothing: `apply` it.
pub fn Document::plan(self : Document, action : Action) -> Edit raise Problem {
  match action {
    Move(keys, dx, dy) => {
      let read = []
      let nodes = []
      let all = self.with_inside(keys, read)
      if dx != 0 || dy != 0 {
        for n in all {
          let after = { ..n, x: n.x + dx, y: n.y + dy, }
          after.check()
          nodes.push({ before: Some(n), after: Some(after), })
        }
      }
      { nodes, edges: [], read, }
    }
    Resize(key, x, y, w, h) => {
      let n = self.free(key)
      let after = { ..n, x, y, w, h, }
      after.check()
      Edit::new(nodes=change(n, after))
    }
    Connect(e) => {
      let edit = Edit::new(edges=[{ before: None, after: Some(e), }])
      self.allow(edit, e)
      edit
    }
    Reconnect(key, from, to) => {
      guard self.edge(key) is Some(e) else { raise Missing(key) }
      let after = { ..e, from, to, }
      let edit = Edit::new(edges=change(e, after))
      if !edit.is_empty() {
        self.allow(edit, after)
      }
      edit
    }
    Remove(keys, edges) => {
      let nodes = self.with_inside(keys, [])
      let gone : Map[UInt64, Edge] = Map([])
      for k in edges {
        guard self.edge(k) is Some(e) else { raise Missing(k) }
        gone[k] = e
      }
      for n in nodes {
        for e in self.edges_of(n.key) {
          gone[e.key] = e
        }
      }
      Edit::new(
        nodes=nodes.map(n => { before: Some(n), after: None, }),
        edges=gone
          .values()
          .map(e => { before: Some(e), after: None, })
          .to_array(),
      )
    }
    Reparent(keys, parent) => {
      let nodes = []
      let seen : Map[UInt64, Unit] = Map([])
      for k in keys {
        let n = self.free(k)
        if !seen.contains(k) {
          seen[k] = ()
          nodes.append(change(n, { ..n, parent, }))
        }
      }
      let edit = Edit::new(nodes~)
      self.apply(edit) |> ignore
      edit
    }
  }
}

///|
fn[T : Eq] change(before : T, after : T) -> Array[Change[T]] {
  if before == after {
    []
  } else {
    [{ before: Some(before), after: Some(after), }]
  }
}

///|
/// The node, when there is one that is not locked.
fn Document::free(self : Document, key : UInt64) -> Node raise Problem {
  guard self.node(key) is Some(n) else { raise Missing(key) }
  if n.locked {
    raise Locked(key)
  }
  n
}

///|
/// The nodes and all that is in them, each once and none locked. `read` gets what was in each group.
fn Document::with_inside(
  self : Document,
  keys : Array[UInt64],
  read : Array[(UInt64, Array[UInt64])],
) -> Array[Node] raise Problem {
  let seen : Map[UInt64, Unit] = Map([])
  let out = []
  let left = keys.rev()
  while left.pop() is Some(k) {
    if seen.contains(k) {
      continue
    }
    seen[k] = ()
    let n = self.free(k)
    out.push(n)
    if n.group {
      let inside = self.inside.get(k).unwrap_or([])
      read.push((k, inside))
      left.append(inside)
    }
  }
  out
}

///|
/// Checks an edit that brings `e` against the rules of the document, then that of the app.
fn Document::allow(
  self : Document,
  edit : Edit,
  e : Edge,
) -> Unit raise Problem {
  self.apply(edit) |> ignore
  if (self.rules.connects)(self, e.from, e.to) is Some(reason) {
    raise Refused(reason)
  }
}
