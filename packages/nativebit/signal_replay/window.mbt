///|
/// The window a replay drives: it answers each submit with the frame's
/// scripted result, keeps the clipboard in memory and reads the script's clock.
/// With extended packets on it takes `submit_ext` and records the sidecar with
/// the base; with AX on it records every published AX packet.
priv struct ReplayWindow {
  shaper : @engine.DeterministicMetricsShaper
  wid : UInt32
  mut clipboard : String
  mut now : UInt64
  mut spec : @engine.ScriptSubmitSpec
  /// Answers for the next submits, before `spec`: a frame that resubmits
  /// after a refusal takes them in order.
  plan : Array[@engine.ScriptSubmitSpec]
  /// The answer the last submit took.
  mut last_spec : @engine.ScriptSubmitSpec?
  // last_spec resets on every step, including idle steps with no submit.
  mut last_refused : Bool
  mut submits : Int32
  mut accepted : FixedArray[Byte]?
  mut accepted_sidecar : FixedArray[Byte]?
  mut ext : Bool
  mut host_caps : UInt32
  mut ax : Bool
  ax_packets : Array[FixedArray[Byte]]
  mut ime_discards : Int32
  ime_geometry : Array[@nb.Rect]
  mut ime_session : UInt32
}

///|
fn ReplayWindow::new(
  shaper : @engine.DeterministicMetricsShaper,
  wid : UInt32,
) -> ReplayWindow {
  {
    shaper,
    wid,
    clipboard: "",
    now: 0UL,
    spec: Accepted,
    plan: [],
    last_spec: None,
    last_refused: false,
    submits: 0,
    accepted: None,
    accepted_sidecar: None,
    ext: false,
    host_caps: 0U,
    ax: false,
    ax_packets: [],
    ime_discards: 0,
    ime_geometry: [],
    ime_session: 0U,
  }
}

///|
fn copy_bytes(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let dst = FixedArray::make(src.length(), b'\x00')
  for i in 0..<src.length() {
    dst[i] = src[i]
  }
  dst
}

///|
/// The answer to this submit: the next planned one, else the frame's.
fn ReplayWindow::answer(
  self : ReplayWindow,
  bytes : FixedArray[Byte],
  sidecar : FixedArray[Byte]?,
) -> @engine.SubmitResult {
  self.submits = self.submits + 1
  let spec = if self.plan.is_empty() { self.spec } else { self.plan.remove(0) }
  self.last_spec = Some(spec)
  self.last_refused = !(spec is Accepted)
  match spec {
    Accepted => {
      self.accepted = Some(copy_bytes(bytes))
      self.accepted_sidecar = sidecar.map(copy_bytes)
      Accepted
    }
    Retry => Retry
    NeedFull(_, _, _) => NeedFull
    NeedReshape => {
      self.shaper.bump_font_epoch() |> ignore
      NeedReshape
    }
    UnsupportedFeature => UnsupportedFeature
    NeedIconRefresh => NeedIconRefresh
  }
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn submit(self, bytes) {
  self.answer(bytes, None)
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn supports_ext(self) {
  self.ext
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn submit_ext(
  self,
  base,
  sidecar,
  _,
  _,
) {
  self.answer(base, Some(sidecar))
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn window_id(self) {
  self.wid
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn sync_ime_model(
  self,
  active,
  session,
  _,
  _,
  _,
  _,
  _,
  _,
) {
  self.ime_session = if active { session } else { 0U }
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn sync_ime_geometry(
  self,
  _,
  _,
  rect,
) {
  self.ime_geometry.push(rect)
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn discard_ime(self, _) {
  self.ime_discards = self.ime_discards + 1
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn write_clipboard(
  self,
  text,
) {
  self.clipboard = text
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn request_copy(
  self,
  text,
  done,
) {
  self.clipboard = text
  done(Done)
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn read_clipboard(self) {
  self.clipboard
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn ax_active(self) {
  self.ax
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn publish_ax(
  self,
  packet,
  _,
) {
  guard self.ax else { return false }
  self.ax_packets.push(copy_bytes(packet))
  true
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn now_ns(self) {
  self.now
}
