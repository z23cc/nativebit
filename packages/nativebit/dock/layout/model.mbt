///|
/// Horizontal places the first pane on the left. Vertical places it above the second.
#derive(Eq, Debug)
pub(all) enum SplitAxis {
  Horizontal
  Vertical
}

///|
#derive(Eq, Debug)
pub(all) enum DockNode {
  Split(String, SplitAxis, Double, DockNode, DockNode)
  Tabs(String, Array[String], String?)
}

///|
#derive(Debug)
pub suberror DockError {
  InvalidLayout(String)
  UnknownTab(String)
  UnknownGroup(String)
  UnknownSplit(String)
  InvalidIndex(Int32)
  InvalidRatio
}

///|
/// A validated layout. Only snapshots of its tree are exposed to callers.
struct DockLayout {
  tree : DockNode
  edges : Map[Edge, EdgeDock]
}

///|
pub let min_ratio : Double = 0.1

///|
pub let max_ratio : Double = 0.9

///|
let depth_limit : Int32 = 32

///|
fn DockNode::id(self : DockNode) -> String {
  match self {
    Split(id, _, _, _, _) | Tabs(id, _, _) => id
  }
}

///|
fn DockNode::validated_copy(
  self : DockNode,
  node_ids : Set[String],
  tab_ids : Set[String],
  depth : Int32,
) -> DockNode raise DockError {
  guard depth <= depth_limit else { raise InvalidLayout("tree is too deep") }
  let id = self.id()
  guard id != "" && !node_ids.contains(id) else {
    raise InvalidLayout("invalid or duplicate node ID: \{id}")
  }
  node_ids.insert(id)
  match self {
    Split(_, axis, ratio, first, second) => {
      guard ratio >= min_ratio && ratio <= max_ratio else { raise InvalidRatio }
      Split(
        id,
        axis,
        ratio,
        first.validated_copy(node_ids, tab_ids, depth + 1),
        second.validated_copy(node_ids, tab_ids, depth + 1),
      )
    }
    Tabs(_, tabs, active) => {
      for tab in tabs {
        guard tab != "" && !tab_ids.contains(tab) else {
          raise InvalidLayout("invalid or duplicate tab ID: \{tab}")
        }
        tab_ids.insert(tab)
      }
      let valid = match active {
        None => tabs.is_empty()
        Some(tab) => tabs.contains(tab)
      }
      guard valid else { raise InvalidLayout("invalid active tab in \{id}") }
      Tabs(id, tabs.copy(), active)
    }
  }
}

///|
pub fn DockLayout::new(root : DockNode) -> DockLayout raise DockError {
  validate(root, Map([]))
}

///|
fn DockNode::snapshot(self : DockNode) -> DockNode {
  match self {
    Split(id, axis, ratio, first, second) =>
      Split(id, axis, ratio, first.snapshot(), second.snapshot())
    Tabs(id, tabs, active) => Tabs(id, tabs.copy(), active)
  }
}

///|
pub fn DockLayout::root(self : DockLayout) -> DockNode {
  self.tree.snapshot()
}

///|
fn DockNode::rewrite(
  self : DockNode,
  change : (DockNode) -> DockNode? raise DockError,
) -> DockNode? raise DockError {
  if change(self) is Some(next) {
    return Some(next)
  }
  match self {
    Tabs(_, _, _) => None
    Split(id, axis, ratio, first, second) =>
      if first.rewrite(change) is Some(next) {
        Some(Split(id, axis, ratio, next, second))
      } else if second.rewrite(change) is Some(next) {
        Some(Split(id, axis, ratio, first, next))
      } else {
        None
      }
  }
}

///|
pub(all) enum Placement {
  At(String, Int32)
  Join(String)
  Beside(String, SplitAxis, Bool)
  ToEdge(Edge)
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum Edge {
  Left
  Right
  Bottom
}

///|
#derive(Eq, Debug)
pub struct EdgeDock {
  root : DockNode
  size : Double
  open : Bool
}

///|
fn validate(
  tree : DockNode,
  edges : Map[Edge, EdgeDock],
) -> DockLayout raise DockError {
  let ids = Set([])
  let tabs = Set([])
  let tree = tree.validated_copy(ids, tabs, 1)
  let copy = Map([])
  for k, v in edges {
    guard v.size.is_finite() && v.size >= 96 && v.size <= 1000000 else {
      raise InvalidLayout("invalid dock size")
    }
    copy[k] = { ..v, root: v.root.validated_copy(ids, tabs, 1), }
  }
  { tree, edges: copy, }
}

///|
pub fn DockLayout::edge(self : DockLayout, k : Edge) -> EdgeDock? {
  self.edges.get(k).map(v => { ..v, root: v.root.snapshot(), })
}

///|
pub fn DockLayout::set_edge(
  self : DockLayout,
  k : Edge,
  open? : Bool,
  size? : Double,
) -> DockLayout raise DockError {
  guard self.edges.get(k) is Some(v) else {
    raise InvalidLayout("missing edge")
  }
  let edges = self.edges.copy()
  edges[k] = {
    ..v,
    open: open.unwrap_or(v.open),
    size: size.unwrap_or(v.size),
  }
  validate(self.tree, edges)
}

///|
fn DockLayout::change(
  self : DockLayout,
  f : (DockNode) -> DockNode? raise DockError,
) -> DockLayout? raise DockError {
  if self.tree.rewrite(f) is Some(tree) {
    return Some({ ..self, tree, })
  }
  for k, v in self.edges {
    if v.root.rewrite(f) is Some(root) {
      let edges = self.edges.copy()
      edges[k] = { ..v, root, }
      return Some({ ..self, edges, })
    }
  }
  None
}

///|
pub fn DockLayout::select(
  self : DockLayout,
  tab_id : String,
) -> DockLayout raise DockError {
  guard self.change(node => {
      match node {
        Tabs(id, tabs, _) if tabs.contains(tab_id) =>
          Some(Tabs(id, tabs, Some(tab_id)))
        _ => None
      }
    })
    is Some(tree) else {
    raise UnknownTab(tab_id)
  }
  tree
}

///|
pub fn DockLayout::resize(
  self : DockLayout,
  split_id : String,
  ratio : Double,
) -> DockLayout raise DockError {
  guard ratio.is_finite() else { raise InvalidRatio }
  let ratio = ratio.clamp(min=min_ratio, max=max_ratio)
  guard self.change(node => {
      match node {
        Split(id, axis, _, first, second) if id == split_id =>
          Some(Split(id, axis, ratio, first, second))
        _ => None
      }
    })
    is Some(tree) else {
    raise UnknownSplit(split_id)
  }
  tree
}

///|
/// The insertion index addresses the destination after the tab is removed.
pub fn DockLayout::move_tab(
  self : DockLayout,
  tab_id : String,
  group_id : String,
  index : Int32,
) -> DockLayout raise DockError {
  self.drop_tab(tab_id, At(group_id, index))
}

///|
pub fn DockLayout::close(
  self : DockLayout,
  tab : String,
) -> DockLayout raise DockError {
  self.relocate(tab, None)
}

///|
pub fn DockLayout::drop_tab(
  self : DockLayout,
  tab : String,
  to : Placement,
) -> DockLayout raise DockError {
  self.relocate(tab, Some(to))
}

///|
fn DockNode::first(self : DockNode) -> String {
  match self {
    Tabs(id, _, _) => id
    Split(_, _, _, a, _) => a.first()
  }
}

///|
fn DockNode::prune(self : DockNode, source : String) -> DockNode? {
  match self {
    Tabs(id, [], _) if id == source => None
    Split(id, axis, r, a, b) =>
      match (a.prune(source), b.prune(source)) {
        (Some(x), Some(y)) => Some(Split(id, axis, r, x, y))
        (x, None) | (None, x) => x
      }
    _ => Some(self)
  }
}

///|
fn DockLayout::relocate(
  self : DockLayout,
  tab_id : String,
  to : Placement?,
) -> DockLayout raise DockError {
  let mut source = ""
  let mut old = 0
  guard self.change(node => {
      guard node is Tabs(id, tabs, active) && tabs.search(tab_id) is Some(i) else {
        return None
      }
      source = id
      old = i
      let rest = tabs.copy()
      rest.remove(i) |> ignore
      let next = rest.get(i.min(rest.length() - 1))
      Some(Tabs(id, rest, if active == Some(tab_id) { next } else { active }))
    })
    is Some(without_tab) else {
    raise UnknownTab(tab_id)
  }

  let fresh = (prefix : String) => {
    let mut id = prefix
    while self.change(n => if n.id() == id { Some(n) } else { None }) is Some(_) {
      id = id + "+"
    }
    id
  }
  let mut next = without_tab
  let mut same = false
  let dest = match to {
    Some(ToEdge(k)) =>
      if next.edges.get(k) is Some(v) {
        next = next.set_edge(k, open=true)
        Some(Join(v.root.first()))
      } else {
        let edges = next.edges.copy()
        edges[k] = {
          root: Tabs(fresh("group:" + tab_id), [tab_id], Some(tab_id)),
          size: 220,
          open: true,
        }
        next = { ..next, edges, }
        None
      }
    _ => to
  }
  if dest is Some(place) {
    let target = match place {
      At(g, _) | Join(g) | Beside(g, _, _) => g
      ToEdge(_) => raise InvalidLayout("invalid destination")
    }
    guard next.change(n => {
        guard n is Tabs(id, tabs, _) && id == target else { return None }
        if place is Beside(_, axis, before) && !tabs.is_empty() {
          let group = Tabs(fresh("group:" + tab_id), [tab_id], Some(tab_id))
          let (a, b) = if before { (group, n) } else { (n, group) }
          return Some(Split(fresh("split:" + tab_id), axis, 0.5, a, b))
        }
        let index = match place {
          At(_, i) => i
          _ => tabs.length()
        }
        guard index >= 0 && index <= tabs.length() else {
          raise InvalidIndex(index)
        }
        if source == id && (place is Join(_) || index == old) {
          same = true
        }
        let inserted = tabs.copy()
        inserted.insert(index, tab_id)
        Some(Tabs(id, inserted, Some(tab_id)))
      })
      is Some(result) else {
      raise UnknownGroup(target)
    }
    if same {
      if to is Some(ToEdge(k)) {
        return self.set_edge(k, open=true)
      }
      return self
    }
    next = result
  }
  let edges = Map([])
  for k, v in next.edges {
    if v.root.prune(source) is Some(root) {
      edges[k] = { ..v, root, }
    }
  }
  validate(next.tree.prune(source).unwrap_or(Tabs(source, [], None)), edges)
}
