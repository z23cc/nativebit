///|
#derive(Eq, Debug)
pub(all) enum TreeCheck {
  Off
  On
  Mixed
}

///|
struct TreeOptions {
  checks : ((UInt64) -> TreeCheck, (UInt64) -> Unit)?
  content : ((
    @signal.Scope,
    @signal.NodeHandle,
    () -> UInt64,
    () -> Bool,
    () -> Bool,
    () -> Bool,
  ) -> Unit)?
}

///|
/// Use `Palette::text_selected` for text on the selected row.
/// Content follows the mounted slot. Read key, selected, active and enabled inside bindings.
pub fn TreeOptions::new(
  checks? : ((UInt64) -> TreeCheck, (UInt64) -> Unit),
  content? : (
    @signal.Scope,
    @signal.NodeHandle,
    () -> UInt64,
    () -> Bool,
    () -> Bool,
    () -> Bool,
  ) -> Unit,
) -> TreeOptions {
  { checks, content, }
}

///|
/// Include hidden descendants. Disabled rows keep their own state and count toward their parent.
pub fn tree_toggle_checks(
  items : Array[TreeItem],
  state : (UInt64) -> TreeCheck,
  key : UInt64,
) -> Map[UInt64, TreeCheck] {
  let layout = tree_layout(items)
  let at = tree_find_in(layout, key)
  let out = Map([])
  for it in items {
    out[it.key] = state(it.key)
  }
  guard at >= 0 && tree_enabled(items, at) else { return out }
  let leaves : Array[UInt64] = []
  let parents = Array::make(items.length(), -1)
  let stack = Array::make(items.length(), -1)
  let mut inside = false
  for i, it in items {
    let d = layout.depths[i]
    if d > 0 {
      parents[i] = stack[d - 1]
    }
    stack[d] = i
    inside = i == at || (inside && d > layout.depths[at])
    if inside &&
      tree_enabled(items, i) &&
      (i + 1 == items.length() || layout.depths[i + 1] <= d) {
      leaves.push(it.key)
    }
  }
  guard !leaves.is_empty() else { return out }
  let next : TreeCheck = if leaves.all(k => out[k] == On) { Off } else { On }
  for k in leaves {
    out[k] = next
  }
  let children : Array[TreeCheck?] = Array::make(items.length(), None)
  for i = items.length() - 1; i >= 0; i = i - 1 {
    let k = items[i].key
    if children[i] is Some(v) && tree_enabled(items, i) {
      out[k] = v
    }
    let p = parents[i]
    if p >= 0 {
      children[p] = Some(
        if children[p] is Some(old) && old != out[k] {
          Mixed
        } else {
          out[k]
        },
      )
    }
  }
  out
}

///|
fn TreeOptions::toggle(
  self : TreeOptions,
  items : Array[TreeItem],
  layout : TreeLayout,
  key : UInt64,
) -> Unit {
  let i = tree_find_in(layout, key)
  if self.checks is Some((_, change)) &&
    i >= 0 &&
    layout.pos[i] >= 0 &&
    tree_enabled(items, i) {
    change(key)
  }
}
