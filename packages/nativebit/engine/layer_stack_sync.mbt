///|
/// Apply an ordered layer stack declared by an incremental frontend (Signal), the
/// counterpart of the arena-driven `sync_cold_after_reconcile` path the Elm runtime uses.
///
/// `root` must be the scene root and its children, in order, are `main` followed by the
/// overlay layer roots. `decls` and `scope_flags` hold one entry per child; entry 0 (main)
/// is ignored, since main keeps whatever focus scope flags the application gave it. A
/// layer marked exiting gets no scope flags. Returns `false` and changes nothing when the
/// declaration does not match the children.
///
/// A caller that releases or retires layers in the same commit calls
/// `begin_layer_handoff` before its first release; restore scopes entered here then
/// record the focus captured there, and records pointing at a node this commit took away
/// inherit the retired layer's target. Nothing is marked dirty when the stack, its flags
/// and its scope flags are all unchanged.
///
/// `opener` is the control whose activation led to this commit. When it is focusable and
/// survives the handoff (alive, in no exiting layer), restore scopes entered here return to it
/// instead of the focused node, as `sync_cold_after_reconcile`'s `prev_focus` does: an AX
/// Press opens a dialog that closes back onto the button that opened it. An opener the
/// commit takes away or starts exiting leaves the choice to the handoff chain.
pub fn Scene::sync_layer_stack(
  self : Scene,
  root : StableId,
  decls : Array[LayerDecl],
  scope_flags : Array[UInt32],
  opener~ : StableId = StableId::invalid(),
) -> Bool {
  guard self.is_valid(root) && root == self.root else { return false }
  guard !decls.is_empty() && scope_flags.length() == decls.length() else {
    return false
  }
  let mut n = 0
  let mut c = self.first_child[root.idx]
  while c >= 0 {
    n = n + 1
    c = self.next_sibling[c]
  }
  guard n == decls.length() else { return false }
  let scold = self.ensure_cold()
  let normalized : Array[LayerDecl] = []
  for i, d in decls {
    normalized.push(
      if i == 0 {
        { flags: 0U, logical_parent_key: 0UL, anchor: AnchorSpec::centered(), }
      } else {
        { ..d, flags: d.flags | layer_flag_layer, }
      },
    )
  }
  let before = layer_stack_signature(scold)
  let chained = if scold.handoff_chain.is_empty() {
    self.focused_node
  } else {
    scold.handoff_chain[0]
  }
  self.apply_layer_decls(scold, normalized)
  // Read after the declarations apply: a layer this commit starts exiting holds no opener.
  let origin = if self.survives_layer_handoff(opener) &&
    (self.control_flags_of(opener) & ctrl_focusable) != 0U {
    opener
  } else if scold.handoff_chain.is_empty() && !self.is_valid(chained) {
    // A queued action can replace a dialog in a separate commit before
    // layout settles its restore. Inherit the pending opener in that gap.
    let pending = scold.pending_restore_targets
    let mut target = chained
    for i = pending.length() - 1; i >= 0; i = i - 1 {
      if self.survives_layer_handoff(pending[i]) &&
        (self.control_flags_of(pending[i]) & ctrl_focusable) != 0U {
        target = pending[i]
        break
      }
    }
    target
  } else {
    chained
  }
  let mut scopes_changed = false
  let mut child = self.next_sibling[self.first_child[root.idx]]
  let mut i = 1
  while child >= 0 && i < normalized.length() {
    let id : StableId = { idx: child, gen: self.slot_gen[child], }
    let want = if (normalized[i].flags & layer_flag_exiting) != 0U {
      0U
    } else {
      scope_flags[i]
    }
    if self.set_focus_scope_from(id, want, origin) {
      scopes_changed = true
    }
    child = self.next_sibling[child]
    i = i + 1
  }
  self.finish_layer_handoff(scold)
  if scopes_changed || layer_stack_signature(scold) != before {
    self.keymap_dirty = true
    self.mark_dirty(dirty_layout | dirty_hit | dirty_paint)
  }
  true
}

///|
/// The parts of the live layer table a commit can change: identity, flags, logical
/// parent and anchor of each layer, plus the floor.
fn layer_stack_signature(
  scold : SceneColdState,
) -> (Bool, Int32, Array[(UInt64, UInt32, Int32, AnchorSpec)]) {
  let rows : Array[(UInt64, UInt32, Int32, AnchorSpec)] = []
  for l in scold.layers {
    rows.push((pack_stable_id(l.id), l.flags, l.logical_parent_layer, l.anchor))
  }
  (scold.has_layer_stack, scold.inert_floor, rows)
}

///|
/// Whether the layer holding `id` may take input, as `(accepted, live)`: on the accepted
/// side its layer root was published at or above the accepted floor and not exiting; on
/// the live side it sits at or above the live floor and is not exiting. Each side is
/// compared with its own floor. Both are `true` without a layer stack.
pub fn Scene::layer_eligibility(self : Scene, id : StableId) -> (Bool, Bool) {
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return (true, true)
  }
  let li = self.layer_index_of(id)
  guard li >= 0 && li < scold.layers.length() else { return (false, false) }
  let live = li >= scold.inert_floor &&
    (scold.layers[li].flags & layer_flag_exiting) == 0U
  let root = scold.layers[li].id
  let mut accepted = false
  for al in scold.accepted_layers {
    if al.id == root {
      accepted = al.layer_idx >= scold.accepted_inert_floor &&
        (al.flags & layer_flag_exiting) == 0U
      break
    }
  }
  (accepted, live)
}

///|
/// The accepted layer table, bottom to top: `(layer root, layer index, flags, action
/// scope, action slot)` per layer, main first, plus the accepted floor. Read-only.
pub fn Scene::accepted_layer_view(
  self : Scene,
) -> (Array[(StableId, Int32, UInt32, Int32, Int32)], Int32) {
  let out : Array[(StableId, Int32, UInt32, Int32, Int32)] = []
  match self.cold {
    Some(c) if c.has_layer_stack => {
      for al in c.accepted_layers {
        out.push(
          (al.id, al.layer_idx, al.flags, al.action_scope, al.action_slot),
        )
      }
      (out, c.accepted_inert_floor)
    }
    _ => (out, 0)
  }
}
