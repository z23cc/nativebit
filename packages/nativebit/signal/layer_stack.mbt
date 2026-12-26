///|
/// Why a layer is asked to close.
#derive(Eq, Debug)
pub(all) enum DismissReason {
  Cancel
  OutsideClick
  AnchorLost
}

///|
/// The engine action scope of a layer root. Signal's own actions use scope 0, so a hit or
/// keymap result in this scope is never mistaken for a button. The action only makes the
/// root a pointer barrier; results about a layer are resolved by its root's `StableId`.
let layer_action_scope : Int32 = 1

///|
/// The action slot of a layer root that takes Cancel (dismissible or modal); other roots
/// use slot 0. The accepted layer view freezes it, so Cancel routing still knows what a
/// published layer that has since closed would have done with the key.
let layer_slot_cancel : Int32 = 1

///|
/// A layer declaration. `key` names the layer (its root's scene key, the value another
/// layer's `logical_parent` refers to); `anchor_key` names the node it is placed against,
/// `0` to center it in the viewport. A `passive` layer (a tooltip) only paints: it takes no
/// pointer hit, no focus and no Cancel.
#derive(Eq, Debug)
pub(all) struct LayerSpec {
  key : UInt64
  modal : Bool
  topmost : Bool
  dismiss_on_outside : Bool
  autofocus : Bool
  restore_focus : Bool
  logical_parent : UInt64
  anchor_key : UInt64
  placement : @engine.Placement
  gap_pt : Float
  margin_pt : Float
  exit_phase : Bool
  passive : Bool
}

///|
pub fn LayerSpec::new(
  key : UInt64,
  modal~ : Bool = false,
  topmost~ : Bool = false,
  dismiss_on_outside~ : Bool = false,
  autofocus~ : Bool = false,
  restore_focus~ : Bool = false,
  logical_parent~ : UInt64 = 0UL,
  anchor_key~ : UInt64 = 0UL,
  placement~ : @engine.Placement = Center,
  gap_pt~ : Float = 4.0,
  margin_pt~ : Float = 8.0,
  exit_phase~ : Bool = false,
  passive~ : Bool = false,
) -> LayerSpec {
  {
    key,
    modal,
    topmost,
    dismiss_on_outside,
    autofocus,
    restore_focus,
    logical_parent,
    anchor_key,
    placement,
    gap_pt,
    margin_pt,
    exit_phase,
    passive,
  }
}

///|
/// One open (or exiting) layer: a private root node and the scope that owns it and
/// everything `build` made. Its root's `StableId` is the instance identity: reopening an
/// exiting layer builds a new instance, so a result about the old root never reaches the
/// new one.
priv struct LayerInst {
  scope : Scope
  wrapper : NodeHandle
  opened : Int32
  mut exiting : Bool
  mut target : @engine.StableId?
}

///|
/// A declaration: lives as long as its owner, and may open and close many times. The
/// controller holds only live declarations. Its effect and its teardown live in `decl`, a
/// child of the owner, so whichever ends first — the owner, or the whole stack when the
/// root is replaced — takes both with it and leaves nothing registered on the other.
priv struct LayerRow {
  owner : Scope
  decl : Scope
  spec : LayerSpec
  build : (Scope, NodeHandle) -> Unit
  on_dismiss : ((DismissReason) -> Unit)?
  on_exit_done : (() -> Unit)?
  exit_target : (() -> @engine.StableId)?
  /// The anchor key of a tooltip row, `0` for any other layer.
  tip_anchor : UInt64
  mut want : Bool
  /// Wanted, but the page that declares it is covered (`Scope::show_while`).
  mut covered : Bool
  mut offset : (Float, Float)
  mut inst : LayerInst?
  mut live : Bool
}

///|
priv struct LayerCtl {
  driver : SceneDriver
  root : NodeHandle
  main : NodeHandle
  /// Owns everything the stack itself holds: the stack root and `main` nodes, the tooltip
  /// signal and every instance scope. Instances hang here rather than under their owner
  /// because `Scope::dispose` tears children down before it runs the owner's cleanups:
  /// under the owner, the focused node and its restore record would be gone before
  /// `retire` could take the handoff snapshot. `detach` disposes it whole.
  scope : Scope
  rows : Array[LayerRow]
  mut dirty : Bool
  /// A focus handoff snapshot was taken and the next layer sync consumes it.
  mut handoff_open : Bool
  mut committed : Array[@engine.StableId]
  mut opened_seq : Int32
  mut has_exits : Bool
  /// Layer roots whose exit the last `Accepted` completed, consumed at the next external
  /// input or frame start.
  exit_done : Array[@engine.StableId]
  /// Layer roots that lost their anchor after the frame's callback budget ran out.
  deferred_lost : Array[@engine.StableId]
  mut swallow : Bool
  /// Tooltips: anchor key shown, anchors suppressed by Cancel until hover and focus leave.
  tip_shown : Signal[UInt64]
  tip_suppressed : Array[UInt64]
  /// Scopes from `layer_scope`, disposed first when the stack detaches (rule J1).
  bound : Array[Scope]
}

///|
/// The layer stack's hooks into the driver. Installed only by `mount_layered_root`, so a
/// driver that never mounts a layered root links none of the layer code.
priv trait LayerHooks {
  /// Commits the controller and, when `lifecycle`, consumes exit completions and
  /// deferred AnchorLost work. Returns whether it ran anything.
  fn settle_stage(Self, Bool) -> Bool
  /// Controller rows, exits or deferred work are waiting.
  fn pending(Self) -> Bool
  /// Leaves all of that until the next change of the stack.
  fn drop_pending(Self) -> Unit
  fn layout(Self, Float, Float, &@engine.TextLayoutPort) -> Unit
  /// Places the layers and runs AnchorLost callbacks; returns whether a callback ran.
  fn place(Self, Float, Float, &@engine.TextLayoutPort, Int32) -> (Bool, Int32)
  fn accepted(Self, Float, Float) -> Unit
  /// Queues the exiting layers whose exit finished as of the accepted frame;
  /// `accepted` runs it, and an extension that settles springs after it again.
  fn collect_exits(Self) -> Unit
  /// Returns whether the layer stack consumed the pointer event.
  fn pointer(Self, Float, Float, @engine.PointerPhase, @engine.PointerButton) -> Bool
  /// Routes a Cancel key. Returns whether a layer took it.
  fn cancel(Self, UInt32) -> Bool
  /// Both sides of R3: the node's layer was published eligible and still is.
  fn eligible(Self, @engine.StableId) -> Bool
  /// A modal is live but not yet published: only Cancel may reach anything.
  fn keys_blocked(Self) -> Bool
  fn sync_tooltip(Self) -> Unit
  /// Another root replaces the stack root.
  fn detach(Self) -> Unit
  /// Whether `detach` would dispose this scope: it lies in the stack's own scope.
  fn holds(Self, Scope) -> Bool
  /// Whether Tab may move focus: its candidate, if any, passes both sides of R3.
  fn tab_ok(Self, Bool, Float, Float) -> Bool
}

///|
/// Called before any mount replaces the root: a layer controller does not outlive its
/// stack root. Goes through the hooks so a driver without layers links none of it.
fn SceneDriver::detach_layers(self : SceneDriver) -> Unit {
  if self.layers is Some(l) {
    l.detach()
  }
}

///|
/// A child of `owner` that lives no longer than the layered root mounted now (rule J1): it is
/// disposed when that root is replaced or taken down, before the root's layers go. A control that
/// declares layers as its state changes (a menu, a toast) declares them in this scope, so it
/// never declares on a later root and stops listening with the root it was built for; a later
/// root declares its own. `None` without a layered root, for a disposed owner and for one of
/// another graph.
pub fn SceneDriver::layer_scope(self : SceneDriver, owner : Scope) -> Scope? {
  guard self.layer_ctl is Some(ctl) else { return None }
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return None
  }
  let s = owner.child()
  ctl.bound.push(s)
  s.on_cleanup(() => {
    if ctl.bound.search_by(b => physical_equal(b, s)) is Some(i) {
      ctl.bound.remove(i) |> ignore
    }
  })
  Some(s)
}

///|
/// Mounts the layered root: a private stack root whose first child is `main`, which is
/// returned and becomes `root()`. Layers declared with `show_layer`, `tooltip` and
/// `dialog` stack above it. Refused once a root exists.
pub fn SceneDriver::mount_layered_root(
  self : SceneDriver,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle? {
  guard self.root is None && self.layer_ctl is None else { return None }
  self
  .install_layer_stack(self.root_scope.child(), key, layout, focus_scope_flags)
  .map(ctl => ctl.main)
}

///|
/// `mount_layered_root`, but the stack belongs to `owner`, as `mount_root_in`'s root does, and it
/// replaces whatever root is mounted: what a host that mounts and disposes an application many
/// times needs. Disposing `owner` takes the stack down by the whole-stack `retire` before any of
/// its nodes go; a later root is never touched by it. Refused for a disposed scope or one of
/// another graph, and for a scope inside the stack being replaced.
pub fn SceneDriver::mount_layered_root_in(
  self : SceneDriver,
  owner : Scope,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle? {
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return None
  }
  guard !(self.layers is Some(l) && l.holds(owner)) else { return None }
  self.detach_layers()
  guard self.install_layer_stack(owner.child(), key, layout, focus_scope_flags)
    is Some(ctl) else {
    return None
  }
  // `Scope::dispose` takes children last-made first and runs cleanups after them, so this
  // child of `owner` goes before the stack's own scope while every layer node is still alive.
  owner
  .child()
  .on_cleanup(() => {
    if self.layer_ctl is Some(c) && physical_equal(c, ctl) {
      LayerHooks::detach(ctl)
    }
    if self.root is Some(r) && physical_equal(r, ctl.main) {
      self.root = None
    }
  })
  Some(ctl.main)
}

///|
/// Builds the stack root and `main` in `scope`, makes the stack root the scene root and installs
/// its controller. `scope` is disposed when the stack cannot be built.
fn SceneDriver::install_layer_stack(
  self : SceneDriver,
  scope : Scope,
  key : UInt64,
  layout : @engine.LayoutStyle,
  focus_scope_flags : UInt32,
) -> LayerCtl? {
  let stack = NodeHandle::box(
    scope,
    self.scene,
    key ^ 0x5D1A_57AC_0000_0001UL,
    layout={ ..@engine.LayoutStyle::default(), overflow: Clip, },
  )
  stack.lock_clip()
  let main = NodeHandle::box(scope, self.scene, key, layout={
    ..layout,
    overflow: Clip,
  })
  main.lock_clip()
  guard stack.append(main) else {
    scope.dispose()
    return None
  }
  self.scene.set_root_node(stack.id()) |> ignore
  if focus_scope_flags != 0U {
    self.scene.set_focus_scope(main.id(), focus_scope_flags) |> ignore
  }
  let ctl : LayerCtl = {
    driver: self,
    root: stack,
    main,
    scope,
    rows: [],
    dirty: true,
    handoff_open: false,
    committed: [],
    opened_seq: 0,
    has_exits: false,
    exit_done: [],
    deferred_lost: [],
    swallow: false,
    tip_shown: scope.signal(0UL),
    tip_suppressed: [],
    bound: [],
  }
  self.root = Some(main)
  self.layer_ctl = Some(ctl)
  self.layers = Some(ctl as &LayerHooks)
  // The controller holds the driver that holds it, which reference counting never frees.
  scope.on_cleanup(() => {
    if self.layer_ctl is Some(c) && physical_equal(c, ctl) {
      self.layers = None
      self.layer_ctl = None
    }
  })
  self.scene.mark_dirty(@engine.dirty_view)
  ctl.commit() |> ignore
  Some(ctl)
}

///|
/// Declares a layer owned by `owner`: open while `when()` holds, built by `build` into a
/// content node each time it opens. Returns `false` (and declares nothing) without a
/// layered root, for a scope this driver does not own, for key `0`, or for a key another
/// live declaration uses. For an exit phase, supply `exit_target` to wait only for that node's springs. It is read once after each build.
/// While `owner` is not shown (`Scope::show_while`) the layer is taken down without an exit or a
/// callback, and built again when it is, if `when()` still holds.
pub fn SceneDriver::show_layer(
  self : SceneDriver,
  owner : Scope,
  when : () -> Bool,
  spec : LayerSpec,
  build : (Scope, NodeHandle) -> Unit,
  offset? : () -> (Float, Float),
  on_dismiss? : (DismissReason) -> Unit,
  on_exit_done? : () -> Unit,
  exit_target? : () -> @engine.StableId,
) -> Bool {
  guard self.live_layer_ctl() is Some(ctl) else { return false }
  ctl.add_row(
    owner,
    when,
    spec,
    build,
    offset,
    on_dismiss,
    on_exit_done,
    0UL,
    exit_target?,
  )
}

///|
/// The layer controller while it still drives the scene: its stack root is the scene
/// root. Replacing the root detaches it (`LayerCtl::detach`), and a root replaced behind
/// the driver's back leaves it inert here.
fn SceneDriver::live_layer_ctl(self : SceneDriver) -> LayerCtl? {
  match self.layer_ctl {
    Some(ctl) if ctl.root.is_alive() && self.scene.root_id() == ctl.root.id() =>
      Some(ctl)
    _ => None
  }
}

///|
fn LayerCtl::add_row(
  self : LayerCtl,
  owner : Scope,
  when : () -> Bool,
  spec : LayerSpec,
  build : (Scope, NodeHandle) -> Unit,
  offset : (() -> (Float, Float))?,
  on_dismiss : ((DismissReason) -> Unit)?,
  on_exit_done : (() -> Unit)?,
  tip_anchor : UInt64,
  exit_target? : () -> @engine.StableId,
) -> Bool {
  let d = self.driver
  guard d.owns_scope(owner) else { return false }
  guard spec.key != 0UL &&
    spec.key != self.main.key() &&
    !self.rows.iter().any(r => r.spec.key == spec.key) else {
    return false
  }
  if self.has_exits {
    for parent in self.rows {
      if parent.inst is Some(i) && i.exiting && owner.within_layer(i.scope) {
        return false
      }
    }
  }
  let decl = owner.child()
  let row : LayerRow = {
    owner,
    decl,
    spec,
    build,
    on_dismiss,
    on_exit_done,
    exit_target,
    tip_anchor,
    want: false,
    covered: false,
    offset: (0.0, 0.0),
    inst: None,
    live: true,
  }
  self.rows.push(row)
  decl.on_cleanup(() => self.retire(row))
  decl.effect(() => {
    let open = when()
    let shown = owner.is_shown()
    // One the app closes as its page is covered leaves the usual way.
    row.covered = open && !shown
    let w = open && shown
    let o = match offset {
      Some(f) => f()
      None => (0.0, 0.0)
    }
    if w != row.want || o != row.offset {
      row.want = w
      row.offset = o
      self.dirty = true
    }
  })
  true
}

///|
/// Takes the focus handoff snapshot once per commit, before the first release; the next
/// `sync_layer_stack` consumes it.
fn LayerCtl::open_handoff(self : LayerCtl) -> Unit {
  if !self.handoff_open {
    self.driver.scene.begin_layer_handoff()
    self.handoff_open = true
  }
}

///|
/// Releases the instance of `r`, if any, after the handoff snapshot. Callers outside a
/// commit mark the controller dirty.
fn LayerCtl::release(self : LayerCtl, r : LayerRow) -> Unit {
  guard r.inst is Some(i) else { return }
  r.inst = None
  self.open_handoff()
  i.scope.dispose()
}

///|
/// The one teardown of a declaration: release its instance, then drop the row and with it
/// the owner, build and callbacks it holds. Runs from the cleanup of the row's `decl`
/// scope, which the owner's disposal reaches.
fn LayerCtl::retire(self : LayerCtl, r : LayerRow) -> Unit {
  guard r.live else { return }
  r.live = false
  self.release(r)
  if self.rows.search_by(x => physical_equal(x, r)) is Some(i) {
    self.rows.remove(i) |> ignore
  }
  self.dirty = true
}

///|
/// Takes the controller off the driver when another root replaces the stack root: the
/// whole-stack `retire`, without callbacks or a handoff snapshot. Each declaration's
/// effect and teardown go with its `decl` scope, unhooking it from its owner, and the
/// stack's own scope takes the instances, the stack root, `main` and the tooltip signal.
/// Nothing stays registered on a long-lived owner or on the driver's root scope.
/// Afterwards `show_layer` refuses.
impl LayerHooks for LayerCtl with fn detach(self) {
  let d = self.driver
  // Declarations bound to this stack go first, each retiring its layers the usual way (rule C);
  // none of them may declare again on a stack mounted later (rule J1).
  let bound = self.bound.copy()
  self.bound.clear()
  for s in bound {
    s.dispose()
  }
  // Releasing an instance can dispose the owner of another row: retire nothing twice.
  let rows = self.rows.copy()
  self.rows.clear()
  for r in rows {
    r.live = false
  }
  for r in rows {
    r.decl.dispose()
    if r.inst is Some(i) {
      r.inst = None
      i.scope.dispose()
    }
  }
  self.exit_done.clear()
  self.deferred_lost.clear()
  self.scope.dispose()
  d.layers = None
  d.layer_ctl = None
}

///|
fn Scope::within_layer(self : Scope, root : Scope) -> Bool {
  for cursor = Some(self); cursor is Some(s); cursor = s.parent {
    if physical_equal(s, root) {
      return true
    }
  }
  false
}

///|
impl LayerHooks for LayerCtl with fn holds(self, scope) {
  scope.within_layer(self.scope)
}

///|
/// The live declaration whose instance root is `id`, open or exiting. Every engine result
/// about a layer comes back through here: the root's `StableId` is the instance identity,
/// and a passive layer has no action address to route by.
fn LayerCtl::find(self : LayerCtl, id : @engine.StableId) -> LayerRow? {
  guard id.is_present() else { return None }
  for r in self.rows {
    if r.live && r.inst is Some(i) && i.wrapper.id() == id {
      return Some(r)
    }
  }
  None
}

///|
/// The declaration whose open (not exiting) instance root is `id`.
fn LayerCtl::current(self : LayerCtl, id : @engine.StableId) -> LayerRow? {
  match self.find(id) {
    Some(r) =>
      match r.inst {
        Some(i) if !i.exiting && !i.scope.is_disposed() => Some(r)
        _ => None
      }
    None => None
  }
}

///|
fn LayerCtl::open(self : LayerCtl, r : LayerRow) -> Unit {
  let d = self.driver
  let scene = d.scene
  let scope = self.scope.child()
  // Layers live under the stack but inherit values from their declaration.
  scope.context_parent = Some(r.owner)
  let wrapper = NodeHandle::box(scope, scene, r.spec.key)
  if d.writing is Some(w) {
    (w.layer)(scope, wrapper)
  }
  let content = NodeHandle::box(
    scope,
    scene,
    r.spec.key ^ 0xC0A7_E570_0000_0001UL,
  )
  wrapper.append(content) |> ignore
  if !r.spec.passive {
    let slot = if r.on_dismiss is Some(_) || r.spec.modal {
      layer_slot_cancel
    } else {
      0
    }
    scene.set_action(wrapper.id(), layer_action_scope, slot) |> ignore
    scene.set_control_flags(wrapper.id(), @engine.ctrl_pointer_barrier)
    |> ignore
  }
  self.opened_seq = self.opened_seq + 1
  let inst : LayerInst = {
    scope,
    wrapper,
    opened: self.opened_seq,
    exiting: false,
    target: None,
  }
  r.inst = Some(inst)
  d.graph.untrack(() => {
    (r.build)(scope, content)
    if r.exit_target is Some(target) && !scope.is_disposed() {
      inst.target = Some(target())
    }
  })
}

///|
/// Brings the engine in line with the controller (R1 step 3). Takes the focus snapshot
/// before the first release, rebuilds the child list only when its order changed, and
/// syncs the layer table; clean controllers return at once.
fn LayerCtl::commit(self : LayerCtl) -> Bool {
  guard self.dirty else { return false }
  let d = self.driver
  let scene = d.scene
  self.dirty = false
  guard self.root.is_alive() && self.main.is_alive() else { return false }
  // A flush asked for by a layer's `build` could close that layer under it.
  d.graph.enter()
  defer d.graph.leave()
  for r in self.rows {
    if r.inst is Some(i) && (!r.want || i.exiting) {
      self.open_handoff()
    }
  }
  // A release can retire other rows (a declaration owned by released content).
  for r in self.rows.copy() {
    guard r.live else { continue }
    match r.inst {
      None => if r.want { self.open(r) }
      Some(i) =>
        if i.scope.is_disposed() {
          r.inst = None
        } else if r.want && i.exiting {
          self.release(r)
          self.open(r)
        } else if !r.want && !i.exiting {
          // With its page covered a layer has not closed: it goes at once and comes back with it.
          if r.spec.exit_phase && !r.covered {
            i.exiting = true
            self.has_exits = true
            // Nested declarations own sibling layers. Retain only the closing
            // panel's physical content, never its interactive descendants.
            for child in self.rows.copy() {
              if child.live && child.owner.within_layer(i.scope) {
                child.decl.dispose()
              }
            }
          } else {
            self.release(r)
          }
        }
    }
  }
  let order = self.ordered()
  let ids = [self.main.id()]
  for entry in order {
    if entry.0.inst is Some(i) {
      ids.push(i.wrapper.id())
    }
  }
  if ids != self.committed {
    scene.replace_children(self.root.id(), ids) |> ignore
    self.committed = ids
  }
  let decls : Array[@engine.LayerDecl] = [
    {
      flags: 0U,
      logical_parent_key: 0UL,
      anchor: @engine.AnchorSpec::centered(),
    },
  ]
  let scopes : Array[UInt32] = [0U]
  self.has_exits = false
  for entry in order {
    let (r, topmost) = entry
    guard r.inst is Some(i) else { continue }
    let s = r.spec
    let mut flags = @engine.layer_flag_layer
    if s.modal {
      flags = flags | @engine.layer_flag_modal
    }
    if topmost {
      flags = flags | @engine.layer_flag_topmost
    }
    if s.dismiss_on_outside && !s.passive {
      flags = flags | @engine.layer_flag_dismiss_outside
    }
    if s.passive {
      flags = flags | @engine.layer_flag_passive
    }
    if i.exiting {
      self.has_exits = true
      flags = flags | @engine.layer_flag_exiting
    }
    let mut sf = 0U
    if !s.passive {
      if s.modal {
        sf = sf | @engine.scope_trap
      }
      if s.autofocus {
        sf = sf | @engine.scope_autofocus
      }
      if s.restore_focus {
        sf = sf | @engine.scope_restore
      }
      if r.on_dismiss is Some(_) {
        sf = sf | @engine.scope_dismissible
      }
    }
    let (dx, dy) = r.offset
    let anchor : @engine.AnchorSpec = if s.anchor_key == 0UL &&
      !(s.placement is ViewportOffset(_, _)) {
      {
        ..@engine.AnchorSpec::centered(margin_pt=s.margin_pt),
        drag_dx: dx,
        drag_dy: dy,
      }
    } else {
      {
        anchor_key: s.anchor_key,
        placement: s.placement,
        gap_pt: s.gap_pt,
        margin_pt: s.margin_pt,
        drag_dx: dx,
        drag_dy: dy,
      }
    }
    decls.push({ flags, logical_parent_key: s.logical_parent, anchor, })
    scopes.push(sf)
  }
  // The sync consumes the handoff snapshot, whoever took it.
  scene.sync_layer_stack(
    self.root.id(),
    decls,
    scopes,
    opener=self.driver.opener,
  )
  |> ignore
  self.handoff_open = false
  true
}

///|
/// Whether layer `r` depends on layer `p`: `p` is its logical parent, or it is anchored
/// on `p`'s root. A layer may depend on two different layers, one by each edge.
fn depends_on(r : LayerRow, p : LayerRow) -> Bool {
  !physical_equal(r, p) &&
  (
    (r.spec.logical_parent != 0UL && p.spec.key == r.spec.logical_parent) ||
    (r.spec.anchor_key != 0UL && p.spec.key == r.spec.anchor_key)
  )
}

///|
/// Open layers bottom to top, each with its effective topmost flag, as Elm `layer_stack`
/// orders them: topmost spreads from a layer to everything depending on it, the
/// non-topmost group comes before the topmost one, and within a group each layer follows
/// every layer it depends on, in opening order otherwise (a cycle falls back to opening
/// order).
fn LayerCtl::ordered(self : LayerCtl) -> Array[(LayerRow, Bool)] {
  let open = self.rows.filter(r => r.live && r.inst is Some(_))
  open.sort_by((a, b) => {
    let oa = match a.inst {
      Some(i) => i.opened
      None => 0
    }
    let ob = match b.inst {
      Some(i) => i.opened
      None => 0
    }
    oa - ob
  })
  let n = open.length()
  let top = FixedArray::make(n, false)
  for i, r in open {
    top[i] = r.spec.topmost
  }
  for _ in 0..<n {
    let mut changed = false
    for i, r in open {
      if top[i] {
        continue
      }
      for p, q in open {
        if top[p] && depends_on(r, q) {
          top[i] = true
          changed = true
          break
        }
      }
    }
    if !changed {
      break
    }
  }
  let out : Array[(LayerRow, Bool)] = []
  for group_top in [false, true] {
    let group : Array[LayerRow] = []
    for i, r in open {
      if top[i] == group_top {
        group.push(r)
      }
    }
    let emitted = FixedArray::make(group.length(), false)
    for _ in 0..<group.length() {
      let mut picked = -1
      for gi, r in group {
        if emitted[gi] {
          continue
        }
        let mut blocked = false
        for gj, p in group {
          if gj != gi && !emitted[gj] && depends_on(r, p) {
            blocked = true
            break
          }
        }
        if !blocked {
          picked = gi
          break
        }
      }
      if picked < 0 {
        for gi, e in emitted {
          if !e {
            picked = gi
            break
          }
        }
      }
      emitted[picked] = true
      out.push((group[picked], group_top))
    }
  }
  out
}

///|
/// Calls `on_dismiss(reason)` for the open instance `(slot, id)`; any other result about
/// a layer is stale and dropped.
fn LayerCtl::dismiss(
  self : LayerCtl,
  id : @engine.StableId,
  reason : DismissReason,
) -> Unit {
  if self.current(id) is Some(r) && r.on_dismiss is Some(f) {
    self.driver.invoke_app(() => f(reason))
  }
}

///|
/// Asks every open layer above the topmost modal to close, as Cancel on each would, the topmost
/// first: menus, popovers and the like. For a command that takes the keyboard elsewhere. Returns
/// whether there was one; focus is back where it was before them after the next frame.
pub fn SceneDriver::dismiss_popups(self : SceneDriver) -> Bool {
  guard self.live_layer_ctl() is Some(ctl) else { return false }
  let open = ctl.ordered()
  let mut any = false
  for i = open.length() - 1; i >= 0; i = i - 1 {
    let (row, _) = open[i]
    if row.spec.modal {
      break
    }
    if row.inst is Some(inst) &&
      !inst.exiting &&
      !row.spec.passive &&
      row.on_dismiss is Some(_) {
      any = true
      ctl.dismiss(inst.wrapper.id(), Cancel)
    }
  }
  any
}

///|
fn LayerCtl::lifecycle(self : LayerCtl) -> Bool {
  let mut ran = false
  if !self.exit_done.is_empty() {
    let items = self.exit_done.copy()
    self.exit_done.clear()
    for id in items {
      guard self.find(id) is Some(r) &&
        r.inst is Some(i) &&
        i.exiting &&
        !r.owner.is_disposed() else {
        continue
      }
      ran = true
      if r.on_exit_done is Some(f) {
        self.driver.invoke_app(f)
      }
      // The callback may have reopened the layer or torn its owner down.
      if r.live && r.inst is Some(now) && physical_equal(now, i) && i.exiting {
        self.release(r)
        self.dirty = true
      }
    }
  }
  if !self.deferred_lost.is_empty() {
    let items = self.deferred_lost.copy()
    self.deferred_lost.clear()
    for id in items {
      if self.current(id) is Some(r) &&
        !self.driver.scene.find_by_key(r.spec.anchor_key).is_present() {
        ran = true
        self.dismiss(id, AnchorLost)
      }
    }
  }
  ran
}

///|
impl LayerHooks for LayerCtl with fn settle_stage(self, lifecycle) {
  let committed = self.commit()
  let ran = lifecycle && self.lifecycle()
  // Derived from focus, hover and anchors, whichever of them moved since: reselected on
  // every round. A changed pick queues an effect, which brings the settle round back.
  LayerHooks::sync_tooltip(self)
  committed || ran || self.dirty
}

///|
impl LayerHooks for LayerCtl with fn pending(self) {
  self.dirty || !self.exit_done.is_empty() || !self.deferred_lost.is_empty()
}

///|
impl LayerHooks for LayerCtl with fn drop_pending(self) {
  self.dirty = false
  self.exit_done.clear()
  self.deferred_lost.clear()
}

///|
impl LayerHooks for LayerCtl with fn layout(self, vw, vh, shaper) {
  self.driver.scene.layout_layer_stack(vw, vh, shaper)
}

///|
impl LayerHooks for LayerCtl with fn place(self, vw, vh, shaper, budget) {
  let lost = self.driver.scene.place_overlay_layers(
    vw,
    vh,
    self.driver.layout_port(shaper),
  )
  let mut left = budget
  let mut ran = false
  for item in lost {
    let id = item.0
    if left > 0 {
      left = left - 1
      if self.current(id) is Some(_) {
        ran = true
        self.dismiss(id, AnchorLost)
      }
    } else {
      self.deferred_lost.push(id)
    }
  }
  (ran, left)
}

///|
impl LayerHooks for LayerCtl with fn accepted(self, vw, vh) {
  let scene = self.driver.scene
  scene.clear_dirty(@engine.dirty_paint | @engine.dirty_scroll)
  scene.publish_accepted_snapshot(vw, vh)
  scene.republish_layer_hits(vw, vh)
  LayerHooks::collect_exits(self)
}

///|
impl LayerHooks for LayerCtl with fn collect_exits(self) {
  guard self.has_exits else { return }
  let exits = self.driver.scene.completed_exit_layers(exit_target=id => {
    if self.find(id) is Some(r) && r.inst is Some(inst) {
      inst.target
    } else {
      None
    }
  })
  for item in exits {
    let id = item.0
    if self.find(id) is Some(_) && !self.exit_done.contains(id) {
      self.exit_done.push(id)
    }
  }
}

///|
impl LayerHooks for LayerCtl with fn pointer(self, x, y, phase, button) {
  let d = self.driver
  let scene = d.scene
  // A Secondary press outside a dismissible layer closes it, and one under a modal is blocked;
  // either way no context menu opens. It swallows nothing: the next primary press is its own.
  if button is Secondary {
    guard phase is Down else { return false }
    match scene.check_outside_click_accepted(x, y) {
      DismissOutside(id, _, _) => {
        self.dismiss(id, OutsideClick)
        return true
      }
      BlockedByModal => return true
      _ => return false
    }
  }
  guard button is Primary else { return false }
  if self.swallow {
    if phase is Up || phase is Cancel {
      self.swallow = false
    }
    return true
  }
  match phase {
    Down =>
      match scene.check_outside_click_accepted(x, y) {
        DismissOutside(id, _, _) => {
          self.swallow = true
          self.dismiss(id, OutsideClick)
          true
        }
        BlockedByModal => {
          self.swallow = true
          true
        }
        _ => false
      }
    // A drag owns the pointer: other nodes keep their hover and tooltips (rule F5).
    Move if d.dragging() => false
    Move => {
      match d.ext {
        Some({ hover: Some(f), .. }) => f(x, y)
        _ => scene.apply_pointer(0U, Move, x, y) |> ignore
      }
      LayerHooks::sync_tooltip(self)
      false
    }
    _ => false
  }
}

///|
impl LayerHooks for LayerCtl with fn cancel(self, chord) {
  let d = self.driver
  let scene = d.scene
  if self.dismiss_tooltip() {
    return true
  }
  // R3's one exception: a live modal not yet published takes Cancel.
  if scene.unpublished_modal() is Some(id) {
    self.dismiss(id, Cancel)
    return true
  }
  let (view, floor) = scene.accepted_layer_view()
  for k = view.length() - 1; k >= 1; k = k - 1 {
    let (id, li, flags, scope, slot) = view[k]
    if (flags & (@engine.layer_flag_exiting | @engine.layer_flag_passive)) != 0U ||
      scope != layer_action_scope ||
      slot != layer_slot_cancel {
      continue
    }
    // The topmost published layer that handles Cancel takes it, even when it has
    // since closed: nothing below it receives the key before the next `Accepted`.
    guard li >= floor &&
      self.current(id) is Some(_) &&
      LayerHooks::eligible(self, id) else {
      return true
    }
    let f = scene.focused_id()
    let layer = scene.layer_index_of(id)
    if f.is_present() && scene.layer_index_of(f) == layer {
      // Step 4 through B5: a binding inside this layer, native or host, comes before the layer's
      // own Cancel; one found below it does not count.
      match d.native {
        Some(h) =>
          match (h.resolve_keys)(chord, false) {
            Some((hit, dismiss, run)) if scene.layer_index_of(hit) == layer &&
              !(dismiss && hit == id) => return run()
            _ => ()
          }
        None =>
          match scene.resolve_keymap_dispatch(chord) {
            Command(hit, s, a, cmd) if scene.layer_index_of(hit) == layer => {
              d.outbox.push(Command(cmd, s, a))
              return true
            }
            Dismiss(hit, _, _) if hit != id &&
              scene.layer_index_of(hit) == layer => return true
            _ => ()
          }
      }
    }
    self.dismiss(id, Cancel)
    return true
  }
  false
}

///|
impl LayerHooks for LayerCtl with fn eligible(self, id) {
  let (accepted, live) = self.driver.scene.layer_eligibility(id)
  accepted && live
}

///|
impl LayerHooks for LayerCtl with fn tab_ok(self, backwards, vw, vh) {
  let c = self.driver.scene.tab_candidate(backwards, vw, vh)
  !c.is_present() || LayerHooks::eligible(self, c)
}

///|
impl LayerHooks for LayerCtl with fn keys_blocked(self) {
  self.driver.scene.unpublished_modal() is Some(_)
}
