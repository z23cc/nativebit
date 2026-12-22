///|
let inspector_tab_trace : UInt64 = 0x494E535054524143UL

///|
fn inspector_target(id : @engine.StableId?) -> String {
  match id {
    Some(n) => "#\{n.idx}:\{n.gen}"
    None => "—"
  }
}

///|
fn inspector_issue(issue : @engine.AuditIssue) -> String {
  let check = match issue.check {
    ClipStack => "Clip"
    InteractiveGeometry => "Hit area"
    TextOverflow => "Overflow"
    FocusValidity => "Focus"
    OverlayPenetration => "Overlay"
    PacketIntegrity => "Packet"
  }
  let severity = if issue.severity is Hard { "Error" } else { "Warning" }
  "\{severity}  \{check}  \{inspector_target(issue.node)}  \{issue.detail}"
}

///|
fn inspector_event(e : @signal.TraceEvent) -> String {
  let key = match e.key {
    Some(k) => " · key \{k}"
    None => ""
  }
  "\{e.seq}   \{e.kind.name()}   frame \{e.accepted_frame}   \{inspector_target(e.target)}\{key}"
}

///|
/// Both feeds can change between pointer-down and activation. Dispatch the
/// record the user saw, even if newer input has shifted it down the list.
fn Ui::inspector_log(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  label : String,
  focusable : Bool,
  total : () -> Int32,
  height : () -> Double,
  record : (Int32) -> UInt64,
  text : (Int32) -> String,
  pick : (Int32) -> Unit,
) -> Unit {
  let list = self.list(
    sc,
    parent,
    key,
    total,
    viewport_h=sc.graph().untrack(height),
    active=sc.signal(-1),
    selected=sc.signal(-1),
    (rs, row, i, _) => {
      self.text(
        rs,
        row,
        () => if i < total() { text(i) } else { "" },
        size=11.0,
        color=p => p.text_primary,
      )
      |> ignore
    },
    row_key=record,
    index_of=k => {
      for i in 0..<total() {
        if record(i) == k {
          return Some(i)
        }
      }
      None
    },
    on_activate=pick,
    label~,
    focusable~,
  )
  sc.effect(() => list.set_viewport_h(height()) |> ignore)
}
