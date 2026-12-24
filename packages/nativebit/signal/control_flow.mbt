///|
/// Order-preserving control flow over the retained `Scene`.
///
/// Neither primitive introduces a wrapper node: both own one ordered region of
/// the parent's child list (`NodeHandle::reserve_slot`) and swap only the ids
/// inside it. A toggle therefore lands in its exact sibling position and leaves
/// every static sibling's `StableId` untouched.
///
/// Every `build` runs inside `Graph::untrack`. Without that barrier, a signal
/// the branch reads while building would attach to the control flow effect, and
/// the next write to it would tear the whole branch down and rebuild it instead
/// of updating one bound field.

///|
/// Mounts `build`'s subtree in `parent`'s next child region while `cond` holds.
///
/// `cond` is read tracked, `build` untracked. Toggling the condition disposes
/// the branch scope, which releases its subscriptions and its `Scene` nodes in
/// one cascade; an unchanged condition does nothing at all.
pub fn show_in(
  owner : Scope,
  parent : NodeHandle,
  cond : () -> Bool,
  build : (Scope) -> NodeHandle,
) -> Unit {
  let slot = parent.reserve_slot()
  let graph = owner.graph()
  // One-element cells: the branch is either mounted or it is not.
  let branch : Array[Scope] = []
  let mut mounted = false
  owner.effect(() => {
    // Read `cond` first, so the dependency is recorded even on the run that is
    // about to tear the branch down.
    let want = cond()
    if want == mounted {
      return
    }
    mounted = want
    if want {
      let sc = owner.child()
      let node = graph.untrack(() => build(sc))
      branch.push(sc)
      parent.write_slot(slot, [node.id()]) |> ignore
    } else {
      // Detach before disposing: `replace_children` frees the branch subtree in
      // one pass, and the handle cleanups are guarded, so disposing afterwards
      // only releases subscriptions and scopes.
      for sc in branch {
        sc.depart()
      }
      parent.write_slot(slot, []) |> ignore
      for sc in branch {
        sc.dispose()
      }
      branch.clear()
    }
  })
  owner.on_cleanup(() => {
    for sc in branch {
      sc.dispose()
    }
    branch.clear()
  })
}

///|
/// Keyed list reconciliation in `parent`'s next child region.
///
/// A key that survives keeps its `Scope`, its `StableId` and every binding
/// under it, so a reorder is a child-list relink and a data change is one
/// `Scene::set_*`. Keys that leave are detached with the surviving list in a
/// single `replace_children` and only then disposed. A repeated key is mounted
/// once and ignored on its later occurrences, because two live nodes can never
/// share one slot in the parent's child list.
pub fn for_each_in(
  owner : Scope,
  parent : NodeHandle,
  keys : () -> Array[UInt64],
  build : (Scope, UInt64) -> NodeHandle,
) -> Unit {
  let slot = parent.reserve_slot()
  let graph = owner.graph()
  let mounted : Map[UInt64, (Scope, @engine.StableId)] = Map([])
  owner.effect(() => {
    let wanted = keys()
    let seen : Map[UInt64, Bool] = Map([])
    let ordered : Array[@engine.StableId] = []
    let leaving : Array[Scope] = []
    for k in wanted {
      if seen.contains(k) {
        continue
      }
      seen[k] = true
      let entry = match mounted.get(k) {
        Some(e) => e
        None => {
          let sc = owner.child()
          let node = graph.untrack(() => build(sc, k))
          let e = (sc, node.id())
          mounted[k] = e
          e
        }
      }
      ordered.push(entry.1)
    }
    let dropped : Array[UInt64] = []
    for k, entry in mounted {
      if !seen.contains(k) {
        dropped.push(k)
        leaving.push(entry.0)
      }
    }
    for k in dropped {
      mounted.remove(k)
    }
    for sc in leaving {
      sc.depart()
    }
    parent.write_slot(slot, ordered) |> ignore
    for sc in leaving {
      sc.dispose()
    }
  })
  owner.on_cleanup(() => {
    for _, entry in mounted {
      entry.0.dispose()
    }
    mounted.clear()
  })
}
