///|
/// The window a replay drives: it answers each submit with the frame's
/// scripted result, keeps the clipboard in memory and reads the script's clock.
priv struct ReplayWindow {
  shaper : @engine.DeterministicMetricsShaper
  mut clipboard : String
  mut now : UInt64
  mut spec : @engine.ScriptSubmitSpec
  mut submitted : @engine.SubmitResult?
  mut accepted : FixedArray[Byte]?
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
impl @signal_host.SignalWindowPort for ReplayWindow with fn submit(self, bytes) {
  let res : @engine.SubmitResult = match self.spec {
    Accepted => {
      self.accepted = Some(copy_bytes(bytes))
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
  self.submitted = Some(res)
  res
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn sync_ime_model(
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
  _,
) {

}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn sync_ime_geometry(
  _,
  _,
  _,
  _,
) {

}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn discard_ime(_, _) {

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
impl @signal_host.SignalWindowPort for ReplayWindow with fn ax_active(_) {
  false
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn ax_expire(_, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn publish_ax(_, _, _) {
  false
}

///|
impl @signal_host.SignalWindowPort for ReplayWindow with fn now_ns(self) {
  self.now
}
