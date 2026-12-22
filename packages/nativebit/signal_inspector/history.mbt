///|
priv struct CapturedFrame {
  snapshot : @engine.InspectorSnapshot
  issues : Array[@engine.AuditIssue]
}

///|
/// Share the newest immutable snapshot with the live cache. Keep at most
/// eight frames and trim older ones first for large scenes.
fn SignalInspector::retain_frame(
  self : SignalInspector,
  snapshot : @engine.InspectorSnapshot,
  issues : Array[@engine.AuditIssue],
) -> Unit {
  let history = self.history
  history.push({
    snapshot,
    issues: [
      for i in 0..<issues.length().min(64) => issues[i]
    ],
  })
  let mut nodes = 0
  let mut clips = 0
  for entry in history {
    nodes += entry.snapshot.nodes.length()
    clips += entry.snapshot.rclip_floats.length()
  }
  while history.length() > 1 &&
        (history.length() > 8 || nodes > 8192 || clips > 65536) {
    let oldest = history.remove(0).snapshot
    nodes -= oldest.nodes.length()
    clips -= oldest.rclip_floats.length()
  }
}

///|
/// Accepted frame IDs in capture order. Turning off capture clears history.
pub fn SignalInspector::frames(self : SignalInspector) -> Array[UInt32] {
  self.history.map(f => f.snapshot.accepted_frame_id)
}

///|
/// Read a retained frame as it was at capture, detached from the live cache.
pub fn SignalInspector::frame(
  self : SignalInspector,
  id : UInt32,
) -> @engine.InspectorSnapshot? {
  for f in self.history {
    if f.snapshot.accepted_frame_id == id {
      return Some(f.snapshot.clone())
    }
  }
  None
}

///|
/// Up to 64 audit findings from that frame, or none if it has expired.
pub fn SignalInspector::issues(
  self : SignalInspector,
  id : UInt32,
) -> Array[@engine.AuditIssue] {
  for f in self.history {
    if f.snapshot.accepted_frame_id == id {
      return f.issues.copy()
    }
  }
  []
}
