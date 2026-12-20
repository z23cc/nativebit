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
/// 2. `after_layout`: the parts; any `true` reruns effects and layout.
/// 3. `encode`: freed nodes are pruned, spring targets synchronized and
///    evaluated at the frame clock, icons resolved, and the extended encoder
///    run with the capabilities still in effect.
/// 4. `on_submit`: the presented half of the answer (springs, clips,
///    presented hits, exit layers), then icon refresh, then the parts.
///
/// A hidden window runs no hook: logical targets written while hidden are
/// picked up by the first frame after it is shown, timed from that frame.
pub struct WorkbenchExt {
  priv driver : SceneDriver
  priv clock : () -> UInt64
  priv metrics_gen : () -> UInt32
  priv mut host_caps : UInt32
  priv mut effective_caps : UInt32
  priv mut icon_port : &@engine.IconPort?
  priv icons : IconCache
  priv surface_revs : Map[UInt64, UInt64]
  priv parts : Array[ExtPart]
  /// Capabilities the sidecar staged in flight needs, `0` for a base packet.
  priv mut staged_caps : UInt32
  /// The last accepted packet, by reference: staged bytes are frozen.
  priv mut accepted_base : FixedArray[Byte]?
  priv mut accepted_sidecar : FixedArray[Byte]?
  priv mut accepted_caps : UInt32
  priv mut accepted_count : Int32
}

///|
/// A piece of frame work attached to a `WorkbenchExt`, called at the same
/// points as a `FrameExtHook` except `encode`, which the extension owns.
pub struct ExtPart {
  priv before_layout : (&@engine.TextLayoutPort) -> Unit
  priv after_layout : (&@engine.TextLayoutPort) -> Bool
  priv needs_frame : () -> Bool
  priv on_submit : (@engine.SubmitResult) -> Unit
  priv teardown : () -> Unit
}

///|
pub fn ExtPart::new(
  before_layout? : (&@engine.TextLayoutPort) -> Unit,
  after_layout? : (&@engine.TextLayoutPort) -> Bool,
  needs_frame? : () -> Bool,
  on_submit? : (@engine.SubmitResult) -> Unit,
  teardown? : () -> Unit,
) -> ExtPart {
  {
    before_layout: before_layout.unwrap_or(_ => ()),
    after_layout: after_layout.unwrap_or(_ => false),
    needs_frame: needs_frame.unwrap_or(() => false),
    on_submit: on_submit.unwrap_or(_ => ()),
    teardown: teardown.unwrap_or(() => ()),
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
    parts: [],
    staged_caps: 0U,
    accepted_base: None,
    accepted_sidecar: None,
    accepted_caps: 0U,
    accepted_count: 0,
  }
}

///|
pub fn WorkbenchExt::driver(self : WorkbenchExt) -> SceneDriver {
  self.driver
}

///|
/// Installs the extension as the driver's frame hook. `false` while a frame is
/// in flight (`SceneDriver::set_frame_ext`).
pub fn WorkbenchExt::install(self : WorkbenchExt) -> Bool {
  self.driver.set_frame_ext(Some(self.hook()))
}

///|
/// Adds `part`; it runs from the next frame on, after the parts before it.
pub fn WorkbenchExt::attach(self : WorkbenchExt, part : ExtPart) -> Unit {
  self.parts.push(part)
}

///|
/// The capabilities the window reports. Resets any downgrade.
pub fn WorkbenchExt::set_host_caps(self : WorkbenchExt, caps : UInt32) -> Unit {
  self.host_caps = caps
  self.effective_caps = caps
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
/// How many frames were accepted since the extension was installed.
pub fn WorkbenchExt::accepted_frames(self : WorkbenchExt) -> Int32 {
  self.accepted_count
}

///|
/// Binds the presentation transform of `node` and its state deltas. A
/// transform moves what is drawn and hit, never the layout.
pub fn WorkbenchExt::bind_transform(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> @engine.TransformStyle,
  deltas~ : Array[@engine.TransformDelta] = [],
) -> Unit {
  let scene = self.driver.scene
  let id = node.id()
  node
  .scope()
  .effect(() => {
    let v = compute()
    if scene.is_valid(id) {
      scene.set_node_transform(id, v, deltas) |> ignore
    }
  })
}

///|
/// Declares the springs that animate `node`'s paint and transform toward the
/// values written to it.
pub fn WorkbenchExt::set_springs(
  self : WorkbenchExt,
  node : NodeHandle,
  specs : Array[@engine.SpringSpec],
) -> Bool {
  self.driver.scene.set_node_springs(node.id(), specs)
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
      for p in self.parts {
        (p.before_layout)(shaper)
      }
    },
    after_layout=shaper => {
      let mut again = false
      for p in self.parts {
        if (p.after_layout)(shaper) {
          again = true
        }
      }
      again
    },
    needs_frame=() => {
      d.scene.has_active_springs() ||
      self.parts.iter().any(p => (p.needs_frame)())
    },
    encode=(w, h, scale, clear) => self.encode(w, h, scale, clear),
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
    teardown=() => {
      for p in self.parts {
        (p.teardown)()
      }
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
  let scene = self.driver.scene
  scene.prune_direct_ext()
  let now = (self.clock)()
  scene.sync_spring_targets(now)
  scene.evaluate_springs_and_xforms(now) |> ignore
  self.sync_icons()
  guard scene.needs_ext_encode() else {
    self.staged_caps = 0U
    return None
  }
  let (base, sidecar, caps) = scene.encode_ext(
    w,
    h,
    scale,
    clear,
    self.effective_caps,
  )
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
fn WorkbenchExt::on_submit(
  self : WorkbenchExt,
  res : @engine.SubmitResult,
) -> Unit {
  let d = self.driver
  d.scene.settle_presented_after_base(res, d.vw, d.vh)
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
      self.accepted_count = self.accepted_count + 1
      self.icons.refreshes = 0
      // Springs retired on this answer may have finished an exit.
      if d.layers is Some(l) {
        l.collect_exits()
      }
    }
    NeedIconRefresh => self.icon_refresh()
    _ => ()
  }
  for p in self.parts {
    (p.on_submit)(res)
  }
}

///|
/// `UnsupportedFeature`: drop the capabilities the refused sidecar needed, or
/// all of them for a refused base packet. `true` only when that left fewer,
/// so the narrower packet goes out at once; a base packet refused with none
/// left halts the window.
fn WorkbenchExt::recover_unsupported(self : WorkbenchExt) -> Bool {
  let prev = self.effective_caps
  if self.staged_caps != 0U {
    self.effective_caps = prev & self.staged_caps.lnot()
    if (self.staged_caps & @engine.host_cap_r8_icon_atlas) != 0U {
      self.icons.downgraded = false
    }
  } else {
    self.effective_caps = 0U
    self.icons.downgraded = false
  }
  guard self.effective_caps != prev else { return false }
  self.driver.scene.mark_dirty(@engine.dirty_paint)
  true
}
