///|
fn keep_registered(
  node : DockNode,
  registered : Set[String],
  retained : Set[String],
) -> DockNode {
  match node {
    Split(id, axis, ratio, first, second) =>
      Split(
        id,
        axis,
        ratio,
        keep_registered(first, registered, retained),
        keep_registered(second, registered, retained),
      )
    Tabs(id, tabs, active) => {
      let available = tabs.filter(fn(tab) {
        if registered.contains(tab) {
          retained.insert(tab)
          true
        } else {
          false
        }
      })
      let selection = match active {
        Some(tab) if registered.contains(tab) => active
        _ => available.get(0)
      }
      Tabs(id, available, selection)
    }
  }
}

///|
fn append_to_first_group(node : DockNode, extra : Array[String]) -> DockNode {
  match node {
    Split(id, axis, ratio, first, second) =>
      Split(id, axis, ratio, append_to_first_group(first, extra), second)
    Tabs(id, tabs, active) => {
      let all = tabs + extra
      Tabs(id, all, if active is Some(_) { active } else { all.get(0) })
    }
  }
}

///|
/// Preserve split ratios, group order and surviving selections. Remove unloaded
/// panels and append new ones in registration order to the first group.
pub fn DockLayout::reconcile_panels(
  self : DockLayout,
  ids : Array[String],
) -> DockLayout raise DockError {
  let registered = Set::from_array(ids)
  guard registered.length() == ids.length() else {
    raise InvalidLayout("duplicate panel ID")
  }
  let retained : Set[String] = Set([])
  let filtered = keep_registered(self.root(), registered, retained)
  let edges = Map([])
  for k, v in self.edges {
    edges[k] = { ..v, root: keep_registered(v.root, registered, retained), }
  }
  let extra = ids.filter(tab => !retained.contains(tab))
  validate(append_to_first_group(filtered, extra), edges)
}
