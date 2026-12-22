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
  { tree: root.validated_copy(Set([]), Set([]), 1), }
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
pub fn DockLayout::select(
  self : DockLayout,
  tab_id : String,
) -> DockLayout raise DockError {
  guard self.tree.rewrite(node => {
      match node {
        Tabs(id, tabs, _) if tabs.contains(tab_id) =>
          Some(Tabs(id, tabs, Some(tab_id)))
        _ => None
      }
    })
    is Some(tree) else {
    raise UnknownTab(tab_id)
  }
  { tree, }
}

///|
pub fn DockLayout::resize(
  self : DockLayout,
  split_id : String,
  ratio : Double,
) -> DockLayout raise DockError {
  guard !ratio.is_nan() && !ratio.is_inf() else { raise InvalidRatio }
  let ratio = ratio.clamp(min=min_ratio, max=max_ratio)
  guard self.tree.rewrite(node => {
      match node {
        Split(id, axis, _, first, second) if id == split_id =>
          Some(Split(id, axis, ratio, first, second))
        _ => None
      }
    })
    is Some(tree) else {
    raise UnknownSplit(split_id)
  }
  { tree, }
}

///|
/// The insertion index addresses the destination after the tab is removed.
pub fn DockLayout::move_tab(
  self : DockLayout,
  tab_id : String,
  group_id : String,
  index : Int32,
) -> DockLayout raise DockError {
  guard self.tree.rewrite(node => {
      match node {
        Tabs(id, tabs, active) =>
          match tabs.search(tab_id) {
            None => None
            Some(old_index) => {
              let remaining = tabs.copy()
              ignore(remaining.remove(old_index))
              let active = if active == Some(tab_id) {
                remaining.get(old_index.min(remaining.length() - 1))
              } else {
                active
              }
              Some(Tabs(id, remaining, active))
            }
          }
        _ => None
      }
    })
    is Some(without_tab) else {
    raise UnknownTab(tab_id)
  }
  guard without_tab.rewrite(node => {
      match node {
        Tabs(id, tabs, _) if id == group_id => {
          guard index >= 0 && index <= tabs.length() else {
            raise InvalidIndex(index)
          }
          let inserted = tabs.copy()
          inserted.insert(index, tab_id)
          Some(Tabs(id, inserted, Some(tab_id)))
        }
        _ => None
      }
    })
    is Some(tree) else {
    raise UnknownGroup(group_id)
  }
  { tree, }
}
