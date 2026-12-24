///|
/// Retained `Scene` nodes, reactively bound.
///
/// A `NodeHandle` is a `StableId` plus the `Scene` that owns it and the `Scope`
/// that frees it. There is no intermediate tree: `box` and `text` call
/// `Scene::create_box` / `Scene::create_text` directly, and every `bind_*`
/// writes through the matching `Scene::set_*`. That is what hands the Relayout
/// Boundary and the `dirty_hit` gate straight to a fine-grained frontend: a
/// bound text change touches one slot's measurement cache and nothing above it.
///
/// Child order is tracked here rather than in the engine because
/// `Scene::replace_children` is the only reordering primitive and it frees
/// every current child absent from the list. A parent therefore keeps its
/// children as an ordered list of *slots* — one per static child, one per
/// control flow region — and every structural change re-commits the whole
/// flattened list. A control flow region never sees, and so can never free, the
/// static siblings next to it.

///|
/// One ordered region of a parent's child list.
priv struct ChildSlot {
  mut ids : Array[@engine.StableId]
}

///|
priv enum ChildOwner {
  AppChildren
  ListChildren
  HostLeaf
}

///|
struct NodeHandle {
  scene : @engine.Scene
  scope : Scope
  id : @engine.StableId
  key : UInt64
  slots : Array[ChildSlot]
  /// Set on the root: its `Clip` is a privilege the driver owns, not a style
  /// the tree may express, so every layout write forces it back on.
  mut clip_locked : Bool
  /// Set on a `VirtualList` container. Its children are the mounted row window,
  /// committed atomically with the window metadata, so an outside `append` or
  /// control flow region would hand `replace_children` a child list the engine's
  /// row walk cannot explain. Its height belongs to the handle too.
  /// A host is a leaf. Its factory owns the focus and clipping bits.
  mut child_owner : ChildOwner
}

///|
/// Allocates a `Box` owned by `scope` and frees it when the scope is disposed.
pub fn NodeHandle::box(
  scope : Scope,
  scene : @engine.Scene,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : @engine.PaintStyle,
) -> NodeHandle {
  let id = scene.create_box(key, layout, paint?)
  let h : NodeHandle = {
    scene,
    scope,
    id,
    key,
    slots: [],
    clip_locked: false,
    child_owner: AppChildren,
  }
  h.register_cleanup()
  h
}

///|
/// Allocates a `Text` leaf owned by `scope`.
pub fn NodeHandle::text(
  scope : Scope,
  scene : @engine.Scene,
  key : UInt64,
  content : String,
  style~ : @engine.TextStyle = @engine.TextStyle::default(),
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  paint? : @engine.PaintStyle,
) -> NodeHandle {
  let id = scene.create_text(key, layout, content, style, paint?)
  let h : NodeHandle = {
    scene,
    scope,
    id,
    key,
    slots: [],
    clip_locked: false,
    child_owner: AppChildren,
  }
  h.register_cleanup()
  h
}

///|
/// Frees the node on unmount.
///
/// Guarded, because an enclosing `replace_children` may already have released
/// the whole subtree; and deferred while a frame is in flight, because
/// `Scope::dispose` is reachable from application code at any moment and
/// removing a node from a submitted tree would tear it.
fn NodeHandle::register_cleanup(self : NodeHandle) -> Unit {
  let scene = self.scene
  let id = self.id
  let graph = self.scope.graph()
  self.scope.on_cleanup(() => {
    graph.run_or_defer(() => {
      if scene.is_valid(id) {
        scene.remove_subtree(id) |> ignore
      }
      graph.tell_texts()
    })
  })
}

///|
/// Marks this node as a `VirtualList` container: only its handle may write its
/// children or its height.
fn NodeHandle::lock_virtual_list(self : NodeHandle) -> Unit {
  self.child_owner = ListChildren
}

///|
/// True when this node is a `VirtualList` container owned by its handle.
pub fn NodeHandle::is_virtual_list(self : NodeHandle) -> Bool {
  self.child_owner is ListChildren
}

///|
pub fn NodeHandle::id(self : NodeHandle) -> @engine.StableId {
  self.id
}

///|
/// The scene key the node was created with.
pub fn NodeHandle::key(self : NodeHandle) -> UInt64 {
  self.key
}

///|
pub fn NodeHandle::scene(self : NodeHandle) -> @engine.Scene {
  self.scene
}

///|
pub fn NodeHandle::scope(self : NodeHandle) -> Scope {
  self.scope
}

///|
pub fn NodeHandle::is_alive(self : NodeHandle) -> Bool {
  self.scene.is_valid(self.id)
}

///|
/// Marks this node's `Clip` as driver-owned, so no later layout write can
/// cancel it.
fn NodeHandle::lock_clip(self : NodeHandle) -> Unit {
  self.clip_locked = true
}

///|
fn NodeHandle::enforce_clip(
  self : NodeHandle,
  layout : @engine.LayoutStyle,
) -> @engine.LayoutStyle {
  if self.clip_locked {
    { ..layout, overflow: Clip, }
  } else {
    layout
  }
}

///|
/// Reserves the next ordered region of this parent's child list and returns its
/// index. Call order is child order, which is how a `show_in` keeps its exact
/// position between two static siblings.
fn NodeHandle::reserve_slot(self : NodeHandle) -> Int32 {
  self.slots.push({ ids: [], })
  self.slots.length() - 1
}

///|
/// Replaces one region's contents and re-commits the whole child list.
///
/// Every structural write funnels through here, which makes it the one place a
/// `VirtualList` container has to be refused: its children belong to the window
/// commit, so `append`, `show_in` and `for_each_in` all bounce off this guard.
fn NodeHandle::write_slot(
  self : NodeHandle,
  slot : Int32,
  ids : Array[@engine.StableId],
) -> Bool {
  if !(self.child_owner is AppChildren) ||
    slot < 0 ||
    slot >= self.slots.length() {
    return false
  }
  // An unchanged region is not a structural change. `replace_children` always
  // marks one, which empties this parent's measurement cache and every
  // ancestor's and forces an `accepted_hits` rebuild, so a `for_each_in` that
  // recomputes the same key order must not reach it.
  if self.slots[slot].ids == ids {
    return self.scene.is_valid(self.id)
  }
  self.slots[slot].ids = ids
  self.commit_children()
}

///|
/// Commits every region as this parent's exact child list.
///
/// One `replace_children` per structural change, never one per row: the engine
/// relinks the sibling chain in a single pass and frees exactly the nodes that
/// left.
fn NodeHandle::commit_children(self : NodeHandle) -> Bool {
  guard self.scene.is_valid(self.id) else { return false }
  let flat : Array[@engine.StableId] = []
  for s in self.slots {
    for id in s.ids {
      if self.scene.is_valid(id) {
        flat.push(id)
      }
    }
  }
  self.scene.replace_children(self.id, flat)
}

///|
/// Appends a static child, keeping it ahead of every region reserved later.
///
/// Refuses a child from another `Scene`, a dead node on either end, a
/// `VirtualList` container, and any attempt to restructure a tree that is
/// currently in flight.
pub fn NodeHandle::append(self : NodeHandle, child : NodeHandle) -> Bool {
  guard !self.scope.graph().is_write_gate_closed() else { return false }
  guard physical_equal(self.scene, child.scene) else { return false }
  guard self.is_alive() && child.is_alive() else { return false }
  let slot = self.reserve_slot()
  self.write_slot(slot, [child.id])
}

///|
/// Writes a layout style once, outside any reactive binding.
/// Refuses on a `VirtualList` container — use
/// `VirtualListHandle::set_viewport_h`, which recommits the window with the new
/// height — and while a frame is in flight.
pub fn NodeHandle::write_layout(
  self : NodeHandle,
  layout : @engine.LayoutStyle,
) -> Bool {
  guard !(self.child_owner is ListChildren) else { return false }
  guard !self.scope.graph().is_write_gate_closed() else { return false }
  guard self.scene.is_valid(self.id) else { return false }
  self.scene.set_layout(self.id, self.enforce_clip(layout))
}

///|
/// Binds the text content of a `Text` leaf.
pub fn NodeHandle::bind_text(self : NodeHandle, compute : () -> String) -> Unit {
  let scene = self.scene
  let id = self.id
  let graph = self.scope.graph()
  self.scope.effect(() => {
    let v = compute()
    if scene.is_valid(id) && scene.set_text(id, v) {
      graph.tell_texts()
    }
  })
}

///|
/// Binds the paint style. A pure-paint change never invalidates a measurement
/// cache, so this is the cheapest binding the engine offers.
pub fn NodeHandle::bind_paint(
  self : NodeHandle,
  compute : () -> @engine.PaintStyle?,
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_paint(id, v) |> ignore
    }
  })
}

///|
/// Binds the layout style, forcing a driver-owned `Clip` back on.
pub fn NodeHandle::bind_layout(
  self : NodeHandle,
  compute : () -> @engine.LayoutStyle,
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let v = self.enforce_clip(compute())
    if scene.is_valid(id) {
      scene.set_layout(id, v) |> ignore
    }
  })
}

///|
/// Binds the hover / active / focus-visible / disabled paint deltas.
pub fn NodeHandle::bind_style_deltas(
  self : NodeHandle,
  compute : () -> Array[@engine.StateDelta],
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_style_deltas(id, v) |> ignore
    }
  })
}

///|
/// On a host leaf the factory owns focusability, rounded clipping and the pointer barrier.
pub fn NodeHandle::bind_control_flags(
  self : NodeHandle,
  compute : () -> UInt32,
) -> Unit {
  let scene = self.scene
  let id = self.id
  let host = self.child_owner is HostLeaf
  self.scope.effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      let flags = if host {
        let owned = @engine.ctrl_host_view |
          @engine.ctrl_clip_rounded |
          @engine.ctrl_skip_tab |
          @engine.ctrl_focusable |
          @engine.ctrl_pointer_barrier
        (v & owned.lnot()) | (scene.control_flags_of(id) & owned)
      } else {
        v
      }
      scene.set_control_flags(id, flags) |> ignore
    }
  })
}

///|
/// Binds the styled ranges of a `Text` leaf. See `Scene::set_text_runs`.
pub fn NodeHandle::bind_text_runs(
  self : NodeHandle,
  compute : () -> Array[@engine.TextRun],
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_text_runs(id, Some(v)) |> ignore
    }
  })
}

///|
/// Binds the `(scope, slot)` action reference the hit table and the keymap
/// publication both read. `(-1, -1)` means "no action".
pub fn NodeHandle::bind_action(
  self : NodeHandle,
  compute : () -> (Int32, Int32),
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let (s, a) = compute()
    if scene.is_valid(id) {
      scene.set_action(id, s, a) |> ignore
    }
  })
}

///|
pub fn NodeHandle::bind_focus_scope(
  self : NodeHandle,
  compute : () -> UInt32,
) -> Unit {
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let v = compute()
    // `set_focus_scope` raises only the engine's private keymap bit, so the
    // frame is owed explicitly: an autofocus intent settles only when the
    // frame sees `dirty_hit`, and the keymap publishes only on a staged frame.
    if scene.is_valid(id) && scene.set_focus_scope(id, v) {
      scene.mark_dirty(@engine.dirty_hit | @engine.dirty_paint)
    }
  })
}

///|
/// Binds keyboard bindings, keeping this node a legal keymap owner.
///
/// `Scene::validate_keymap_owners` rejects a binding on a node with no action
/// reference, because `accepted_keymap` carries the owner's `(scope, slot)`.
/// The action is therefore written first, from the same effect, so the two can
/// never land in different frames.
pub fn NodeHandle::bind_keymap(
  self : NodeHandle,
  compute : () -> (Array[UInt32], Array[UInt32]),
  action~ : (Int32, Int32) = (0, 0),
) -> Bool {
  // The host keymap holds the node even while its table is empty.
  guard self.scope
    .graph()
    .claim_node(self.scene, self.scope, pack_id(self.id), false) else {
    return false
  }
  let scene = self.scene
  let id = self.id
  self.scope.effect(() => {
    let (chords, cmds) = compute()
    if scene.is_valid(id) {
      if chords.length() > 0 {
        let (s, a) = action
        scene.set_action(id, s, a) |> ignore
      }
      // Same as `bind_focus_scope`: the keymap publishes on `Accepted`, so a
      // change has to put a frame in flight.
      if scene.set_keymap(id, chords, cmds) {
        scene.mark_dirty(@engine.dirty_paint)
      }
    }
  })
  true
}

///|
/// A stable id only identifies a node within one scene. Foreign handles
/// follow the dead-node path before we register any work on the driver.
fn SceneDriver::owns_node(self : SceneDriver, node : NodeHandle) -> Bool {
  physical_equal(node.scene, self.scene) && node.is_alive()
}

///|
/// For bindings returning a non-optional handle, even subsequent calls
/// through that handle must not address a live slot.
fn SceneDriver::inactive_node(self : SceneDriver) -> NodeHandle {
  {
    scene: self.scene,
    scope: self.root_scope(),
    id: @engine.StableId::invalid(),
    key: 0UL,
    slots: [],
    clip_locked: false,
    child_owner: AppChildren,
  }
}
