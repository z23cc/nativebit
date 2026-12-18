///|
/// Capture the focus restore chain before a layer commit releases or retires anything.
///
/// The chain is the focused node followed by the saved target of each enclosing layer's
/// restore scope, innermost first: focus in B (opened from A, opened from main button M)
/// gives `[b1, a1, M]`. A commit that removes or retires the layers holding the head of
/// the chain loses those records before a newly opened layer can inherit them, so callers
/// take this snapshot first: `element::Runtime` right before `reconcile`, the Signal layer
/// stack before its first dispose. `finish_layer_handoff` consumes it.
pub fn Scene::begin_layer_handoff(self : Scene) -> Unit {
  guard self.cold is Some(scold) && scold.has_layer_stack else { return }
  scold.handoff_chain.clear()
  let mut cur = self.focused_node
  let limit = scold.layers.length() + 1
  while scold.handoff_chain.length() < limit && self.is_valid(cur) {
    scold.handoff_chain.push(cur)
    if self.layer_index_of(cur) <= 0 {
      break
    }
    // The innermost restore scope enclosing `cur`: scopes are recorded in open order, so
    // the last enclosing record is the deepest one.
    let mut saved = StableId::invalid()
    for pair in scold.restore_scopes {
      let (sid, target) = pair
      if self.is_valid(sid) && self.is_slot_in_subtree(cur.idx, sid.idx) {
        saved = target
      }
    }
    cur = saved
  }
}

///|
/// Whether `id` can still take focus once the commit settles: alive, and in no layer that
/// is exiting.
fn Scene::survives_layer_handoff(self : Scene, id : StableId) -> Bool {
  guard self.is_valid(id) else { return false }
  guard self.cold is Some(scold) && scold.has_layer_stack else { return true }
  let li = self.layer_index_of(id)
  li >= 0 && (scold.layers[li].flags & layer_flag_exiting) == 0U
}

///|
/// Retarget restore records that point at a node the commit took away.
///
/// A layer opened in the same commit that retires the focused layer records the old focus
/// as its restore target, but that node is gone or exiting. The record inherits the next
/// surviving target down the captured chain instead, so closing the new layer returns to
/// where the retired layer would have. A truly nested open keeps its target: the head of
/// the chain still survives. Clears the snapshot.
fn Scene::finish_layer_handoff(self : Scene, scold : SceneColdState) -> Unit {
  let chain = scold.handoff_chain
  if chain.is_empty() {
    return
  }
  for i = 0; i < scold.restore_scopes.length(); i = i + 1 {
    let (sid, target) = scold.restore_scopes[i]
    let mut at = -1
    for j = 0; j < chain.length(); j = j + 1 {
      if chain[j] == target {
        at = j
        break
      }
    }
    if at < 0 || self.survives_layer_handoff(target) {
      continue
    }
    for j = at + 1; j < chain.length(); j = j + 1 {
      if self.survives_layer_handoff(chain[j]) {
        scold.restore_scopes[i] = (sid, chain[j])
        break
      }
    }
  }
  chain.clear()
}
