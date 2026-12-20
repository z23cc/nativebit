///|
/// The one extension slot of a `SceneDriver`: closures the frame calls at
/// fixed points, for work this package does not link (extended packets,
/// springs, icons, surfaces, variable-height lists, persistence, an
/// inspector). A driver without one runs none of it. Several extensions share
/// the slot by composing their closures into one hook.
///
/// The frame calls, in order:
/// - `before_layout` once per staged frame, before the first layout.
/// - `after_layout` after each layout of a shaping pass; `true` asks for
///   effects and layout to run again, at most twice per pass.
/// - `needs_frame` whenever the driver decides whether a frame is owed.
/// - `encode` in place of `Scene::encode`; `None` encodes the base packet.
/// - `on_submit` with the window's answer to the staged packet. A frame taken
///   out of flight without an answer (`retire_in_flight`) is reported as
///   `NeedFull`: nothing was accepted, and a whole new frame is owed.
/// - `teardown` when the hook is replaced or removed (`set_frame_ext`).
pub struct FrameExtHook {
  priv before_layout : (&@engine.TextLayoutPort) -> Unit
  priv after_layout : (&@engine.TextLayoutPort) -> Bool
  priv needs_frame : () -> Bool
  priv encode : (Float, Float, Float, @nb.Color) -> StagedExtPacket?
  priv on_submit : (@engine.SubmitResult) -> Unit
  priv teardown : () -> Unit
}

///|
/// A hook; each closure left out does nothing.
pub fn FrameExtHook::new(
  before_layout? : (&@engine.TextLayoutPort) -> Unit,
  after_layout? : (&@engine.TextLayoutPort) -> Bool,
  needs_frame? : () -> Bool,
  encode? : (Float, Float, Float, @nb.Color) -> StagedExtPacket?,
  on_submit? : (@engine.SubmitResult) -> Unit,
  teardown? : () -> Unit,
) -> FrameExtHook {
  {
    before_layout: before_layout.unwrap_or(_ => ()),
    after_layout: after_layout.unwrap_or(_ => false),
    needs_frame: needs_frame.unwrap_or(() => false),
    encode: encode.unwrap_or((_, _, _, _) => None),
    on_submit: on_submit.unwrap_or(_ => ()),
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
pub fn SceneDriver::frame_ext(self : SceneDriver) -> FrameExtHook? {
  self.ext
}

///|
/// The staged packet as the hook's `encode` froze it, `None` when the base
/// packet was staged alone (`staged_packet`).
pub fn SceneDriver::staged_ext_packet(self : SceneDriver) -> StagedExtPacket? {
  self.staged_ext
}
