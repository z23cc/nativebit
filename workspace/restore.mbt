///|
fn collect_ids(node : @dock.DockNode, ids : Array[String]) -> Unit {
  match node {
    Split(_, _, _, first, second) => {
      collect_ids(first, ids)
      collect_ids(second, ids)
    }
    Tabs(_, tabs, _) =>
      for tab in tabs {
        ids.push(tab)
      }
  }
}

///|
fn keep_registered(
  node : @dock.DockNode,
  registered : Set[String],
  retained : Set[String],
) -> @dock.DockNode {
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
fn append_to_first_group(
  node : @dock.DockNode,
  extra : Array[String],
) -> @dock.DockNode {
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
pub fn WorkspaceSnapshot::restore(
  saved : WorkspaceSnapshot,
  defaults : WorkspaceSnapshot,
) -> WorkspaceSnapshot {
  let current : Array[String] = []
  collect_ids(defaults.dock.root(), current)
  let registered : Set[String] = Set::from_array(current)
  let retained : Set[String] = Set([])
  let filtered = keep_registered(saved.dock.root(), registered, retained)
  let extra = current.filter(tab => !retained.contains(tab))
  let layout = @dock.DockLayout::new(append_to_first_group(filtered, extra)) catch {
    _ => return defaults
  }
  WorkspaceSnapshot::new(layout, saved.window)
}
