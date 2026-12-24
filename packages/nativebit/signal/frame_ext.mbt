///|
/// The one extension slot of a `SceneDriver`: closures the frame calls at
/// fixed points, for work this package does not link (extended packets,
/// springs, icons, surfaces, variable-height lists, persistence, an
/// inspector). A driver without one runs none of it. Several extensions share
/// the slot by composing their closures into one hook.
///
/// A driver with a hook installed is driven only through the `_ext` entries
/// (`begin_frame_ext`, `on_submit_result_ext`, `frame_ext`, `ext_needs_frame`,
/// `RuntimeHost::flush_ext`); the plain ones never call the hook, so a driver
/// entered through them links none of it. `begin_frame` panics while a hook
/// is installed: a frame never skips the hook it has.
///
/// The frame calls, in order:
/// - `before_layout` once per staged frame, before the first layout.
/// - `after_layout` after each layout of a shaping pass; `true` asks for
///   effects and layout to run again, at most twice per pass. Pictures may
///   have layout follow a resized box a few times more (`watch_node_size`).
/// - `finish_layout` once after those reruns, when any ran: a read-only
///   pass over the last layout (measure, compensate, publish), never another
///   rerun.
/// - `needs_frame` whenever the driver decides whether a frame is owed.
/// - `encode` in place of `Scene::encode`; `None` encodes the base packet, and
///   a `PacketError` fails the frame (`EncodeFailed`) rather than sending the
///   base packet without its sidecar.
/// - `settle_accepted`, when set, settles an `Accepted` answer in place of
///   the scene's plain settle (logical hits, hover, layers), so the hook
///   publishes the presented state once instead of correcting the logical one.
/// - `on_submit` with the window's answer to the staged packet, after the
///   scene applied it and an `Accepted` frame was promoted (`accepted`, the
///   accepted tables, `publish`), and before the write gate reopens and the
///   input that waited for it lands.
/// - A frame taken out of flight without an answer (`retire_in_flight`: a
///   hidden or closing window) reaches `on_submit` as `NeedFull`, never
///   `teardown`: nothing was accepted, a whole new frame is owed, and the
///   hook stays installed.
/// - `recover_unsupported` right after `on_submit` hears `UnsupportedFeature`:
///   `true` when the hook narrowed what it encodes (fewer capabilities), so
///   the window is not halted and the narrower packet is owed at once. It
///   must answer `false` once nothing is left to drop, or the window would
///   resend a refused packet forever.
/// - `hover`, when set, takes the pointer moves a layered root tracks hover
///   from, in place of the plain logical hit test: a presented (transformed,
///   rounded-clip) scene hovers what the window shows.
/// - `hover`, when set, also tracks hover for a root without layers.
/// - `hit`, when set, answers every pointer hit test of the driver (press,
///   release, drag targets, outside presses, the layer of a wheel; point and
///   `require_action`) so they land where `hover` does.
/// - `scroll`, when set, takes wheel and trackpad scrolls in place of
///   `Scene::apply_scroll`, routed by the presented scene.
/// - `teardown` only when the hook is replaced or removed (`set_frame_ext`,
///   `SignalHost::shutdown`).
struct FrameExtHook {
  before_layout : (&@engine.TextLayoutPort) -> Unit
  after_layout : (&@engine.TextLayoutPort) -> Bool
  finish_layout : (&@engine.TextLayoutPort) -> Unit
  needs_frame : () -> Bool
  encode : (Float, Float, Float, @nb.Color) -> StagedExtPacket? raise @engine.PacketError
  settle_accepted : ((Float, Float) -> Unit)?
  on_submit : (@engine.SubmitResult) -> Unit
  recover_unsupported : () -> Bool
  hover : ((Float, Float) -> Unit)?
  hit : ((Float, Float, Bool) -> @engine.StableId)?
  scroll : ((
    UInt64,
    @engine.ScrollPhase,
    @engine.MomentumPhase,
    Bool,
    Float,
    Float,
    Float,
    Float,
  ) -> Bool)?
  teardown : () -> Unit
}

///|
/// A hook; each closure left out does nothing.
pub fn FrameExtHook::new(
  before_layout? : (&@engine.TextLayoutPort) -> Unit,
  after_layout? : (&@engine.TextLayoutPort) -> Bool,
  finish_layout? : (&@engine.TextLayoutPort) -> Unit,
  needs_frame? : () -> Bool,
  encode? : (Float, Float, Float, @nb.Color) -> StagedExtPacket? raise @engine.PacketError,
  settle_accepted? : (Float, Float) -> Unit,
  on_submit? : (@engine.SubmitResult) -> Unit,
  recover_unsupported? : () -> Bool,
  hover? : (Float, Float) -> Unit,
  hit? : (Float, Float, Bool) -> @engine.StableId,
  scroll? : (
    UInt64,
    @engine.ScrollPhase,
    @engine.MomentumPhase,
    Bool,
    Float,
    Float,
    Float,
    Float,
  ) -> Bool,
  teardown? : () -> Unit,
) -> FrameExtHook {
  {
    before_layout: before_layout.unwrap_or(_ => ()),
    after_layout: after_layout.unwrap_or(_ => false),
    finish_layout: finish_layout.unwrap_or(_ => ()),
    needs_frame: needs_frame.unwrap_or(() => false),
    encode: encode.unwrap_or((_, _, _, _) => None),
    settle_accepted,
    on_submit: on_submit.unwrap_or(_ => ()),
    recover_unsupported: recover_unsupported.unwrap_or(() => false),
    hover,
    hit,
    scroll,
    teardown: teardown.unwrap_or(() => ()),
  }
}

///|
/// A staged packet with what an extended submit sends besides the base NBFP
/// bytes. Frozen when staged: a `Retry` resends exactly these bytes and this
/// `metrics_gen`.
pub struct StagedExtPacket {
  base : FixedArray[Byte]
  sidecar : FixedArray[Byte]?
  required_caps : UInt32
  metrics_gen : UInt32
}

///|
pub fn StagedExtPacket::new(
  base : FixedArray[Byte],
  sidecar? : FixedArray[Byte],
  required_caps~ : UInt32 = 0U,
  metrics_gen~ : UInt32 = 0U,
) -> StagedExtPacket {
  { base, sidecar, required_caps, metrics_gen, }
}

///|
/// Installs `hook` in the driver's extension slot, or empties it with `None`.
/// A hook already there is torn down first. Refused while a frame is in
/// flight: its answer belongs to the hook that staged it.
pub fn SceneDriver::set_frame_ext(
  self : SceneDriver,
  hook : FrameExtHook?,
) -> Bool {
  guard self.phase is Idle else { return false }
  if self.ext is Some(old) {
    (old.teardown)()
  }
  self.ext = hook
  true
}

///|
pub fn SceneDriver::frame_ext_hook(self : SceneDriver) -> FrameExtHook? {
  self.ext
}

///|
/// The guard of `begin_frame`, which skips the hook. A bare `panic` because
/// a message is a string import every plain-entry build would carry.
fn SceneDriver::refuse_with_ext(self : SceneDriver) -> Unit {
  if self.ext is Some(_) {
    panic()
  }
}

///|
/// Where a frame calls out, fixed by the entry it came through: `begin_frame`
/// is built with `NoExt` and links no extension call, `begin_frame_ext` with
/// `ExtSlot`, which calls the installed hook.
priv trait FramePoints {
  fn before_layout(Self, SceneDriver, &@engine.TextLayoutPort) -> Unit
  /// Runs the hook's `after_layout` and the reruns it asks for; `true` when
  /// any ran.
  fn after_layout(Self, SceneDriver, &@engine.TextLayoutPort) -> Bool
  fn needs_frame(Self, SceneDriver) -> Bool
  fn encode(Self, SceneDriver, Float, Float, Float, @nb.Color) -> StagedExtPacket? raise @engine.PacketError
  /// Settles an `Accepted` answer in the hook's place of the scene's plain
  /// settle; `false` leaves it to the driver.
  fn settle_accepted(Self, SceneDriver) -> Bool
  fn on_submit(Self, SceneDriver, @engine.SubmitResult) -> Unit
  /// After `UnsupportedFeature`: whether the extension narrowed its packet, so
  /// the window stays live.
  fn recover_unsupported(Self, SceneDriver) -> Bool
}

///|
priv enum NoExt {
  NoExt
}

///|
impl FramePoints for NoExt with fn before_layout(_, _, _) {
  ()
}

///|
impl FramePoints for NoExt with fn after_layout(_, _, _) {
  false
}

///|
impl FramePoints for NoExt with fn needs_frame(_, _) {
  false
}

///|
impl FramePoints for NoExt with fn encode(_, d, w, h, scale, clear) {
  match d.plain_encode {
    Some(encode) => encode(d.scene, w, h, scale, clear)
    None => None
  }
}

///|
impl FramePoints for NoExt with fn settle_accepted(_, _) {
  false
}

///|
impl FramePoints for NoExt with fn on_submit(_, _, _) {
  ()
}

///|
impl FramePoints for NoExt with fn recover_unsupported(_, _) {
  false
}

///|
priv enum ExtSlot {
  ExtSlot
}

///|
impl FramePoints for ExtSlot with fn before_layout(_, d, shaper) {
  if d.ext is Some(h) {
    (h.before_layout)(shaper)
  }
}

///|
impl FramePoints for ExtSlot with fn after_layout(_, d, shaper) {
  guard d.ext is Some(h) else { return false }
  let mut reran = false
  for _ in 0..<2 {
    guard (h.after_layout)(shaper) else { break }
    d.effect_runs_in_frame = d.effect_runs_in_frame + d.graph.flush()
    d.run_layout(shaper)
    reran = true
  }
  // The last rerun may have resized a node a picture is fitted to. Following it
  // takes a layout and none of the hook's work, so the picture is in place in
  // the frame that shows it.
  for _ in 0..<3 {
    guard reran && d.pictures is Some(b) && (b.settle_sizes)(d) else { break }
    d.effect_runs_in_frame = d.effect_runs_in_frame + d.graph.flush()
    d.run_layout(shaper)
  }
  if reran {
    (h.finish_layout)(shaper)
  }
  reran
}

///|
impl FramePoints for ExtSlot with fn needs_frame(_, d) {
  // A halted window restages only for a change of its own (`wake`).
  !d.halted && d.ext is Some(h) && (h.needs_frame)()
}

///|
impl FramePoints for ExtSlot with fn encode(_, d, w, h, scale, clear) {
  match d.ext {
    Some(hook) => (hook.encode)(w, h, scale, clear)
    None => FramePoints::encode(NoExt, d, w, h, scale, clear)
  }
}

///|
/// `begin_frame` for a host that installs a `FrameExtHook`: the same frame,
/// with the hook called at its points. A host on these entries settles with
/// `on_submit_result_ext` and asks `ext_needs_frame` besides `needs_frame`.
pub fn[T : @engine.TextLayoutPort] SceneDriver::begin_frame_ext(
  self : SceneDriver,
  viewport_w : Float,
  viewport_h : Float,
  scale : Float,
  clear_color : @nb.Color,
  shaper : T,
) -> FrameOutcome {
  self.enter_frame(
    viewport_w,
    viewport_h,
    scale,
    clear_color,
    shaper as &@engine.TextLayoutPort,
    ExtSlot,
  )
}

///|
/// `on_submit_result` that first hands the answer to the installed hook.
pub fn SceneDriver::on_submit_result_ext(
  self : SceneDriver,
  res : @engine.SubmitResult,
) -> Unit {
  self.settle_submit(res, ExtSlot, true)
}

///|
/// `frame` through the extension entries.
pub fn[T : @engine.TextLayoutPort] SceneDriver::frame_ext(
  self : SceneDriver,
  shaper : T,
  viewport_w? : Float,
  viewport_h? : Float,
  scale~ : Float = 1.0,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
) -> FrameOutcome {
  let outcome = self.begin_frame_ext(
    viewport_w.unwrap_or(self.vw),
    viewport_h.unwrap_or(self.vh),
    scale,
    clear_color,
    shaper,
  )
  if outcome is Staged(_) {
    self.on_submit_result_ext(Accepted)
  }
  outcome
}

///|
/// Whether the installed hook asks for a frame. A hidden or halted window, or
/// one with nothing mounted, draws nothing for it, so the hook is not asked.
pub fn SceneDriver::ext_needs_frame(self : SceneDriver) -> Bool {
  !self.paused() &&
  self.has_live_root() &&
  self.ext is Some(h) &&
  (h.needs_frame)()
}

///|
/// The staged packet as the hook's `encode` froze it, `None` when the base
/// packet was staged alone (`staged_packet`).
pub fn SceneDriver::staged_ext_packet(self : SceneDriver) -> StagedExtPacket? {
  self.staged_ext
}

///|
impl FramePoints for ExtSlot with fn settle_accepted(_, d) {
  match d.ext {
    Some({ settle_accepted: Some(f), .. }) => {
      f(d.vw, d.vh)
      true
    }
    _ => false
  }
}

///|
impl FramePoints for ExtSlot with fn on_submit(_, d, res) {
  if d.ext is Some(h) {
    (h.on_submit)(res)
  }
}

///|
impl FramePoints for ExtSlot with fn recover_unsupported(_, d) {
  match d.ext {
    Some(h) => (h.recover_unsupported)()
    None => false
  }
}
