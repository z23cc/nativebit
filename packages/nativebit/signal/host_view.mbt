///|
/// An opaque identity for one mounted view in one window session.
#derive(Eq, Debug)
pub struct HostViewId {
  session : UInt64
  window : UInt64
  node : @engine.StableId
  instance : UInt64
}

///|
/// The stable identity packed as it appears in NBAX.
pub fn HostViewId::ax_id(self : HostViewId) -> UInt64 {
  engine_pack(self.node)
}

///|
#derive(Eq, Debug)
pub(all) enum HostDirection {
  Forward
  Backward
}

///|
#derive(Eq, Debug)
pub(all) enum HostFailure {
  Unsupported
  Unavailable(String)
  Overlap
  NonUniformScale
  NonAxisAligned
  Opacity
  Clip
}

///|
/// The platform reports whether the object is ready and has a native tab stop.
#derive(Eq, Debug)
pub(all) enum HostReadiness {
  Creating
  Ready(Bool)
  Failed(HostFailure)
}

///|
/// The state published with the accepted frame, including presentation fallbacks.
#derive(Eq, Debug)
pub(all) enum HostViewState {
  Creating
  Ready
  Failed(HostFailure)
  Suspended
}

///|
/// Only the platform implementation knows the object. Every create, including
/// asynchronous or unsuccessful creation, has one matching destroy.
pub(all) struct HostViewFactory {
  create : (HostViewId) -> HostReadiness
  destroy : (HostViewId) -> Unit
  suspend : (HostViewId, Bool) -> Unit
  /// None restores the last child and selection after a temporary focus change.
  enter : (HostViewId, HostDirection?) -> Unit
  give_up : (HostViewId) -> Unit
}

///|
pub struct HostReport {
  id : HostViewId
  state : HostViewState
  focusable : Bool
}

///|
pub struct HostPlacement {
  id : HostViewId
  box : @engine.HostBox
}

///|
/// Test device pixels against the exact visible and interactive region.
pub fn HostPlacement::contains(
  self : HostPlacement,
  x : Float,
  y : Float,
) -> Bool {
  self.box.contains(x, y)
}

///|
/// Frozen alongside the corresponding NBFP and optional NBEX packets.
/// In paint order. A missing placement leaves its normal placeholder in place.
pub struct HostFrame {
  frame_id : UInt32
  metrics_gen : UInt32
  scale : Float
  placements : ReadOnlyArray[HostPlacement]
  reports : ReadOnlyArray[HostReport]
}

///|
priv struct HostEntry {
  id : HostViewId
  factory : HostViewFactory
  mut live : Bool
  mut depth : Int32
  state : Signal[HostViewState]
  mut reported : HostReadiness
  mut focusable : Bool
  mut awake : Bool
}

///|
struct HostViews {
  ext : WorkbenchExt
  session : UInt64
  window : UInt64
  mut serial : UInt64
  mut closed : Bool
  opacity : Bool
  rounds : Int32
  mut changed : Bool
  entries : Map[(Int32, UInt32), HostEntry]
  mut pending : HostFrame?
  mut shown : HostFrame?
  mut focused : HostViewId?
  mut native_origin : HostViewId?
}

///|
/// Install before building the first node. The host supplies a fresh session
/// on restart. An ordinary window still installs WorkbenchExt directly.
pub fn WorkbenchExt::install_host_views(
  self : WorkbenchExt,
  session~ : UInt64,
  window~ : UInt64,
  opacity~ : Bool = true,
  rounds~ : Int32 = 9,
) -> HostViews? {
  guard self.driver.ext is None else { return None }
  let views : HostViews = {
    ext: self,
    session,
    window,
    serial: 0UL,
    closed: false,
    opacity,
    rounds,
    changed: false,
    entries: Map([]),
    pending: None,
    shown: None,
    focused: None,
    native_origin: None,
  }
  let board = self.driver.picture_board()
  let work : PictureWork = {
    desk: None,
    suspend: () => views.hide(),
    ready: _ => false,
    settle: _ => false,
    pending: _ => false,
    work: _ => (),
    close: () => views.shutdown(),
  }
  let base = self.hook()
  guard self.install_hook({
    ..base,
    needs_frame: () => views.changed || (base.needs_frame)(),
    on_submit: res => {
      (base.on_submit)(res)
      views.settle(res)
    },
    teardown: () => {
      if board.works.search_by(w => physical_equal(w, work)) is Some(i) {
        board.works.remove(i) |> ignore
      }
      views.shutdown()
      (base.teardown)()
    },
    // A view takes focus with the frame that shows it: the frame says so when it is staged, and the
    // live node follows when the window shows it.
    stage_accepted: base.stage_accepted.map(stage => {
      (w, h) => {
        let staged = stage(w, h)
        if views.pending is Some(frame) {
          for r in frame.reports {
            staged.set_control_bits(
              r.id.node,
              host_focus_bits,
              host_focus_flags(r.focusable, frame.inert(r.id)),
            )
          }
        }
        staged
      }
    }),
    before_accept: () => {
      if views.pending is Some(frame) {
        for r in frame.reports {
          views.set_focusable(r, inert=frame.inert(r.id))
        }
      }
      (base.before_accept)()
    },
    encode: (w, h, s, c) => views.encode(w, h, s, c),
  }) else {
    return None
  }
  self.driver.focus_hook().native_focus = Some((backwards, wrapped) => {
    views.sync_focus(backwards, wrapped~)
  })
  board.works.push(work)
  Some(views)
}

///|
pub fn HostViews::staged(self : HostViews) -> HostFrame? {
  self.pending
}

///|
/// During replay after showing a window, a retired placement id (state is None)
/// must paint its placeholder. Never open a hole for a retired object.
pub fn HostViews::accepted(self : HostViews) -> HostFrame? {
  self.shown
}

///|
fn HostViews::lookup(self : HostViews, id : HostViewId) -> HostEntry? {
  guard !self.closed &&
    self.entries.get((id.node.idx, id.node.gen)) is Some(e) &&
    e.live &&
    e.id == id &&
    self.ext.driver.scene.is_valid(id.node) else {
    return None
  }
  Some(e)
}

///|
/// A tracked read. None means the identity has retired.
pub fn HostViews::state(self : HostViews, id : HostViewId) -> HostViewState? {
  self.lookup(id).map(e => e.state.get())
}

///|
/// Called on the window thread. Never changes an already staged packet.
pub fn HostViews::report(
  self : HostViews,
  id : HostViewId,
  readiness : HostReadiness,
) -> Bool {
  guard self.lookup(id) is Some(e) else { return false }
  if e.reported != readiness {
    e.reported = readiness
    if self.shown is Some(_) || self.ext.driver.is_occluded() {
      self.sync_awake(e)
    }
    self.changed = true
    self.ext.driver.scene.mark_dirty(@engine.dirty_paint)
  }
  true
}

///|
fn HostViews::fallback(
  self : HostViews,
  box : @engine.HostBox,
  rows : Array[HostPlacement],
) -> HostFailure? {
  match box.transform {
    NonAxisAligned => return Some(NonAxisAligned)
    NonUniformScale => return Some(NonUniformScale)
    Uniform => ()
  }
  if box.opacity < 1 && !self.opacity {
    return Some(Opacity)
  }
  if box.clip_missing || box.rounds.length() > self.rounds {
    return Some(Clip)
  }
  if rows.iter().any(row => row.box.scissor.intersect(box.scissor) is Some(_)) {
    return Some(Overlap)
  }
  None
}

///|
fn HostViews::encode(
  self : HostViews,
  w : Float,
  h : Float,
  scale : Float,
  clear : @nb.Color,
) -> StagedExtPacket? raise @engine.PacketError {
  let ext = self.ext
  let scene = ext.driver.scene
  self.pending = None
  self.changed = false
  if self.entries.is_empty() &&
    (
      self.shown is None ||
      (self.shown is Some({ placements: p, .. }) && p.is_empty())
    ) {
    return ext.encode(w, h, scale, clear)
  }
  ext.prepare_paint(false, w, h)
  let nodes = []
  for _, e in self.entries {
    if e.live {
      nodes.push(e.id.node)
    }
  }
  let (base, extra, caps, boxes) = ext.encode_pictures(scale, (
    caps,
    surface_revs,
  ) => {
    scene.encode_host_views(
      w,
      h,
      scale,
      clear,
      caps,
      nodes,
      id => ext.driver.takes_pointer(id, observers=true),
      surface_revs~,
    )
  })
  let metrics = (ext.metrics_gen)()
  let rows : Array[HostPlacement] = []
  let reports : Array[HostReport] = []
  // Only the highest intersecting native layer can show through the top surface.
  for i = boxes.length() - 1; i >= 0; i = i - 1 {
    let box = boxes[i]
    let entry = self.entries[(box.node.idx, box.node.gen)]
    let id = entry.id
    guard entry.reported is Ready(focusable) else { continue }
    if self.fallback(box, rows) is Some(reason) {
      reports.push({ id, state: Failed(reason), focusable: false, })
    } else {
      reports.push({ id, state: Ready, focusable, })
      rows.push({ id, box, })
    }
  }
  for _, e in self.entries {
    if !e.live || reports.iter().any(r => r.id == e.id) {
      continue
    }
    let state : HostViewState = match e.reported {
      Creating => Creating
      Failed(reason) => Failed(reason)
      Ready(_) => Suspended
    }
    reports.push({ id: e.id, state, focusable: false, })
  }
  rows.rev_in_place()
  self.pending = Some({
    frame_id: scene.frame_id(),
    metrics_gen: metrics,
    scale,
    placements: ReadOnlyArray::from_array(rows),
    reports: ReadOnlyArray::from_array(reports),
  })
  ext.staged_caps = caps
  let sidecar = if caps != 0U { Some(extra) } else { None }
  Some(
    StagedExtPacket::new(
      base,
      sidecar?,
      required_caps=caps,
      metrics_gen=metrics,
    ),
  )
}

///|
fn HostViews::settle(self : HostViews, res : @engine.SubmitResult) -> Unit {
  if res is Accepted {
    self.shown = self.pending
    if self.shown is Some(frame) {
      for r in frame.reports {
        self.publish(r)
      }
    }
    self.sync_focus(None)
  }
  self.pending = None
  self.collect()
}

///|
/// The control flags of a host view that its frame decides.
let host_focus_bits : UInt32 = @engine.ctrl_focusable | @engine.ctrl_skip_tab

///|
fn host_focus_flags(focusable : Bool, inert : Bool) -> UInt32 {
  (if focusable { @engine.ctrl_focusable } else { 0U }) |
  (if inert { @engine.ctrl_skip_tab } else { 0U })
}

///|
fn HostFrame::inert(self : HostFrame, id : HostViewId) -> Bool {
  self.placements.any(p => p.id == id && p.box.inert)
}

///|
fn HostViews::set_focusable(
  self : HostViews,
  r : HostReport,
  inert~ : Bool = false,
) -> Unit {
  guard self.lookup(r.id) is Some(e) else { return }
  // The host may have taken it back while the window drew the frame.
  e.focusable = r.focusable && e.reported is Ready(true)
  let scene = self.ext.driver.scene
  let old = scene.declared_control_flags(r.id.node)
  let flags = (old & host_focus_bits.lnot()) |
    host_focus_flags(e.focusable, inert)
  if flags != old {
    scene.set_control_flags(r.id.node, flags) |> ignore
  }
}

///|
fn HostViews::publish(self : HostViews, r : HostReport) -> Unit {
  guard self.lookup(r.id) is Some(e) else { return }
  e.state.set_if_changed(r.state) |> ignore
  self.sync_awake(e)
}

///|
/// Readiness can arrive during a retry or while the window is hidden.
fn HostViews::sync_awake(self : HostViews, e : HostEntry) -> Unit {
  guard e.reported is Ready(_) else {
    e.awake = true
    return
  }
  let awake = !self.ext.driver.is_occluded() &&
    self.shown is Some(frame) &&
    frame.placements.any(p => p.id == e.id)
  if e.awake != awake {
    e.awake = awake
    self.with_live(e.id, () => (e.factory.suspend)(e.id, !awake)) |> ignore
  }
}

///|
fn HostViews::hide(self : HostViews) -> Unit {
  if self.shown is Some(frame) {
    for r in frame.reports {
      if r.state is Ready {
        self.publish({ ..r, state: Suspended, focusable: false, })
      }
    }
  }
}

///|
/// The window routes a Tab not consumed by native content through this method.
pub fn HostViews::tab(self : HostViews, dir : HostDirection) -> Unit {
  let d = self.ext.driver
  guard !self.closed && !d.is_occluded() else { return }
  let mods = if dir is Backward { @engine.mod_shift } else { 0U }
  d.push_key(KeyInput::key(@engine.vk_tab, mods~)) |> ignore
}

///|
/// Reconcile from scene focus after every input path and after frame-driven focus changes.
fn HostViews::sync_focus(
  self : HostViews,
  backwards : Bool?,
  wrapped~ : Bool = false,
) -> Unit {
  guard !self.closed else { return }
  let d = self.ext.driver
  let node = d.scene.focused_id()
  let next = if self.entries.get((node.idx, node.gen)) is Some(e) &&
    e.live &&
    e.focusable &&
    e.awake &&
    e.reported is Ready(true) &&
    self.interactive(e.id) {
    Some(e.id)
  } else {
    None
  }
  let old = self.focused
  guard next != old || wrapped else { return }
  self.focused = next
  if self.native_origin is Some(id) && next == Some(id) {
    return
  }
  if old != next && old is Some(id) && self.lookup(id) is Some(e) {
    self.with_live(id, () => (e.factory.give_up)(id)) |> ignore
  }
  if self.focused == next && next is Some(id) && self.lookup(id) is Some(e) {
    let dir : HostDirection? = backwards.map(b => {
      if b {
        Backward
      } else {
        Forward
      }
    })
    self.with_live(id, () => (e.factory.enter)(id, dir)) |> ignore
  }
}

///|
fn HostViews::interactive(self : HostViews, id : HostViewId) -> Bool {
  self.shown is Some(frame) &&
  frame.placements.any(p => p.id == id && !p.box.inert)
}

///|
/// Refresh the native tab stop without overwriting an asynchronous failure.
pub fn HostViews::tab_stop(
  self : HostViews,
  id : HostViewId,
  enabled : Bool,
) -> Unit {
  if self.lookup(id) is Some(e) && e.reported is Ready(_) {
    self.report(id, Ready(enabled)) |> ignore
  }
}

///|
/// A primary native press is observed, never captured or replayed by the scene.
pub fn HostViews::observe_press(self : HostViews, x : Float, y : Float) -> Unit {
  let d = self.ext.driver
  d.push_app_input(d.root_scope(), () => {
    if !self.closed && d.focus_hook is Some(h) {
      (h.press_outside)(x, y) |> ignore
    }
  })
  |> ignore
}

///|
/// Native content already has focus. Update the scene without echoing the transfer.
pub fn HostViews::native_focus(self : HostViews, id : HostViewId) -> Bool {
  guard self.lookup(id) is Some(e) &&
    e.awake &&
    e.reported is Ready(_) &&
    self.interactive(id) &&
    !self.ext.driver.is_occluded() else {
    return false
  }
  if !e.focusable || e.reported is Ready(false) {
    self.report(id, Ready(true)) |> ignore
    self.set_focusable({ id, state: Ready, focusable: true, })
  }
  let prev = self.native_origin
  self.native_origin = Some(id)
  let ok = self.ext.driver.focus_id(id.node)
  self.native_origin = prev
  ok
}

///|
/// Called when the platform's first/last focusable child traverses out.
pub fn HostViews::leave(
  self : HostViews,
  id : HostViewId,
  dir : HostDirection,
) -> Bool {
  guard self.lookup(id) is Some(e) &&
    e.focusable &&
    self.ext.driver.scene.focused_id() == id.node else {
    return false
  }
  self.tab(dir)
  true
}

///|
/// The native object must remain available for an already submitted picture
/// until the accepting frame covers its old hole or the window closes.
fn HostViews::collect(self : HostViews) -> Unit {
  let retired : Array[HostEntry] = []
  for _, e in self.entries {
    if e.live || e.depth != 0 {
      continue
    }
    if self.shown is Some(f) && f.placements.any(p => p.id == e.id) {
      continue
    }
    if self.pending is Some(f) && f.placements.any(p => p.id == e.id) {
      continue
    }
    retired.push(e)
  }
  for e in retired {
    self.entries.remove((e.id.node.idx, e.id.node.gen))
  }
  for e in retired {
    (e.factory.destroy)(e.id)
  }
}

///|
fn HostViews::shutdown(self : HostViews) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  if self.ext.driver.focus_hook is Some(h) {
    h.native_focus = None
  }
  self.focused = None
  self.shown = None
  self.pending = None
  for _, e in self.entries {
    e.live = false
  }
  self.collect()
}

///|
/// Enter a callback only for the live identity. Detaching inside the callback
/// invalidates it immediately and defers destruction until the outermost return.
pub fn HostViews::with_live(
  self : HostViews,
  id : HostViewId,
  f : () -> Unit,
) -> Bool {
  guard self.lookup(id) is Some(e) else { return false }
  e.depth += 1
  f()
  e.depth -= 1
  if !e.live {
    self.collect()
  }
  true
}

///|
/// Creates a leaf with a named placeholder. None means the node could not be mounted.
pub fn HostViews::host_view(
  self : HostViews,
  sc : Scope,
  parent : NodeHandle,
  key : UInt64,
  factory : HostViewFactory,
  label~ : String,
  layout~ : @engine.LayoutStyle,
  radius~ : Float = 0.0,
  placeholder~ : @nb.Color = @nb.Color::rgb(224, 224, 224),
) -> (NodeHandle, HostViewId?) {
  let d = self.ext.driver
  let node = NodeHandle::box(sc, d.scene, key, layout~, paint={
    ..@engine.PaintStyle::default(),
    bg: placeholder,
    radius: @nb.Corners::all(radius.max(0.0)),
  })
  guard !self.closed &&
    physical_equal(parent.scene(), d.scene) &&
    parent.append(node) else {
    return (node, None)
  }
  node.child_owner = HostLeaf
  d.set_ax_role(node, Some(Group)) |> ignore
  d.set_ax_label(node, label) |> ignore
  d.scene.set_control_flags(
    node.id(),
    @engine.ctrl_host_view |
    @engine.ctrl_clip_rounded |
    @engine.ctrl_pointer_barrier,
  )
  |> ignore
  self.serial += 1UL
  let id : HostViewId = {
    session: self.session,
    window: self.window,
    node: node.id(),
    instance: self.serial,
  }
  let entry : HostEntry = {
    id,
    factory,
    live: true,
    depth: 0,
    reported: Creating,
    focusable: false,
    awake: true,
    state: sc.signal(Creating),
  }
  self.entries[(id.node.idx, id.node.gen)] = entry
  sc.on_cleanup(() => {
    entry.live = false
    self.collect()
  })
  self.with_live(id, () => {
    let result = (factory.create)(id)
    if entry.reported is Creating {
      self.report(id, result) |> ignore
    }
  })
  |> ignore
  (node, if entry.live { Some(id) } else { None })
}

///|
/// A platform click or focus notification can arrive during frame publication.
pub fn HostViews::native_input(
  self : HostViews,
  instance : UInt64,
  kind : Int32,
  x : Float,
  y : Float,
) -> Unit {
  guard self.shown is Some(frame) else { return }
  for row in frame.placements {
    guard row.id.instance == instance &&
      !row.box.inert &&
      self.lookup(row.id) is Some(_) else {
      continue
    }
    if kind == 0 {
      self.observe_press(x, y)
    } else if kind == 1 {
      let d = self.ext.driver
      d.push_app_input(d.root_scope(), () => self.native_focus(row.id) |> ignore)
      |> ignore
    }
    return
  }
}
