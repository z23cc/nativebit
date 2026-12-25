///|
struct TabGroups {
  owner : (UInt64) -> UInt64?
  header : (UInt64) -> (String, Bool)
  toggle : (UInt64) -> Unit
  on_move : (Array[UInt64], Int32, UInt64?) -> Unit
}

///|
/// Members are contiguous. Header keys are unique and disjoint from tab keys.
/// The header returns name and folded state. Move receives tab keys in order,
/// the insertion index after removing them, and the destination group.
pub fn TabGroups::new(
  owner : (UInt64) -> UInt64?,
  header : (UInt64) -> (String, Bool),
  toggle : (UInt64) -> Unit,
  on_move : (Array[UInt64], Int32, UInt64?) -> Unit,
) -> TabGroups {
  { owner, header, toggle, on_move, }
}

///|
fn TabGroups::project(
  self : TabGroups,
  tabs : Array[StripTab],
  rtl : Bool,
) -> Array[StripTab] {
  let out = []
  let mut previous = None
  for tab in tabs {
    let group = (self.owner)(tab.key)
    if group is Some(id) {
      let (name, folded) = (self.header)(id)
      if previous != group {
        let arrow = if !folded { "▾ " } else if rtl { "◂ " } else { "▸ " }
        out.push(StripTab::new(id, arrow + name, closable=false))
      }
      previous = group
      if folded {
        continue
      }
    } else {
      previous = None
    }
    out.push(tab)
  }
  out
}

///|
fn TabGroups::move_to(
  self : TabGroups,
  tabs : Array[StripTab],
  visible : Array[StripTab],
  from : Int32,
  to : Int32,
) -> Unit {
  let key = visible[from].key
  let group = !tabs.any(t => t.key == key)
  let right = to > from
  let sources = tabs
    .filter(t => {
      if group {
        (self.owner)(t.key) == Some(key)
      } else {
        t.key == key
      }
    })
    .map(t => t.key)
  guard !sources.is_empty() && from != to && !visible[from].disabled else {
    return
  }
  let rest = tabs.filter(t => !sources.contains(t.key))
  let mut dest = to
  if group {
    while dest < visible.length() &&
          dest >= 0 &&
          sources.contains(visible[dest].key) {
      dest = dest + (if right { 1 } else { -1 })
    }
  }
  guard dest >= 0 && dest < visible.length() else {
    if !group && right && (self.owner)(key) is Some(_) {
      (self.on_move)(sources, rest.length(), None)
    }
    return
  }
  let target = visible[dest].key
  let index = rest.search_by(t => t.key == target)
  let owner = if index is None { Some(target) } else { (self.owner)(target) }
  // A block cannot split another block. Cross the entire neighbouring group.
  if group || index is None {
    let same = (t : StripTab) => {
      if owner is Some(_) {
        (self.owner)(t.key) == owner
      } else {
        t.key == target
      }
    }
    guard rest.search_by(same) is Some(start) else { return }
    let at = if right && group {
      start + rest.filter(same).length()
    } else {
      start
    }
    (self.on_move)(
      sources,
      at,
      if group {
        Some(key)
      } else if right {
        owner
      } else {
        None
      },
    )
  } else {
    (self.on_move)(sources, index.unwrap() + (if right { 1 } else { 0 }), owner)
  }
}
