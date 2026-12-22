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
pub fn WorkspaceSnapshot::restore(
  saved : WorkspaceSnapshot,
  defaults : WorkspaceSnapshot,
) -> WorkspaceSnapshot {
  let current : Array[String] = []
  collect_ids(defaults.dock.root(), current)
  let layout = saved.dock.reconcile_panels(current) catch {
    _ => return defaults
  }
  WorkspaceSnapshot::new(layout, saved.window)
}
