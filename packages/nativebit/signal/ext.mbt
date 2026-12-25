///|
/// The workbench extension of one window: presentation transforms and
/// springs, icons, offscreen surfaces and extended packets, plus the parts
/// other packages attach (a variable-height list, persistence, an inspector),
/// all installed as the driver's one `FrameExtHook`.
///
/// Nothing here is reachable from a driver that never installs it.
///
/// Frame order, per staged frame:
/// 1. `before_layout`: the attached parts, in attach order.
/// 2. `after_layout`: the parts; any `true` reruns effects and layout. After
///    the reruns, `finish_layout` gives the parts one read-only pass.
/// 3. `encode`: freed nodes are pruned, spring targets synchronized and
///    evaluated at the frame clock, icons resolved, and the extended encoder
///    run with the capabilities still in effect.
/// 4. An `Accepted` answer settles once, in presented space (springs, clips,
///    hits, hover, layers, exit layers); then `on_submit`: what a refusal
///    leaves owed, icon refresh, then the parts.
///
/// A hidden window runs no hook: logical targets written while hidden are
/// picked up by the first frame after it is shown, timed from that frame.
struct WorkbenchExt {
  driver : SceneDriver
  clock : () -> UInt64
  metrics_gen : () -> UInt32
  mut host_caps : UInt32
  mut effective_caps : UInt32
  mut icon_port : &@engine.IconPort?
  icons : IconCache
  surface_revs : Map[UInt64, UInt64]
  /// What `held_back_caps` said when the last frame was prepared.
  mut held_back : UInt32
  /// Springs declared per node, by `StableId` index and generation. The scene
  /// holds them only while motion is not reduced.
  springs : Map[(Int32, UInt32), Array[@engine.SpringSpec]]
  mut app_reduced : Bool
  mut motion : MotionBook?
  parts : Array[ExtPart]
  /// Capabilities the sidecar staged in flight needs, `0` for a base packet.
  mut staged_caps : UInt32
  /// The last accepted packet, by reference: staged bytes are frozen.
  mut accepted_base : FixedArray[Byte]?
  mut accepted_sidecar : FixedArray[Byte]?
  mut accepted_caps : UInt32
  /// `host_caps` when the last packet was accepted: what it is audited against.
  mut accepted_host_caps : UInt32
  mut accepted_count : Int32
  /// A base packet was refused, or a sidecar with nothing left to drop.
  mut aborted : Bool
  mut parts_dead : Bool
}

///|
/// A piece of frame work attached to a `WorkbenchExt`, called at the same
/// points as a `FrameExtHook` except `encode`, which the extension owns.
struct ExtPart {
  before_layout : (&@engine.TextLayoutPort) -> Unit
  after_layout : (&@engine.TextLayoutPort) -> Bool
  finish_layout : (&@engine.TextLayoutPort) -> Unit
  needs_frame : () -> Bool
  on_submit : (@engine.SubmitResult) -> Unit
  teardown : () -> Unit
  mut live : Bool
}

///|
pub fn ExtPart::new(
  before_layout? : (&@engine.TextLayoutPort) -> Unit,
  after_layout? : (&@engine.TextLayoutPort) -> Bool,
  finish_layout? : (&@engine.TextLayoutPort) -> Unit,
  needs_frame? : () -> Bool,
  on_submit? : (@engine.SubmitResult) -> Unit,
  teardown? : () -> Unit,
) -> ExtPart {
  {
    before_layout: before_layout.unwrap_or(_ => ()),
    after_layout: after_layout.unwrap_or(_ => false),
    finish_layout: finish_layout.unwrap_or(_ => ()),
    needs_frame: needs_frame.unwrap_or(() => false),
    on_submit: on_submit.unwrap_or(_ => ()),
    teardown: teardown.unwrap_or(() => ()),
    live: true,
  }
}

///|
/// An extension for `driver`, not yet installed. `clock` is the frame time
/// springs run on, the driver's frame clock (`set_frame_time_ns`) by default;
/// `metrics_gen` the text metrics generation extended packets are encoded
/// against.
pub fn WorkbenchExt::new(
  driver : SceneDriver,
  host_caps~ : UInt32 = 0U,
  clock? : () -> UInt64,
  metrics_gen? : () -> UInt32,
  icon_port? : &@engine.IconPort,
) -> WorkbenchExt {
  {
    driver,
    clock: clock.unwrap_or(() => driver.frame_ns),
    metrics_gen: metrics_gen.unwrap_or(() => 0U),
    host_caps,
    effective_caps: host_caps,
    icon_port,
    icons: IconCache::new(),
    surface_revs: Map([]),
    held_back: 0U,
    springs: Map([]),
    app_reduced: false,
    motion: None,
    parts: [],
    staged_caps: 0U,
    accepted_base: None,
    accepted_sidecar: None,
    accepted_caps: 0U,
    accepted_host_caps: 0U,
    accepted_count: 0,
    aborted: false,
    parts_dead: false,
  }
}

///|
pub fn WorkbenchExt::now_ns(self : WorkbenchExt) -> UInt64 {
  (self.clock)()
}

///|
pub fn WorkbenchExt::driver(self : WorkbenchExt) -> SceneDriver {
  self.driver
}

///|
/// Installs the extension as the driver's frame hook. `false` while a frame is
/// in flight (`SceneDriver::set_frame_ext`).
pub fn WorkbenchExt::install(self : WorkbenchExt) -> Bool {
  self.install_hook(self.hook())
}

///|
#inline
fn WorkbenchExt::install_hook(self : WorkbenchExt, hook : FrameExtHook) -> Bool {
  guard self.driver.set_frame_ext(Some(hook)) else { return false }
  self.driver.workbench = Some(self)
  if self.driver.pictures is Some(b) {
    (b.installed)(self.driver)
  }
  true
}

///|
/// Adds `part`; it runs from the next frame on, after the parts before it,
/// or before all of them with `first`. With `owner` it is detached when that
/// scope is disposed.
pub fn WorkbenchExt::attach(
  self : WorkbenchExt,
  part : ExtPart,
  owner? : Scope,
  first~ : Bool = false,
) -> Unit {
  if first {
    self.parts.insert(0, part)
  } else {
    self.parts.push(part)
  }
  if owner is Some(sc) {
    sc.on_cleanup(() => self.detach(part))
  }
}

///|
/// Removes `part`: it is called no more, from now on, and dropped at the
/// next frame start (never while the parts are being called).
pub fn WorkbenchExt::detach(self : WorkbenchExt, part : ExtPart) -> Unit {
  if part.live {
    part.live = false
    self.parts_dead = true
  }
}

///|
/// Number of attached parts.
pub fn WorkbenchExt::part_count(self : WorkbenchExt) -> Int32 {
  self.parts.iter().filter(p => p.live).count()
}

///|
fn WorkbenchExt::compact_parts(self : WorkbenchExt) -> Unit {
  if self.parts_dead {
    self.parts.retain(p => p.live)
    self.parts_dead = false
  }
}

///|
/// The capabilities the window reports. Resets any downgrade.
pub fn WorkbenchExt::set_host_caps(self : WorkbenchExt, caps : UInt32) -> Unit {
  self.host_caps = caps
  self.effective_caps = caps
  self.aborted = false
  self.icons.downgraded = false
  self.driver.scene.mark_dirty(@engine.dirty_paint)
}

///|
pub fn WorkbenchExt::host_caps(self : WorkbenchExt) -> UInt32 {
  self.host_caps
}

///|
/// The capabilities the next packet is encoded with: the host's, less what a
/// refusal took away.
pub fn WorkbenchExt::effective_caps(self : WorkbenchExt) -> UInt32 {
  self.effective_caps
}

///|
/// The last accepted packet: base bytes, sidecar (`None` for a base packet)
/// and the capabilities it was encoded with. The arrays are the frozen staged
/// ones, shared, not copied: read them, never write them.
pub fn WorkbenchExt::last_accepted(
  self : WorkbenchExt,
) -> (FixedArray[Byte], FixedArray[Byte]?, UInt32)? {
  match self.accepted_base {
    Some(base) => Some((base, self.accepted_sidecar, self.accepted_caps))
    None => None
  }
}

///|
/// `host_caps` as of the last accepted packet, the capabilities it is
/// audited against.
pub fn WorkbenchExt::accepted_host_caps(self : WorkbenchExt) -> UInt32 {
  self.accepted_host_caps
}

///|
/// The window refused a packet it cannot be made to take: a base packet, or a
/// sidecar with no capability left to drop. The driver halted; a workbench
/// host ends the window's rendering (`RenderAborted`). Cleared by the next
/// accepted packet or a change of `host_caps`.
pub fn WorkbenchExt::render_aborted(self : WorkbenchExt) -> Bool {
  self.aborted
}

///|
/// How many frames were accepted since the extension was installed.
pub fn WorkbenchExt::accepted_frames(self : WorkbenchExt) -> Int32 {
  self.accepted_count
}

///|
/// Binds the presentation transform of `node` and its state deltas. A
/// transform moves what is drawn and hit, never the layout. Does nothing for a node of another window.
pub fn WorkbenchExt::bind_transform(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> @engine.TransformStyle,
  deltas~ : Array[@engine.TransformDelta] = [],
) -> Unit {
  self.bind_placed(node, compute, (scene, id, v) => {
    scene.set_node_transform(id, v, deltas) |> ignore
  })
}

///|
/// Writes what `compute` answers for `node` to its scene, again on every change. All that place a
/// node come through here: a node of another window has the id of an unrelated one in this scene.
fn[T] WorkbenchExt::bind_placed(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> T,
  write : (@engine.Scene, @engine.StableId, T) -> Unit,
) -> Unit {
  let scene = self.driver.scene
  guard physical_equal(node.scene(), scene) else { return }
  let id = node.id()
  node
  .scope()
  .effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      write(scene, id, v)
    }
  })
}

///|
/// Draws `node` and everything in it `scale` times as large, text included, its top left corner
/// moved by an offset in points: `compute` answers `(scale, x, y)`. It is the node's transform, one
/// with `zooms_text`: whichever of this and `bind_transform` writes last is in effect.
///
/// Layout and what controls read about themselves stay as they are. What meets the window follows
/// the zoom: pointer hits, drags (`DragEvent`), carets, layers anchored inside, and the bounds
/// assistive technology gets. The glyphs of the one laid out text are drawn at the size they are
/// shown at, so they are sharp; pictures, icons and canvases are stretched.
pub fn WorkbenchExt::bind_zoom(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> (Double, Double, Double),
) -> Unit {
  self.bind_placed(node, compute, (scene, id, v) => {
    scene.set_node_zoom(id, v.0, v.1, v.2) |> ignore
  })
}

///|
/// Declares the springs that animate `node`'s paint and transform toward the
/// values written to it, in place of the ones declared before; an empty array
/// removes them. Under reduced motion they are kept but do not run.
///
/// `false` for a dead or foreign node, a property bound to a motion value,
/// or when there was nothing to remove.
pub fn WorkbenchExt::set_springs(
  self : WorkbenchExt,
  node : NodeHandle,
  specs : Array[@engine.SpringSpec],
) -> Bool {
  let id = node.id()
  let scene = self.driver.scene
  guard physical_equal(node.scene(), scene) && node.is_alive() else {
    return false
  }
  let key = (id.idx, id.gen)
  if self.motion is Some(m) && (m.conflicts)(id, specs) {
    return false
  }
  let known = self.springs.get(key)
  if specs.is_empty() && known is Some([]) {
    return false
  }
  if specs.is_empty() && known is None {
    // Nothing declared here; the scene may hold springs written to it directly.
    return scene.set_node_springs(id, [])
  }
  self.springs[key] = specs.copy()
  if known is None {
    // Once per node: a cleared entry stays until the node's scope goes.
    node.scope().on_cleanup(() => self.springs.remove(key))
  }
  self.driver.graph.run_or_defer(() => self.write_springs(key))
  true
}

///|
/// Gives the scene the springs in effect for the node `key`: the declared
/// ones, or none under reduced motion.
fn WorkbenchExt::write_springs(
  self : WorkbenchExt,
  key : (Int32, UInt32),
) -> Unit {
  let specs = if self.driver.motion_reduced {
    []
  } else {
    self.springs.get(key).unwrap_or([])
  }
  let (idx, gen) = key
  self.driver.scene.set_node_springs({ idx, gen, }, specs) |> ignore
}

///|
/// Turns the springs declared with `set_springs` and the loops of
/// `loop_fill_phase` off or back on.
///
/// Turned off, what is moving is drawn at its target by the next frame staged,
/// which leaves no spring to ask for another, and later changes show at once.
/// The declarations are kept: turned back on, a change after the next frame
/// animates again, and nothing that settled meanwhile is replayed.
pub fn WorkbenchExt::set_reduced_motion(
  self : WorkbenchExt,
  reduced : Bool,
) -> Unit {
  self.app_reduced = reduced
  self.sync_motion()
}

///|
/// Apply the preference even when a settings event was the only reason to wake.
fn WorkbenchExt::sync_motion(self : WorkbenchExt) -> Unit {
  let reduced = self.reduced_motion()
  guard self.driver.motion_reduced != reduced else { return }
  self.driver.motion_reduced = reduced
  if self.motion is Some(m) {
    m.wake = true
  }
  // Accepting a frame in flight clears the paint dirt these writes leave, and
  // with it the frame they need, so they wait for the gate.
  self.driver.graph.run_or_defer(() => {
    for key, _ in self.springs {
      self.write_springs(key)
    }
    if self.driver.scene.has_fill_loops() {
      self.driver.scene.mark_dirty(@engine.dirty_paint)
    }
  })
}

///|
pub fn WorkbenchExt::reduced_motion(self : WorkbenchExt) -> Bool {
  self.app_reduced ||
  (self.driver.surface_host() is Some(host) && (host.reduced_motion)())
}

///|
/// Where `node` was last presented, transform included.
pub fn WorkbenchExt::presented_rect(
  self : WorkbenchExt,
  node : NodeHandle,
) -> @nb.Rect? {
  self.driver.scene.presented_rect(node.id())
}

///|
fn WorkbenchExt::hook(self : WorkbenchExt) -> FrameExtHook {
  let d = self.driver
  FrameExtHook::new(
    before_layout=shaper => {
      self.sync_motion()
      d.scene.set_turn_host(self.effective_caps, d.scale)
      self.compact_parts()
      for p in self.parts {
        if p.live {
          (p.before_layout)(shaper)
        }
      }
    },
    after_layout=shaper => {
      let mut again = d.pictures is Some(b) && (b.settle)(d)
      for p in self.parts {
        if p.live && (p.after_layout)(shaper) {
          again = true
        }
      }
      again
    },
    finish_layout=shaper => {
      for p in self.parts {
        if p.live {
          (p.finish_layout)(shaper)
        }
      }
    },
    needs_frame=() => {
      d.motion_reduced != self.reduced_motion() ||
      d.scene.has_active_springs() ||
      d.scene.has_moving_fill() ||
      self.held_back != self.held_back_caps() ||
      self.new_device_caps() is Some(_) ||
      self.parts.iter().any(p => p.live && (p.needs_frame)()) ||
      (d.pictures is Some(b) && (b.needs_frame)(d, self))
    },
    encode=(w, h, scale, clear) => self.encode(w, h, scale, clear),
    settle_accepted=(vw, vh) => {
      d.scene.on_submit_result_presented(Accepted, vw, vh)
      // Springs retired on this answer may have finished an exit.
      if d.layers is Some(l) {
        l.collect_exits()
      }
    },
    on_submit=res => self.on_submit(res),
    recover_unsupported=() => self.recover_unsupported(),
    hover=(x, y) => {
      let scene = d.scene
      let prev = scene.hovered_id()
      scene.apply_pointer_ext(0U, Move, x, y) |> ignore
      scene.sync_hover_latch_after_pointer(Move, x, y, prev)
    },
    hit=(x, y, require_action) => {
      d.scene.hit_test_accepted_ext(x, y, require_action~)
    },
    scroll=(now, phase, momentum, precise, x, y, dx, dy) => {
      d.scene.apply_scroll_ext(now, phase, momentum, precise, x, y, dx, dy)
    },
    teardown=() => {
      for p in self.parts {
        if p.live {
          (p.teardown)()
        }
      }
      self.compact_parts()
      self.motion = None
      d.workbench = None
      self.release_icons()
      self.surface_revs.clear()
      self.accepted_base = None
      self.accepted_sidecar = None
    },
  )
}

///|
fn WorkbenchExt::encode(
  self : WorkbenchExt,
  w : Float,
  h : Float,
  scale : Float,
  clear : @nb.Color,
) -> StagedExtPacket? raise @engine.PacketError {
  self.prepare_paint(true, w, h)
  let scene = self.driver.scene
  let draw = match self.motion {
    Some(m) => m.draw
    None => None
  }
  guard draw is Some(_) || scene.needs_ext_encode() else {
    self.staged_caps = 0U
    return None
  }
  let (base, sidecar, caps) = self.encode_pictures(scale, (caps, surface_revs) => {
    match draw {
      Some(f) => f(w, h, scale, clear, caps, surface_revs)
      None => scene.encode_ext(w, h, scale, clear, caps, surface_revs~)
    }
  })
  self.staged_caps = caps
  // A sidecar that needs no capability carries nothing the base does not
  // draw (placeholders included), so it is not sent.
  let sidecar = if caps != 0U { Some(sidecar) } else { None }
  Some(
    StagedExtPacket::new(
      base,
      sidecar?,
      required_caps=caps,
      metrics_gen=(self.metrics_gen)(),
    ),
  )
}

///|
/// What the host can draw and this frame does without: blurs, while the system asks for less
/// transparency, and in a window whose host does not say. It is asked only while a box wants one,
/// and the setting can go back.
fn WorkbenchExt::held_back_caps(self : WorkbenchExt) -> UInt32 {
  if !self.driver.scene.has_backdrop_blur() ||
    (self.driver.surface_host() is Some(host) && !(host.reduced_transparency)()) {
    0U
  } else {
    @engine.host_cap_backdrop_blur
  }
}

///|
/// What the host can draw since its graphics device was replaced by one of another kind; `None`
/// when that is what the window goes by. Only blurs tell devices apart, so a window without one
/// never asks.
fn WorkbenchExt::new_device_caps(self : WorkbenchExt) -> UInt32? {
  guard self.driver.scene.has_backdrop_blur() &&
    self.driver.surface_host() is Some(host) else {
    return None
  }
  let caps = (host.caps_now)()
  if caps == 0U || caps == host.caps {
    None
  } else {
    Some(caps)
  }
}

///|
/// The revision of every surface behind a blur, as it is now.
fn WorkbenchExt::blurred_revs(self : WorkbenchExt) -> Map[UInt64, UInt64] {
  let revs = Map([])
  let scene = self.driver.scene
  if scene.has_backdrop_blur() && self.driver.surface_host() is Some(host) {
    for node in scene.active_surface_refs() {
      revs[node.1.pack()] = @engine.SurfacePort::revision(host.pixels, node.1)
    }
  }
  revs
}

///|
fn WorkbenchExt::on_submit(
  self : WorkbenchExt,
  res : @engine.SubmitResult,
) -> Unit {
  let d = self.driver
  d.scene.discard_presented_on_refusal(res)
  match res {
    Accepted => {
      // Frozen when staged, so held by reference.
      match d.staged_ext {
        Some(p) => {
          self.accepted_base = Some(p.base)
          self.accepted_sidecar = p.sidecar
        }
        None => {
          self.accepted_base = d.staged_packet
          self.accepted_sidecar = None
        }
      }
      self.accepted_caps = self.staged_caps
      self.accepted_host_caps = self.host_caps
      self.accepted_count = self.accepted_count + 1
      self.aborted = false
      self.icons.refreshes = 0
    }
    NeedIconRefresh => self.icon_refresh()
    _ => ()
  }
  for p in self.parts {
    if p.live {
      (p.on_submit)(res)
    }
  }
}

///|
/// `UnsupportedFeature`: drop the capabilities the refused sidecar needed.
/// `true` only when that left fewer, so the narrower packet goes out at once.
/// A refused base packet has nothing to drop: sending it again would be
/// refused again, so the window halts and the render is aborted.
fn WorkbenchExt::recover_unsupported(self : WorkbenchExt) -> Bool {
  let prev = self.effective_caps
  self.effective_caps = prev & self.staged_caps.lnot()
  if (self.staged_caps & @engine.host_cap_r8_icon_atlas) != 0U {
    self.icons.downgraded = false
  }
  guard self.effective_caps != prev else {
    self.aborted = true
    return false
  }
  self.driver.scene.mark_dirty(@engine.dirty_paint)
  true
}

///|
/// Encodes a frame with the capabilities it may use and paints the pictures it
/// draws, then encodes again when they changed what the nodes show, or what
/// lies behind a blur, whose key counts the revisions `encode` is given. Every
/// encoder of a window goes through it.
fn[T] WorkbenchExt::encode_pictures(
  self : WorkbenchExt,
  scale : Float,
  encode : (UInt32, Map[UInt64, UInt64]) -> T raise @engine.PacketError,
) -> T raise @engine.PacketError {
  let caps = self.effective_caps & self.held_back.lnot()
  let revs = self.blurred_revs()
  let packet = encode(caps, revs)
  if self.driver.pictures is Some(b) {
    let changed = (b.paint)(self.driver, scale)
    let painted = self.blurred_revs()
    if changed || painted != revs {
      return encode(caps, painted)
    }
  }
  packet
}

///|
#inline
fn WorkbenchExt::prepare_paint(
  self : WorkbenchExt,
  project : Bool,
  w : Float,
  h : Float,
) -> Unit {
  let scene = self.driver.scene
  scene.prune_direct_ext()
  if self.new_device_caps() is Some(caps) &&
    self.driver.surface_host() is Some(host) {
    // An app may have set others itself.
    let taken = self.host_caps == host.caps
    host.caps = caps
    if taken {
      self.set_host_caps(caps)
    }
  }
  // Here and not where it is used: a frame without a sidecar has to clear it too.
  self.held_back = self.held_back_caps()
  let now = (self.clock)()
  scene.sync_spring_targets(now)
  scene.evaluate_springs_and_xforms(now) |> ignore
  if self.motion is Some(m) {
    (m.sample)(now, project)
  }
  if self.driver.staged_caret is Some((session, caret)) &&
    self.driver.focused_overlay_edit() is Some({ text, .. }) &&
    scene.materialize_presented_caret(text, Some(caret), w, h) is Some(shown) {
    self.driver.staged_caret = Some((session, shown))
  }
  if self.driver.pictures is Some(b) {
    // Also in a frame with nothing to encode. More when only the pictures asked for it.
    let budget = if scene.dirty_flags() == 0U { 8 } else { 4 }
    b.works.each(w => (w.work)(budget))
  }
  self.sync_icons()
  scene.set_fill_clock(now, still=self.driver.motion_reduced)
}
