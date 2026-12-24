///|
pub(all) struct PanelPolicy {
  close : Bool
  zoom : Bool
  hidden : Bool
}

///|
fn DockNode::visible(self : DockNode, hidden : (String) -> Bool) -> DockNode {
  match self {
    Tabs(id, tabs, active) => {
      let tabs = tabs.filter(t => !hidden(t))
      let keep = active is Some(t) && tabs.contains(t)
      Tabs(id, tabs, if keep { active } else { tabs.get(0) })
    }
    // A leading dot separates app split IDs from the three display dividers.
    Split(id, axis, r, a, b) =>
      Split("." + id, axis, r, a.visible(hidden), b.visible(hidden))
  }
}

///|
fn DockState::display(
  self : DockState,
  r : @nb.Rect,
  narrow : Bool,
  hidden : (String) -> Bool,
) -> DockNode {
  let mut tree = self.layout.root().visible(hidden)
  if self.zoomed is Some(group) {
    let mut found : DockNode? = None
    for t in self.layout.trees() {
      t
      .visible(hidden)
      .visit((id, tabs, a) => {
        if id == group && a is Some(_) {
          found = Some(Tabs(id, tabs, a))
        }
      })
    }
    if found is Some(t) {
      return t
    }
  }
  if narrow {
    let all = []
    let mut first = ""
    let mut active = None
    tree.visit((id, tabs, a) => {
      if first == "" {
        first = id
      }
      all.append(tabs)
      if active is None {
        active = a
      }
    })
    if self.selected is Some(tab) && all.contains(tab) {
      active = Some(tab)
    }
    tree.visit((id, tabs, _) => {
      if active is Some(t) && tabs.contains(t) {
        first = id
      }
    })
    return Tabs(first, all, active)
  }
  let size = (k : Edge) => {
    match self.layout.edge(k) {
      Some({ open: true, size, .. }) => size
      _ => 0.0
    }
  }
  let left = size(Left)
  let right = size(Right)
  let span = (r.w.to_double() - 14.0).max(1.0)
  let width = if left > 0 && right > 0 { (span - 14.0).max(0.0) } else { span }
  let scale = (width * 0.6 / (left + right).max(1.0)).min(1.0)
  for (k, name) in edges {
    guard self.layout.edge(k) is Some({ open: true, root, size, }) else {
      continue
    }
    let panel = root.visible(hidden)
    let axis : SplitAxis = if k == Bottom { Vertical } else { Horizontal }
    let ratio = match k {
      Left => size * scale / (width - right * scale).max(1.0)
      Right => size * scale / span
      Bottom => (size / (r.h.to_double() - 14).max(1.0)).min(0.6)
    }
    tree = if k == Left {
      Split(name, axis, ratio, panel, tree)
    } else {
      Split(name, axis, 1 - ratio, tree, panel)
    }
  }
  tree
}
