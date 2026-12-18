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
/// keymap result in this scope is never mistaken for a button: it names a controller slot.
let layer_action_scope : Int32 = 1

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
}

///|
/// A declaration: lives as long as its owner, and may open and close many times.
priv struct LayerRow {
  slot : Int32
  owner : Scope
  spec : LayerSpec
  build : (Scope, NodeHandle) -> Unit
  on_dismiss : ((DismissReason) -> Unit)?
  on_exit_done : (() -> Unit)?
  mut want : Bool
  mut offset : (Float, Float)
  mut inst : LayerInst?
  mut live : Bool
}

///|
priv struct LayerCtl {
  driver : SceneDriver
  root : NodeHandle
  main : NodeHandle
  rows : Array[LayerRow]
  mut dirty : Bool
  mut committed : Array[@engine.StableId]
  mut opened_seq : Int32
  /// `(slot, layer root)` of exits the last `Accepted` completed, consumed at the next
  /// external input or frame start.
  exit_done : Array[(Int32, @engine.StableId)]
  /// AnchorLost results found after the frame's callback budget ran out.
  deferred_lost : Array[(@engine.StableId, Int32, Int32)]
  mut swallow : Bool
  /// Tooltips: anchor key shown, anchors suppressed by Cancel until hover and focus leave.
  tip_shown : Signal[UInt64]
  tips : Array[(Int32, UInt64)]
  tip_suppressed : Array[UInt64]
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
  fn layout(Self, Float, Float, &@engine.TextLayoutPort) -> Unit
  /// Places the layers and runs AnchorLost callbacks; returns whether a callback ran.
  fn place(Self, Float, Float, &@engine.TextLayoutPort, Int32) -> (Bool, Int32)
  fn accepted(Self, Float, Float) -> Unit
  /// Returns whether the layer stack consumed the pointer event.
  fn pointer(Self, Float, Float, @engine.PointerPhase, @engine.PointerButton) -> Bool
  /// Routes a Cancel key. Returns whether a layer took it.
  fn cancel(Self, UInt32) -> Bool
  /// Both sides of R3: the node's layer was published eligible and still is.
  fn eligible(Self, @engine.StableId) -> Bool
  /// A modal is live but not yet published: only Cancel may reach anything.
  fn keys_blocked(Self) -> Bool
  fn sync_tooltip(Self) -> Unit
}

///|
/// Mounts the layered root: a private stack root whose first child is `main`, which is
/// returned and becomes `root()`. Layers declared with `show_layer`, `tooltip` and
/// `dialog` stack above it. Refused while a frame is in flight or once a root exists.
pub fn SceneDriver::mount_layered_root(
  self : SceneDriver,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle? {
  guard !self.graph.is_write_gate_closed() &&
    self.root is None &&
    self.layer_ctl is None else {
    return None
  }
  let scope = self.root_scope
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
  guard stack.append(main) else { return None }
  self.scene.set_root_node(stack.id()) |> ignore
  if focus_scope_flags != 0U {
    self.scene.set_focus_scope(main.id(), focus_scope_flags) |> ignore
  }
  let ctl : LayerCtl = {
    driver: self,
    root: stack,
    main,
    rows: [],
    dirty: true,
    committed: [],
    opened_seq: 0,
    exit_done: [],
    deferred_lost: [],
    swallow: false,
    tip_shown: scope.signal(0UL),
    tips: [],
    tip_suppressed: [],
  }
  self.root = Some(main)
  self.layer_ctl = Some(ctl)
  self.layers = Some(ctl as &LayerHooks)
  self.scene.mark_dirty(@engine.dirty_view)
  ctl.commit() |> ignore
  Some(main)
}

///|
/// Declares a layer owned by `owner`: open while `when()` holds, built by `build` into a
/// content node each time it opens. Returns `false` (and declares nothing) without a
/// layered root, for a scope this driver does not own, while a frame is in flight, for
/// key `0`, or for a key another live declaration uses.
pub fn SceneDriver::show_layer(
  self : SceneDriver,
  owner : Scope,
  when : () -> Bool,
  spec : LayerSpec,
  build : (Scope, NodeHandle) -> Unit,
  offset? : () -> (Float, Float),
  on_dismiss? : (DismissReason) -> Unit,
  on_exit_done? : () -> Unit,
) -> Bool {
  guard self.layer_ctl is Some(ctl) else { return false }
  ctl.add_row(owner, when, spec, build, offset, on_dismiss, on_exit_done) >= 0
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
) -> Int32 {
  let d = self.driver
  guard !d.graph.is_write_gate_closed() && d.owns_scope(owner) else {
    return -1
  }
  guard spec.key != 0UL &&
    spec.key != self.main.key() &&
    !self.rows.iter().any(r => r.live && r.spec.key == spec.key) else {
    return -1
  }
  let row : LayerRow = {
    slot: self.rows.length(),
    owner,
    spec,
    build,
    on_dismiss,
    on_exit_done,
    want: false,
    offset: (0.0, 0.0),
    inst: None,
    live: true,
  }
  self.rows.push(row)
  owner.on_cleanup(() => {
    row.live = false
    row.inst = None
    self.dirty = true
  })
  owner.effect(() => {
    let w = when()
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
  row.slot
}

///|
fn LayerCtl::row(self : LayerCtl, slot : Int32) -> LayerRow? {
  if slot >= 0 && slot < self.rows.length() && self.rows[slot].live {
    Some(self.rows[slot])
  } else {
    None
  }
}

///|
/// The open (not exiting) instance of `slot` whose root is `id`.
fn LayerCtl::current(
  self : LayerCtl,
  slot : Int32,
  id : @engine.StableId,
) -> LayerRow? {
  match self.row(slot) {
    Some(r) =>
      match r.inst {
        Some(i) if i.wrapper.id() == id && !i.exiting && !i.scope.is_disposed() =>
          Some(r)
        _ => None
      }
    None => None
  }
}

///|
fn LayerCtl::open(self : LayerCtl, r : LayerRow) -> Unit {
  let d = self.driver
  let scene = d.scene
  let scope = r.owner.child()
  let wrapper = NodeHandle::box(scope, scene, r.spec.key)
  let content = NodeHandle::box(
    scope,
    scene,
    r.spec.key ^ 0xC0A7_E570_0000_0001UL,
  )
  wrapper.append(content) |> ignore
  if !r.spec.passive {
    scene.set_action(wrapper.id(), layer_action_scope, r.slot) |> ignore
    scene.set_control_flags(wrapper.id(), @engine.ctrl_pointer_barrier)
    |> ignore
  }
  self.opened_seq = self.opened_seq + 1
  r.inst = Some({ scope, wrapper, opened: self.opened_seq, exiting: false, })
  d.graph.untrack(() => (r.build)(scope, content))
}

///|
/// Brings the engine in line with the controller (R1 step 3). Takes the focus snapshot
/// before the first release, rebuilds the child list only when its order changed, and
/// syncs the layer table; clean controllers return at once.
fn LayerCtl::commit(self : LayerCtl) -> Bool {
  guard self.dirty else { return false }
  let d = self.driver
  let scene = d.scene
  guard !d.graph.is_write_gate_closed() else { return false }
  self.dirty = false
  guard self.root.is_alive() && self.main.is_alive() else { return false }
  let mut leaving = false
  for r in self.rows {
    if r.inst is Some(i) && (!r.live || !r.want || i.exiting) {
      leaving = true
    }
  }
  if leaving {
    scene.begin_layer_handoff()
  }
  for r in self.rows {
    match r.inst {
      None => if r.live && r.want { self.open(r) }
      Some(i) =>
        if !r.live || i.scope.is_disposed() {
          r.inst = None
        } else if r.want && i.exiting {
          i.scope.dispose()
          r.inst = None
          self.open(r)
        } else if !r.want && !i.exiting {
          if r.spec.exit_phase {
            i.exiting = true
          } else {
            i.scope.dispose()
            r.inst = None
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
  scene.sync_layer_stack(self.root.id(), decls, scopes) |> ignore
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
  slot : Int32,
  reason : DismissReason,
) -> Unit {
  if self.current(slot, id) is Some(r) && r.on_dismiss is Some(f) {
    self.driver.invoke_app(() => f(reason))
  }
}

///|
fn LayerCtl::lifecycle(self : LayerCtl) -> Bool {
  let mut ran = false
  if !self.exit_done.is_empty() {
    let items = self.exit_done.copy()
    self.exit_done.clear()
    for item in items {
      let (slot, id) = item
      guard self.row(slot) is Some(r) &&
        r.inst is Some(i) &&
        i.wrapper.id() == id &&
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
        i.scope.dispose()
        r.inst = None
        self.dirty = true
      }
    }
  }
  if !self.deferred_lost.is_empty() {
    let items = self.deferred_lost.copy()
    self.deferred_lost.clear()
    for item in items {
      let (id, scope, slot) = item
      if scope == layer_action_scope &&
        self.current(slot, id) is Some(r) &&
        !self.driver.scene.find_by_key(r.spec.anchor_key).is_present() {
        ran = true
        self.dismiss(id, slot, AnchorLost)
      }
    }
  }
  ran
}

///|
impl LayerHooks for LayerCtl with fn settle_stage(self, lifecycle) {
  let committed = self.commit()
  let ran = lifecycle && self.lifecycle()
  if committed || ran {
    LayerHooks::sync_tooltip(self)
  }
  committed || ran || self.dirty
}

///|
impl LayerHooks for LayerCtl with fn pending(self) {
  self.dirty || !self.exit_done.is_empty() || !self.deferred_lost.is_empty()
}

///|
impl LayerHooks for LayerCtl with fn layout(self, vw, vh, shaper) {
  self.driver.scene.layout_layer_stack(vw, vh, shaper)
}

///|
impl LayerHooks for LayerCtl with fn place(self, vw, vh, shaper, budget) {
  let lost = self.driver.scene.place_overlay_layers(vw, vh, shaper)
  let mut left = budget
  let mut ran = false
  for item in lost {
    let (id, scope, slot) = item
    guard scope == layer_action_scope else { continue }
    if left > 0 {
      left = left - 1
      if self.current(slot, id) is Some(_) {
        ran = true
        self.dismiss(id, slot, AnchorLost)
      }
    } else {
      self.deferred_lost.push(item)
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
  for item in scene.completed_exit_layers() {
    let (id, scope, slot) = item
    if scope == layer_action_scope && !self.exit_done.iter().any(e => e.1 == id) {
      self.exit_done.push((slot, id))
    }
  }
}

///|
impl LayerHooks for LayerCtl with fn pointer(self, x, y, phase, button) {
  let d = self.driver
  let scene = d.scene
  if button is Secondary {
    if phase is Down &&
      scene.check_outside_click_accepted(x, y)
      is DismissOutside(id, scope, slot) &&
      scope == layer_action_scope {
      self.dismiss(id, slot, OutsideClick)
    }
    return false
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
        DismissOutside(id, scope, slot) => {
          self.swallow = true
          d.pressed = 0UL
          if scope == layer_action_scope {
            self.dismiss(id, slot, OutsideClick)
          }
          true
        }
        BlockedByModal => {
          self.swallow = true
          d.pressed = 0UL
          true
        }
        _ => false
      }
    Move => {
      scene.apply_pointer(0U, Move, x, y) |> ignore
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
  match scene.unpublished_modal_dismiss() {
    Some((scope, slot)) if scope == layer_action_scope =>
      match self.row(slot) {
        Some(r) => {
          if r.inst is Some(i) {
            self.dismiss(i.wrapper.id(), slot, Cancel)
          }
          return true
        }
        None => return true
      }
    _ => ()
  }
  let (view, floor) = scene.accepted_layer_view()
  for k = view.length() - 1; k >= 1; k = k - 1 {
    let (id, li, flags, scope, slot) = view[k]
    if (flags & (@engine.layer_flag_exiting | @engine.layer_flag_passive)) != 0U ||
      scope != layer_action_scope {
      continue
    }
    guard self.rows.get(slot) is Some(r) &&
      (r.on_dismiss is Some(_) || r.spec.modal) else {
      continue
    }
    // The topmost published layer that handles Cancel takes it, even when it has
    // since closed: nothing below it receives the key before the next `Accepted`.
    guard li >= floor &&
      self.current(slot, id) is Some(_) &&
      LayerHooks::eligible(self, id) else {
      return true
    }
    let f = scene.focused_id()
    let layer = scene.layer_index_of(id)
    if f.is_present() && scene.layer_index_of(f) == layer {
      match scene.resolve_keymap_dispatch(chord) {
        Command(hit, s, a, cmd) if scene.layer_index_of(hit) == layer => {
          d.outbox.push(Command(cmd, s, a))
          return true
        }
        Dismiss(hit, _, _) if hit != id && scene.layer_index_of(hit) == layer =>
          return true
        _ => ()
      }
    }
    self.dismiss(id, slot, Cancel)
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
impl LayerHooks for LayerCtl with fn keys_blocked(self) {
  self.driver.scene.unpublished_modal_dismiss() is Some(_)
}
