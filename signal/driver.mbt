///|
/// The frame driver: one `engine::Scene`, one reactive `Graph`, and the two
/// rules that keep an untrusted or mid-flight frame from tearing the one on
/// screen.
///
/// 1. *Accepted / Retry double buffering.* Effects only ever run while the
///    write gate is open, and the gate is shut for the whole time a frame is in
///    flight. A `Retry` keeps it shut, so a signal written during the retry —
///    or an effect registered during it — stays queued and the packet already
///    submitted cannot change underneath the host.
/// 2. *Structural refusal before the first node.* A proposal arrives as plain
///    data, including whatever privileges it would like. `admit_proposal` is
///    the only way in, and it answers from the spec alone: a refusal never
///    reaches `Scene::create_box`, so the layers, `inert_floor`, focus traps,
///    root `Clip` and node slots of the live scene are untouched.

///|
pub(all) enum FramePhase {
  Idle
  InFlight
}

///|
#derive(Eq, Debug)
pub(all) enum FrameOutcome {
  /// A fresh frame was staged: effects ran, layout settled and the packet was
  /// encoded. Carries the cumulative staged-frame count.
  Staged(Int32)
  /// The previous frame is still in flight. No effect ran and no `Scene` field
  /// changed, so the packet in flight is still the one the host holds.
  HeldForRetry
  /// Nothing is mounted yet.
  NoRoot
  /// The tree is too large for one NBFP packet. The scene is left staged.
  EncodeFailed
}

///|
/// Why an untrusted subtree was refused.
#derive(Eq, Debug)
pub(all) enum RejectReason {
  LayerRequested
  ModalInertFloorRequested
  FocusTrapRequested
  RootClipCancelled
  /// `(requested_nodes, budget)`, the container node included.
  NodeBudgetExceeded(Int32, Int32)
  /// A frame is in flight; admitting now would mutate a submitted scene.
  FrameInFlight
}

///|
/// An untrusted subtree as it arrives from a panel script or a plugin: data,
/// plus the privileges it asks for.
#derive(Eq, Debug)
pub(all) struct ProposalSpec {
  key : UInt64
  want_layer : Bool
  want_modal_inert_floor : Bool
  want_focus_trap : Bool
  want_root_overflow : @engine.Overflow?
  rows : Array[String]
}

///|
/// A proposal that asks for no privileges at all.
pub fn ProposalSpec::benign(key : UInt64, rows : Array[String]) -> ProposalSpec {
  {
    key,
    want_layer: false,
    want_modal_inert_floor: false,
    want_focus_trap: false,
    want_root_overflow: None,
    rows,
  }
}

///|
/// Total nodes an admitted proposal may occupy, its own container included.
pub let proposal_node_budget : Int32 = 64

///|
pub struct SceneDriver {
  priv scene : @engine.Scene
  priv graph : Graph
  priv root_scope : Scope
  priv lists : Array[VirtualListHandle]
  priv rejections : Array[RejectReason]
  priv mut phase : FramePhase
  priv mut root : NodeHandle?
  priv mut vw : Float
  priv mut vh : Float
  priv mut staged : Int32
  priv mut accepted : Int32
  priv mut retried : Int32
  priv mut effect_runs_in_frame : Int32
  priv mut layout_runs : Int32
  priv mut packet_len : Int32
  priv mut packet_digest : UInt64
  priv mut proposal_parent : NodeHandle?
  priv mut proposal_scope : Scope?
  priv mut proposal_slot : Int32
}

///|
pub fn SceneDriver::new(
  graph : Graph,
  viewport_w~ : Float = 900.0,
  viewport_h~ : Float = 600.0,
) -> SceneDriver {
  {
    scene: @engine.Scene::new(),
    graph,
    root_scope: Scope::root(graph),
    lists: [],
    rejections: [],
    phase: Idle,
    root: None,
    vw: viewport_w,
    vh: viewport_h,
    staged: 0,
    accepted: 0,
    retried: 0,
    effect_runs_in_frame: 0,
    layout_runs: 0,
    packet_len: -1,
    packet_digest: 0UL,
    proposal_parent: None,
    proposal_scope: None,
    proposal_slot: -1,
  }
}

///|
pub fn SceneDriver::scene(self : SceneDriver) -> @engine.Scene {
  self.scene
}

///|
pub fn SceneDriver::graph(self : SceneDriver) -> Graph {
  self.graph
}

///|
/// The scope the mounted root and everything the driver owns hangs off.
pub fn SceneDriver::root_scope(self : SceneDriver) -> Scope {
  self.root_scope
}

///|
pub fn SceneDriver::phase(self : SceneDriver) -> FramePhase {
  self.phase
}

///|
pub fn SceneDriver::staged_frames(self : SceneDriver) -> Int32 {
  self.staged
}

///|
pub fn SceneDriver::accepted_frames(self : SceneDriver) -> Int32 {
  self.accepted
}

///|
pub fn SceneDriver::held_frames(self : SceneDriver) -> Int32 {
  self.retried
}

///|
pub fn SceneDriver::effect_runs_in_frame(self : SceneDriver) -> Int32 {
  self.effect_runs_in_frame
}

///|
pub fn SceneDriver::layout_runs(self : SceneDriver) -> Int32 {
  self.layout_runs
}

///|
pub fn SceneDriver::viewport(self : SceneDriver) -> (Float, Float) {
  (self.vw, self.vh)
}

///|
/// Length of the staged NBFP packet, or `-1` when encoding failed.
pub fn SceneDriver::staged_packet_len(self : SceneDriver) -> Int32 {
  self.packet_len
}

///|
/// FNV-1a over the staged NBFP packet, so a test can assert the frame in flight
/// is byte-stable across a `Retry` without copying it out.
pub fn SceneDriver::staged_packet_digest(self : SceneDriver) -> UInt64 {
  self.packet_digest
}

///|
pub fn SceneDriver::rejections(self : SceneDriver) -> Array[RejectReason] {
  self.rejections
}

///|
/// Mounts the trusted root and takes ownership of its `Clip`.
///
/// Only this path may declare a focus trap, because only the application owns
/// the window's keyboard containment.
pub fn SceneDriver::mount_root(
  self : SceneDriver,
  key : UInt64,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
  focus_scope_flags~ : UInt32 = 0U,
) -> NodeHandle {
  let node = NodeHandle::box(self.root_scope, self.scene, key, layout={
    ..layout,
    overflow: Clip,
  })
  node.lock_clip()
  self.scene.set_root_node(node.id()) |> ignore
  if focus_scope_flags != 0U {
    self.scene.set_focus_scope(node.id(), focus_scope_flags) |> ignore
  }
  self.root = Some(node)
  self.scene.mark_dirty(@engine.dirty_view)
  node
}

///|
pub fn SceneDriver::root(self : SceneDriver) -> NodeHandle? {
  self.root
}

///|
/// Registers a `VirtualList` for per-frame window convergence.
pub fn SceneDriver::track_virtual_list(
  self : SceneDriver,
  list : VirtualListHandle,
) -> Unit {
  self.lists.push(list)
}

///|
/// Lays out only when the engine still has layout work.
///
/// `needs_layout` — not the `dirty_layout` bit — is the condition, because a
/// change inside a Relayout Boundary deliberately leaves that bit clear and is
/// settled by the in-place re-placement queue instead.
fn[T : @engine.TextLayoutPort] SceneDriver::run_layout(
  self : SceneDriver,
  shaper : T,
) -> Unit {
  if self.scene.needs_layout() {
    self.scene.layout(self.vw, self.vh, shaper)
    self.scene.clear_dirty(@engine.dirty_layout)
    self.layout_runs = self.layout_runs + 1
  }
}

///|
/// Stages the next frame.
///
/// While a frame is in flight this returns `HeldForRetry` having run nothing
/// and written nothing, which is what keeps a `Retry` from tearing it.
///
/// Otherwise: drain the effect queue, lay out, converge every tracked
/// `VirtualList` against the laid-out viewport, settle the focus scopes, and
/// encode. Convergence runs after layout on purpose —
/// `virtual_list_needs_bucket` and `reveal_virtual_list_row` both read the
/// list's measured height, which is zero before the first pass.
pub fn[T : @engine.TextLayoutPort] SceneDriver::begin_frame(
  self : SceneDriver,
  viewport_w : Float,
  viewport_h : Float,
  scale : Float,
  clear_color : @nb.Color,
  shaper : T,
) -> FrameOutcome {
  if self.phase is InFlight {
    self.retried = self.retried + 1
    return HeldForRetry
  }
  guard self.root is Some(_) else { return NoRoot }
  if viewport_w != self.vw || viewport_h != self.vh {
    self.vw = viewport_w
    self.vh = viewport_h
    self.scene.mark_dirty(@engine.dirty_layout)
  }
  self.effect_runs_in_frame = self.graph.flush()
  self.run_layout(shaper)
  let mut converged = false
  for list in self.lists {
    if list.converge() > 0 {
      converged = true
    }
  }
  if converged {
    self.effect_runs_in_frame = self.effect_runs_in_frame + self.graph.flush()
    self.run_layout(shaper)
  }
  if self.scene.settle_focus_scopes(self.vw, self.vh) {
    self.run_layout(shaper)
  }
  self.scene.clear_dirty(@engine.dirty_view)
  let packet : FixedArray[Byte]? = Some(
    self.scene.encode(viewport_w, viewport_h, scale, clear_color),
  ) catch {
    _ => None
  }
  guard packet is Some(bytes) else {
    self.packet_len = -1
    self.packet_digest = 0UL
    return EncodeFailed
  }
  self.packet_len = bytes.length()
  self.packet_digest = fnv1a(bytes)
  self.phase = InFlight
  self.graph.write_gate_closed = true
  self.staged = self.staged + 1
  Staged(self.staged)
}

///|
/// Settles the frame.
///
/// `Accepted` promotes the staged hit and keymap tables and reopens the write
/// gate.
///
/// `Retry` means "send that packet again": the frame deliberately stays in
/// flight, so the next `begin_frame` reports `HeldForRetry` rather than staging
/// newer state over a packet the host is still holding. That is the whole
/// double-buffering guarantee.
///
/// Every other result asks for a *different* packet — `NeedFull`,
/// `NeedReshape` and `NeedIconRefresh` all mark the scene dirty inside
/// `Scene::on_submit_result`, and `UnsupportedFeature` retires the frame. The
/// gate therefore reopens so the next `begin_frame` can re-stage, but the
/// accepted tables are NOT promoted: nothing was accepted.
pub fn SceneDriver::on_submit_result(
  self : SceneDriver,
  res : @engine.SubmitResult,
) -> Unit {
  if self.phase is Idle {
    return
  }
  self.scene.on_submit_result(res, self.vw, self.vh)
  if res is Accepted {
    self.scene.publish_accepted_keymap()
    self.accepted = self.accepted + 1
  }
  if !(res is Retry) {
    self.phase = Idle
    self.graph.write_gate_closed = false
  }
}

///|
/// One full `Accepted` frame. Most call sites want this.
pub fn[T : @engine.TextLayoutPort] SceneDriver::frame(
  self : SceneDriver,
  shaper : T,
  viewport_w? : Float,
  viewport_h? : Float,
  scale~ : Float = 1.0,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
) -> FrameOutcome {
  let w = viewport_w.unwrap_or(self.vw)
  let h = viewport_h.unwrap_or(self.vh)
  let outcome = self.begin_frame(w, h, scale, clear_color, shaper)
  self.on_submit_result(Accepted)
  outcome
}

///|
fn fnv1a(bytes : FixedArray[Byte]) -> UInt64 {
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 0x100000001b3UL
  }
  h
}

///|
/// The only entry an untrusted subtree has.
///
/// Returns the refusals; an empty array means the subtree was admitted into
/// `parent`'s next child region. Every check answers from `spec` alone, so a
/// refused proposal never allocates a slot, and a repeated admit releases the
/// previous proposal's scope — but only after the new one has passed, so a
/// rejected replacement cannot take the live one down with it.
pub fn SceneDriver::admit_proposal(
  self : SceneDriver,
  parent : NodeHandle,
  spec : ProposalSpec,
) -> Array[RejectReason] {
  let reasons : Array[RejectReason] = []
  if self.phase is InFlight {
    reasons.push(FrameInFlight)
  }
  if spec.want_layer {
    reasons.push(LayerRequested)
  }
  if spec.want_modal_inert_floor {
    reasons.push(ModalInertFloorRequested)
  }
  if spec.want_focus_trap {
    reasons.push(FocusTrapRequested)
  }
  if spec.want_root_overflow is Some(of) && !(of is Clip) {
    reasons.push(RootClipCancelled)
  }
  // The container is a node too: a proposal of exactly `budget` rows would
  // otherwise occupy `budget + 1` slots.
  let requested = spec.rows.length() + 1
  if requested > proposal_node_budget {
    reasons.push(NodeBudgetExceeded(requested, proposal_node_budget))
  }
  if reasons.length() > 0 {
    for r in reasons {
      self.rejections.push(r)
    }
    return reasons
  }
  if self.proposal_scope is Some(old) {
    old.dispose()
    self.proposal_scope = None
  }
  let same_parent = match self.proposal_parent {
    Some(p) => physical_equal(p, parent)
    None => false
  }
  if !same_parent || self.proposal_slot < 0 {
    self.proposal_slot = parent.reserve_slot()
    self.proposal_parent = Some(parent)
  }
  let scope = self.root_scope.child()
  self.proposal_scope = Some(scope)
  let container = NodeHandle::box(scope, self.scene, spec.key, layout={
    ..@engine.LayoutStyle::default(),
    direction: Column,
  })
  for i, row in spec.rows {
    let child = NodeHandle::text(
      scope,
      self.scene,
      virtual_list_row_key(spec.key, i),
      row,
      layout=@engine.LayoutStyle::default().with_h(Pt(18.0)),
    )
    container.append(child) |> ignore
  }
  parent.write_slot(self.proposal_slot, [container.id()]) |> ignore
  self.scene.mark_dirty(@engine.dirty_view)
  reasons
}

///|
/// The scope an admitted proposal lives in. Disposing it unmounts the subtree
/// and returns every slot it took.
pub fn SceneDriver::proposal_scope(self : SceneDriver) -> Scope? {
  self.proposal_scope
}

///|
/// Unmounts the current proposal, if any.
pub fn SceneDriver::revoke_proposal(self : SceneDriver) -> Bool {
  guard self.proposal_scope is Some(scope) else { return false }
  if self.proposal_parent is Some(p) && self.proposal_slot >= 0 {
    p.write_slot(self.proposal_slot, []) |> ignore
  }
  scope.dispose()
  self.proposal_scope = None
  true
}
