///|
/// The Inspector's view of one window: an immutable `InspectorSnapshot` of
/// the last accepted frame, frozen at that frame's `Accepted` boundary, from
/// the very base and sidecar bytes the window took.
///
/// With capture off, a frame costs nothing here: no snapshot, no copy. A
/// first snapshot of a window that is clean since its last accepted frame is
/// taken on demand from that frame's frozen packet, with no extra submit; a
/// window changed since, or whose last answer was a refusal, has none until
/// its next accepted frame.
pub struct SignalInspector {
  priv ext : @signal.WorkbenchExt
  priv scene : @engine.Scene
  priv mut capture : Bool
  priv mut frozen : @engine.InspectorSnapshot?
  priv history : Array[CapturedFrame]
  priv mut last_refused : Bool
  priv empty : FixedArray[Byte]
}

///|
/// The Inspector of the window `ext` extends, attached as one of its parts,
/// capture off.
pub fn SignalInspector::new(ext : @signal.WorkbenchExt) -> SignalInspector {
  let insp : SignalInspector = {
    ext,
    scene: ext.driver().scene(),
    capture: false,
    frozen: None,
    history: [],
    last_refused: false,
    empty: FixedArray::make(0, b'\x00'),
  }
  ext.attach(
    @signal.ExtPart::new(on_submit=res => insp.on_submit(res), teardown=() => {
      insp.set_capture(false)
    }),
  )
  insp
}

///|
fn SignalInspector::on_submit(
  self : SignalInspector,
  res : @engine.SubmitResult,
) -> Unit {
  self.last_refused = !(res is Accepted)
  // Before anything that answer releases can change the scene.
  if self.capture && res is Accepted {
    self.frozen = self.freeze()
  }
}

///|
fn SignalInspector::freeze(
  self : SignalInspector,
) -> @engine.InspectorSnapshot? {
  guard self.ext.last_accepted() is Some((base, sidecar, _)) else {
    return None
  }
  let (snap, issues) = self.scene.capture_inspector_report(
    base,
    sidecar.unwrap_or(self.empty),
    self.ext.accepted_host_caps(),
    stale=false,
  )
  if self.capture {
    self.retain_frame(snap, issues)
  }
  Some(snap)
}

///|
/// Turns capture at each `Accepted` on or off. Off drops the frozen snapshot.
pub fn SignalInspector::set_capture(self : SignalInspector, on : Bool) -> Unit {
  self.capture = on
  if !on {
    self.frozen = None
    self.history.clear()
  }
}

///|
pub fn SignalInspector::is_capturing(self : SignalInspector) -> Bool {
  self.capture
}

///|
/// Whether the shown frame is behind the scene: changed since it was
/// accepted (a write whose effect has not run yet included), the host's
/// capabilities changed since, or the last answer refused a newer one.
fn SignalInspector::is_stale(self : SignalInspector) -> Bool {
  self.scene.is_mutated_since_accept() ||
  self.last_refused ||
  self.ext.host_caps() != self.ext.accepted_host_caps() ||
  self.ext.driver().graph().pending_effects() > 0
}

///|
/// `(accepted frame id, stale)`, free to read: a panel compares it before
/// asking for a snapshot.
pub fn SignalInspector::token(self : SignalInspector) -> (UInt32, Bool) {
  (self.scene.accepted_frame_id(), self.is_stale())
}

///|
/// The snapshot of the last accepted frame, `stale` as of now. `None` before
/// the first accepted frame, and for a changed or refused window that has no
/// snapshot of its accepted frame yet.
pub fn SignalInspector::snapshot(
  self : SignalInspector,
) -> @engine.InspectorSnapshot? {
  let fid = self.scene.accepted_frame_id()
  let stale = self.is_stale()
  match self.frozen {
    Some(snap) if snap.accepted_frame_id == fid =>
      return Some(snap.with_stale(stale))
    _ => ()
  }
  guard fid > 0U && !stale else { return None }
  let snap = self.freeze()
  if self.capture {
    self.frozen = snap
    return snap.map(s => s.clone(stale=false))
  }
  snap
}
